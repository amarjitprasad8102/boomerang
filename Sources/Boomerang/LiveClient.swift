import Foundation

struct ToolCall {
    let id: String
    let name: String
    let args: [String: Any]
}

struct ToolResponse {
    let id: String
    let name: String
    var body: [String: Any]
    /// The screen after the action. It has to travel inside the response: frames sent
    /// on the video stream while a tool call is open never reach the model.
    var screenshot: Data?

}

struct LiveFailure: Error {
    enum Kind { case invalidKey, billing, modalityRefused, rateLimited, unavailable, timeout, network, unknown }
    let kind: Kind
    /// The server's own words, or "" when it closed without a reason.
    let detail: String

    /// Retrying can't fix these; the user has to do something first.
    var needsUser: Bool { kind == .invalidKey || kind == .billing }

    var message: String {
        switch kind {
        case .invalidKey: return "OpenAI rejected the API key."
        case .billing:
            if detail.lowercased().contains("credits") { return "Your OpenAI credits are used up. Top up in OpenAI Platform." }
            return detail.isEmpty ? "OpenAI Live needs a key with billing enabled." : detail
        case .modalityRefused: return detail
        case .rateLimited: return "OpenAI rate limit hit. Retrying…"
        case .unavailable: return "OpenAI is unavailable right now. Retrying…"
        case .timeout: return "OpenAI took too long to connect. Retrying…"
        case .network: return "Can't reach OpenAI. Retrying…"
        case .unknown: return detail.isEmpty ? "OpenAI closed the session. Retrying…" : detail
        }
    }

    static func classify(_ raw: String) -> Kind {
        let text = raw.lowercased()
        func has(_ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
        if has("incorrect api key|invalid_api_key|api[ _]key not valid|invalid api key|api_key_invalid|api key expired|api key not found|unauthenticated|invalid authentication|unregistered callers") { return .invalidKey }
        if has("response modalit") { return .modalityRefused }
        if has("rate limit|too many requests|per minute|requests per") { return .rateLimited }
        if has("quota|resource[ _]exhausted|billing|credits|prepayment|free[ _-]?tier|paid[ _-]?tier|429") { return .billing }
        if has("unavailable|internal error|try again later|deadline|503|500") { return .unavailable }
        return .unknown
    }
}

enum LiveEvent {
    case ready
    case audio(Data)
    case outputText(String)
    case inputText(String)
    case interrupted
    case turnComplete
    case toolCalls([ToolCall])
    case toolCallsCancelled([String])
    case resumeHandle(String)
    case goAway
    case closed(LiveFailure)
}

/// One thing the user said and the reply to it.
struct Exchange {
    let heard: String
    let said: String
}

/// What OpenAI answers with. The API takes exactly one per connection.
enum OutputModality: String { case audio = "AUDIO", text = "TEXT" }

/// One WebSocket connection to the OpenAI Realtime API. Make a new one to reconnect.
/// Everything, callbacks included, runs on the main queue.
final class LiveClient: NSObject {
    static var model: String { UserDefaults.standard.string(forKey: "openaiModel") ?? "gpt-realtime" }
    var onEvent: ((LiveEvent) -> Void)?
    private(set) var isReady = false
    private var session: URLSession?
    private var task: URLSessionWebSocketTask?
    private var finished = false
    private var responseActive = false
    private var pendingReply = false
    private var userSpeaking = false
    private var suppressActions = false
    private var imageItems: [String] = []
    private var speakingItem: String?
    private var audioBytes = 0
    private var audioBegan = Date()

    func connect(apiKey: String, output: OutputModality, voice: Voice, tools: [[String: Any]], resumeHandle: String?) {
        var url = URLComponents(string: "wss://api.openai.com/v1/realtime")!
        url.queryItems = [URLQueryItem(name: "model", value: Self.model)]
        var request = URLRequest(url: url.url!)
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        let session = URLSession(configuration: .ephemeral, delegate: nil, delegateQueue: .main)
        self.session = session
        let task = session.webSocketTask(with: request)
        self.task = task
        task.maximumMessageSize = 16 * 1024 * 1024
        task.resume()
        receive()
        send(Self.setupMessage(output: output, voice: voice, tools: tools, resumeHandle: nil))
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            guard let self, !self.finished, !self.isReady else { return }
            self.finish(LiveFailure(kind: .timeout, detail: "OpenAI session setup timed out."))
        }
    }

    static func setupMessage(output: OutputModality, voice: Voice, tools: [[String: Any]], resumeHandle: String?) -> [String: Any] {
        ["type": "session.update", "session": [
            "type": "realtime", "instructions": Prompt.instruction,
            "output_modalities": [output == .audio ? "audio" : "text"],
            "tools": tools, "tool_choice": "auto",
            "audio": [
                "input": ["format": ["type": "audio/pcm", "rate": 24000],
                          "transcription": ["model": "gpt-4o-mini-transcribe"],
                          "turn_detection": ["type": "server_vad", "threshold": 0.6,
                                             "silence_duration_ms": 600, "create_response": false, "interrupt_response": true]],
                "output": ["format": ["type": "audio/pcm", "rate": 24000], "voice": voice.rawValue]
            ]
        ]]
    }

    /// Resample the app's 16kHz mono PCM stream to Realtime's 24kHz PCM format.
    static func resample(_ data: Data) -> Data {
        let values: [Int16] = data.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        guard !values.isEmpty else { return Data() }
        var result = [Int16](); result.reserveCapacity(values.count * 3 / 2)
        for i in 0..<(values.count * 3 / 2) {
            let position = Double(i) * 2 / 3
            let left = Int(position), right = min(left + 1, values.count - 1)
            let fraction = position - Double(left)
            result.append(Int16(Double(values[left]) * (1 - fraction) + Double(values[right]) * fraction))
        }
        return result.withUnsafeBytes { Data($0) }
    }
    func sendAudio(_ pcm16k: Data) {
        guard isReady else { return }
        send(["type": "input_audio_buffer.append", "audio": Self.resample(pcm16k).base64EncodedString()])
    }
    func endAudioStream() { /* Server VAD commits speech after the trailing silence. */ }
    func sendHistory(_ exchanges: [Exchange]) {
        guard isReady else { return }
        for exchange in exchanges.suffix(6) {
            for (role, text) in [("user",exchange.heard),("assistant",exchange.said)] where !text.isEmpty {
                send(["type":"conversation.item.create","item":["type":"message","role":role,"content":[["type":role == "user" ? "input_text" : "output_text","text":text]]]])
            }
        }
    }
    func sendText(_ text: String) {
        guard isReady else { return }
        cancelResponse()
        send(["type":"conversation.item.create","item":["type":"message","role":"user","content":[["type":"input_text","text":text]]]])
        requestReply()
    }
    func sendFrame(_ jpeg: Data) {
        guard isReady else { return }
        let id = "img_" + UUID().uuidString.replacingOccurrences(of:"-",with:"")
        send(["type":"conversation.item.create","item":["id":id,"type":"message","role":"user","content":[["type":"input_image","image_url":"data:image/jpeg;base64,"+jpeg.base64EncodedString()]]]])
        imageItems.append(id)
        if imageItems.count > 3 {
            send(["type":"conversation.item.delete","item_id":imageItems.removeFirst()])
        }
    }
    func sendToolResponses(_ responses: [ToolResponse]) {
        guard isReady else { return }
        for response in responses {
            let data = (try? JSONSerialization.data(withJSONObject: response.body)) ?? Data("{}".utf8)
            send(["type":"conversation.item.create","item":["type":"function_call_output","call_id":response.id,"output":String(decoding:data,as:UTF8.self)]])
            if let frame = response.screenshot { sendFrame(frame) }
        }
        requestReply()
    }
    private func requestReply() {
        if responseActive || userSpeaking { pendingReply = true; return }
        suppressActions = false
        responseActive = true
        send(["type":"response.create"])
    }
    func cancelResponse() {
        suppressActions = true
        pendingReply = false
        if responseActive { send(["type":"response.cancel"]) }
        if let item = speakingItem, audioBytes > 0 {
            let elapsed = Int(Date().timeIntervalSince(audioBegan)*1000)
            send(["type":"conversation.item.truncate","item_id":item,"content_index":0,"audio_end_ms":max(0,min(elapsed,audioBytes/48))])
        }
        speakingItem = nil; audioBytes = 0
    }
    private func send(_ message: [String: Any]) {
        guard !finished, let data = try? JSONSerialization.data(withJSONObject:message) else { return }
        task?.send(.string(String(decoding:data,as:UTF8.self))) { _ in }
    }
    func close() {
        finished = true; isReady = false; onEvent = nil
        task?.cancel(with:.normalClosure,reason:nil)
        session?.invalidateAndCancel(); task = nil; session = nil
    }
    private func finish(_ failure: LiveFailure) {
        guard !finished else { return }
        let callback = onEvent; close(); callback?(.closed(failure))
    }
    private func receive() {
        task?.receive { [weak self] result in
            DispatchQueue.main.async {
                guard let self, !self.finished else { return }
                switch result {
                case .success(let message):
                    let data: Data
                    switch message {
                    case .string(let string): data = Data(string.utf8)
                    case .data(let value): data = value
                    @unknown default: self.receive(); return
                    }
                    if let object = (try? JSONSerialization.jsonObject(with:data)) as? [String:Any] { self.handle(object) }
                    self.receive()
                case .failure(let error): self.finish(LiveFailure(kind:.network,detail:error.localizedDescription))
                }
            }
        }
    }
    private func handle(_ message: [String:Any]) {
        let type = message["type"] as? String ?? ""
        if type == "error" {
            let error = message["error"] as? [String:Any] ?? [:]
            let code = error["code"] as? String ?? ""
            if ["response_cancel_not_active","item_truncate_invalid_audio_end_ms"].contains(code) { return }
            let detail = error["message"] as? String ?? "OpenAI request failed."
            finish(LiveFailure(kind:LiveFailure.classify(code+" "+detail),detail:detail)); return
        }
        if type == "session.updated" { isReady = true }
        if type == "input_audio_buffer.speech_started" { userSpeaking = true; pendingReply = false; suppressActions = true }
        if type == "input_audio_buffer.committed" { userSpeaking = false; pendingReply = false; requestReply() }
        if type == "response.created" { responseActive = true }
        if type == "response.output_audio.delta" {
            if speakingItem != message["item_id"] as? String { speakingItem = message["item_id"] as? String; audioBytes = 0; audioBegan = Date() }
            audioBytes += Data(base64Encoded:message["delta"] as? String ?? "")?.count ?? 0
        }
        if type == "response.done" { responseActive = false }
        for event in Self.parse(message) {
            if case .toolCalls = event, suppressActions { onEvent?(.turnComplete); continue }
            onEvent?(event)
        }
        if type == "response.done", pendingReply, !userSpeaking { pendingReply = false; requestReply() }
    }
    static func parse(_ message: [String:Any]) -> [LiveEvent] {
        switch message["type"] as? String {
        case "session.updated": return [.ready]
        case "input_audio_buffer.speech_started": return [.interrupted]
        case "conversation.item.input_audio_transcription.completed": return [.inputText(message["transcript"] as? String ?? "")]
        case "response.output_audio.delta":
            return Data(base64Encoded:message["delta"] as? String ?? "").map { [.audio($0)] } ?? []
        case "response.output_audio_transcript.delta", "response.output_text.delta": return [.outputText(message["delta"] as? String ?? "")]
        case "response.done":
            let response = message["response"] as? [String:Any] ?? [:]
            if response["status"] as? String == "failed" { return [.closed(LiveFailure(kind:.unknown,detail:"OpenAI could not complete the response."))] }
            if response["status"] as? String == "cancelled" { return [.turnComplete] }
            let output = response["output"] as? [[String:Any]] ?? []
            let calls = output.compactMap { item -> ToolCall? in
                guard item["type"] as? String == "function_call", let id = item["call_id"] as? String, let name = item["name"] as? String,
                      let args = item["arguments"] as? String, let data = args.data(using:.utf8),
                      let object = (try? JSONSerialization.jsonObject(with:data)) as? [String:Any] else { return nil }
                return ToolCall(id:id,name:name,args:object)
            }
            return calls.isEmpty ? [.turnComplete] : [.toolCalls(calls)]
        default: return []
        }
    }
    static func checkKey(_ key: String) async -> String? {
        var request = URLRequest(url:URL(string:"https://api.openai.com/v1/models/\(model)")!)
        request.setValue("Bearer \(key)",forHTTPHeaderField:"Authorization"); request.timeoutInterval = 15
        do {
            let (data,response) = try await URLSession.shared.data(for:request)
            if (response as? HTTPURLResponse)?.statusCode == 200 { return nil }
            let object = (try? JSONSerialization.jsonObject(with:data)) as? [String:Any]
            return (object?["error"] as? [String:Any])?["message"] as? String ?? "OpenAI rejected this key or model."
        } catch { return "Could not reach OpenAI: \(error.localizedDescription)" }
    }
}
