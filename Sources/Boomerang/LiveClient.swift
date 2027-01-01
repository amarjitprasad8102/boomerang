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
    enum Kind: String { case invalidKey, access, billing, invalidRequest, rateLimited, unavailable, timeout, network, unknown }
    let kind: Kind
    let detail: String
    var code = ""
    var parameter = ""

    // Never log a raw server message. It can echo the user's key or the value of a field.
    static func safeField(_ value: Any?) -> String {
        guard let value = value as? String, value.count <= 96, !value.hasPrefix("sk-"),
              value.range(of: #"^[A-Za-z0-9_.\[\]-]+$"#, options: .regularExpression) != nil else { return "" }
        return value
    }

    var message: String {
        switch kind {
        case .invalidKey: return "OpenAI rejected the saved key. Check your OpenAI API key in Boomerang."
        case .access: return "This key or project can’t use the selected model. Check model access in OpenAI Platform."
        case .billing: return "OpenAI reported a quota or billing limit. Check the API project’s balance and spending limits."
        case .invalidRequest:
            let field = parameter.isEmpty ? "the request" : parameter
            return "OpenAI rejected \(field)" + (code.isEmpty ? "." : " (\(code)).") + " Check the app version and model."
        case .rateLimited: return "OpenAI is limiting requests. Wait a minute before trying again."
        case .unavailable: return "OpenAI is temporarily unavailable. Try again shortly."
        case .timeout: return "OpenAI took too long to respond. Check your connection and try again."
        case .network: return "Couldn’t connect to OpenAI. Check your internet connection and try again."
        case .unknown: return "The OpenAI session ended" + (code.isEmpty ? "." : " (\(code)).") + " Try connecting again."
        }
    }

    func retryDelay(after failures: Int) -> Double? {
        guard failures > 0, failures < 4 else { return nil }
        switch kind {
        case .network, .timeout, .unavailable: return pow(2, Double(failures - 1))
        case .rateLimited: return failures == 1 ? 10 : nil
        default: return nil
        }
    }

    static func server(_ error: [String: Any]) -> Self {
        let code = safeField(error["code"])
        let type = safeField(error["type"])
        let parameter = safeField(error["param"])
        let detail = error["message"] as? String ?? ""
        let kind = classify([code, type, detail].joined(separator: " "))
        return Self(kind: kind, detail: detail, code: code.isEmpty ? type : code, parameter: parameter)
    }

    static func transport(status: Int?, error: Error) -> Self {
        let kind: Kind
        switch status {
        case 401: kind = .invalidKey
        case 403, 404: kind = .access
        case 429: kind = .rateLimited
        case 400, 422: kind = .invalidRequest
        case 500, 502, 503, 504: kind = .unavailable
        default: kind = (error as? URLError)?.code == .timedOut ? .timeout : .network
        }
        return Self(kind: kind, detail: "", code: status.map(String.init) ?? "")
    }

    static func classify(_ raw: String) -> Kind {
        let text = raw.lowercased().replacingOccurrences(of: "_", with: " ")
        func has(_ pattern: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
        if has("incorrect api key|invalid api key|api key not valid|api key invalid|api key expired|api key not found|unauthenticated|invalid authentication|authentication error") { return .invalidKey }
        if has("quota|billing|credits|prepayment|spend limit") { return .billing }
        if has("model not found|model does not exist|do not have access|permission denied|insufficient permissions|permission error|access denied|unsupported model") { return .access }
        if has("rate limit|too many requests|per minute|requests per|429") { return .rateLimited }
        if has("invalid request|invalid value|missing required|invalid type|unknown parameter|max decimal places|response modalit") { return .invalidRequest }
        if has("unavailable|internal error|server error|try again later|deadline|503|500") { return .unavailable }
        return .unknown
    }
}

enum LiveEvent {
    case ready
    case outputText(String)
    case inputText(String)
    case speechCommitted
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

/// One WebSocket connection to the OpenAI Realtime API. Make a new one to reconnect.
/// Everything, callbacks included, runs on the main queue.
final class LiveClient: NSObject {
    static var model: String { AssistantModel.selected() }
    private let socketModel: String
    init(selectedModel: String = AssistantModel.liveMini) {
        socketModel = selectedModel
        super.init()
    }
    static let transcriptionModel = "gpt-4o-mini-transcribe"
    var onUsage: ((UsageEvent) -> Void)?
    private var usageFeed = UsageFeed()
    var onItemAccepted: ((String) -> Void)?
    var onEvent: ((LiveEvent) -> Void)?
    private(set) var isReady = false
    private var session: URLSession?
    private var task: URLSessionWebSocketTask?
    private var finished = false
    private var responseActive = false
    private var pendingReply = false
    private var userSpeaking = false
    private var suppressActions = false
    private var lastSpeechID: String?
    private var imageItems: [String] = []

    func connect(apiKey: String, tools: [[String: Any]], resumeHandle: String?) {
        var url = URLComponents(string: "wss://api.openai.com/v1/realtime")!
        url.queryItems = [URLQueryItem(name: "model", value: socketModel)]
        var request = URLRequest(url: url.url!)
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        let session = URLSession(configuration: .ephemeral, delegate: nil, delegateQueue: .main)
        self.session = session
        let task = session.webSocketTask(with: request)
        self.task = task
        task.maximumMessageSize = 16 * 1024 * 1024
        task.resume()
        receive()
        send(Self.setupMessage(tools: tools))
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            guard let self, !self.finished, !self.isReady else { return }
            self.finish(LiveFailure(kind: .timeout, detail: "OpenAI session setup timed out."))
        }
    }

    static func setupMessage(tools: [[String: Any]]) -> [String: Any] {
        ["type": "session.update", "session": [
            "type": "realtime", "instructions": Prompt.instruction,
            // Boomerang uses audio as input and always returns text on screen.
            "output_modalities": ["text"],
            "tools": tools, "tool_choice": "auto",
            "audio": [
                "input": ["format": ["type": "audio/pcm", "rate": 24000],
                          "transcription": ["model": Self.transcriptionModel],
                          // Binary Double(0.6) serializes with 17 places on macOS, which Realtime rejects.
                          "turn_detection": ["type": "server_vad", "threshold": NSDecimalNumber(string: "0.6"),
                                             "silence_duration_ms": 600, "create_response": false, "interrupt_response": true]],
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
    func sendText(_ text: String, testOnly: Bool = false) {
        guard isReady else { return }
        lastSpeechID = nil
        cancelResponse()
        send(["type":"conversation.item.create","item":["type":"message","role":"user","content":[["type":"input_text","text":text]]]])
        requestReply(testOnly: testOnly)
    }
    static func imageID() -> String {
        "img_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(24)
    }

    func sendFrame(_ jpeg: Data) {
        guard isReady else { return }
        let id = Self.imageID()
        send(["type":"conversation.item.create","item":["id":id,"type":"message","role":"user","content":[["type":"input_image","image_url":"data:image/jpeg;base64,"+jpeg.base64EncodedString()]]]])
        imageItems.append(id)
        if imageItems.count > 3 {
            send(["type":"conversation.item.delete","item_id":imageItems.removeFirst()])
        }
    }
    func sendToolResponses(_ responses: [ToolResponse], continueTurn: Bool = true) {
        guard isReady else { return }
        for response in responses {
            let data = (try? JSONSerialization.data(withJSONObject: response.body)) ?? Data("{}".utf8)
            send(["type":"conversation.item.create","item":["type":"function_call_output","call_id":response.id,"output":String(decoding:data,as:UTF8.self)]])
            if let frame = response.screenshot { sendFrame(frame) }
        }
        if continueTurn { requestReply() }
    }
    private func requestReply(testOnly: Bool = false) {
        if responseActive || userSpeaking { pendingReply = true; return }
        suppressActions = false
        responseActive = true
        if testOnly {
            send(["type": "response.create", "response": ["max_output_tokens": 16, "tool_choice": "none",
                                                          "output_modalities": ["text"]]])
        } else {
            send(["type": "response.create"])
        }
    }
    func cancelResponse() {
        let shouldCancel = responseActive && !suppressActions
        suppressActions = true
        pendingReply = false
        if shouldCancel { send(["type":"response.cancel"]) }
    }
    private func send(_ message: [String: Any]) {
        guard !finished, let data = try? JSONSerialization.data(withJSONObject:message) else { return }
        task?.send(.string(String(decoding:data,as:UTF8.self))) { [weak self] error in
            guard let error else { return }
            DispatchQueue.main.async { self?.transportFailed(error) }
        }
    }
    private func transportFailed(_ error: Error) {
        let status = (task?.response as? HTTPURLResponse)?.statusCode
        finish(.transport(status: status, error: error))
    }
    func close() {
        if usageFeed.awaitingUsage || responseActive { onUsage?(.interrupted) }
        onUsage = nil
        finished = true; isReady = false; onEvent = nil; onItemAccepted = nil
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
                case .failure(let error): self.transportFailed(error)
                }
            }
        }
    }
    func handle(_ message: [String:Any]) {
        guard !finished else { return }
        let type = message["type"] as? String ?? ""
        // Apply the same deduplication to action dispatch as to billing. A repeated
        // completion must not clear a newer request or replay an earlier click.
        let event = usageFeed.observe(message)
        if type == "response.done", event == nil { return }
        if let event {
            if type == "response.done" { responseActive = false }
            onUsage?(event)
            guard !finished else { return }
        }
        if ["conversation.item.added", "conversation.item.created", "conversation.item.done"].contains(type),
           let item = message["item"] as? [String: Any], let id = item["id"] as? String {
            onItemAccepted?(id)
        }
        if type == "error" {
            let error = message["error"] as? [String:Any] ?? [:]
            let code = error["code"] as? String ?? ""
            if code == "response_cancel_not_active" { return }
            finish(.server(error))
            return
        }
        if type == "session.updated" { isReady = true }
        if type == "input_audio_buffer.speech_started" {
            lastSpeechID = nil
            userSpeaking = true
            pendingReply = false
            suppressActions = true
        }
        if type == "input_audio_buffer.committed" {
            userSpeaking = false
            lastSpeechID = message["item_id"] as? String
            pendingReply = false
            onEvent?(.speechCommitted)
            requestReply()
            return
        }
        if type == "conversation.item.input_audio_transcription.completed",
           let id = message["item_id"] as? String, id != lastSpeechID { return }
        if type == "response.output_text.delta" && suppressActions { return }
        if type == "response.created" { responseActive = true }
        if type == "response.done" { responseActive = false }
        for event in Self.parse(message) {
            if case .closed(let failure) = event { finish(failure); return }
            // Completion of a cancelled response belongs to the old turn.
            if type == "response.done" && suppressActions { continue }
            onEvent?(event)
        }
        if type == "response.done", pendingReply, !userSpeaking { pendingReply = false; requestReply() }
    }
    static func parse(_ message: [String:Any]) -> [LiveEvent] {
        switch message["type"] as? String {
        case "session.updated": return [.ready]
        case "input_audio_buffer.speech_started": return [.interrupted]
        case "conversation.item.input_audio_transcription.completed": return [.inputText(message["transcript"] as? String ?? "")]
        // Ignore any unexpected audio output event. The session is configured for text only.
        case "response.output_audio.delta": return []
        case "response.output_text.delta": return [.outputText(message["delta"] as? String ?? "")]
        case "response.done":
            let response = message["response"] as? [String:Any] ?? [:]
            if response["status"] as? String == "failed" {
                let details = response["status_details"] as? [String: Any]
                return [.closed(.server(details?["error"] as? [String: Any] ?? [:]))]
            }
            if response["status"] as? String == "cancelled" { return [.turnComplete] }
            guard response["status"] as? String == "completed" else { return [.turnComplete] }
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
        let baseURL = URL(string: "https://api.openai.com/v1/models")!
        var request = URLRequest(url: baseURL.appendingPathComponent(model))
        request.setValue("Bearer \(key)",forHTTPHeaderField:"Authorization"); request.timeoutInterval = 15
        do {
            let (data,response) = try await URLSession.shared.data(for:request)
            if (response as? HTTPURLResponse)?.statusCode == 200 { return nil }
            let object = (try? JSONSerialization.jsonObject(with:data)) as? [String:Any]
            return LiveFailure.server(object?["error"] as? [String: Any] ?? [:]).message
        } catch { return "Could not reach OpenAI: \(error.localizedDescription)" }
    }
}
