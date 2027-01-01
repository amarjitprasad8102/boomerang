import Foundation

/// One stateless Responses request per user command or tool result. Idle screen
/// refreshes replace an in-memory image. No audio, image stream or stored API thread.
@MainActor
final class EconomyClient: AssistantClient {
    private typealias Item = [String: Any]
    typealias Transport = @MainActor (URLRequest) async throws -> (Data, URLResponse)
    static let model = AssistantModel.economy
    static let actionLimit = 12
    var onEvent: ((LiveEvent) -> Void)?
    var onUsage: ((UsageEvent) -> Void)?
    private(set) var isReady = false

    private struct Pending {
        let call: ToolCall
        let input: [Item]
    }
    private struct Step {
        let action: Pending
        let result: String
    }

    private let transport: Transport
    private var key = ""
    private var tools: [Item] = []
    private var history: [Exchange] = []
    private var latestFrame: Data?
    private var command = ""
    private var pending: Pending?
    private var steps: [Step] = []
    private var actions = 0
    private var generation = 0
    private var request: Task<Void, Never>?
    private var sent = false

    init(transport: Transport? = nil) {
        if let transport { self.transport = transport }
        else {
            let session = URLSession(configuration: .ephemeral)
            self.transport = { try await session.data(for: $0) }
        }
    }

    func connect(apiKey: String, tools: [[String: Any]], resumeHandle: String?) {
        guard !isReady else { return }
        key = apiKey
        self.tools = tools.map { declaration in
            var tool = declaration
            // Responses defaults to strict schemas, but Boomerang has optional arguments.
            tool["strict"] = false
            if tool["parameters"] == nil {
                tool["parameters"] = ["type": "object", "properties": Item()]
            }
            return tool
        }
        isReady = true
        onEvent?(.ready)
    }

    func sendAudio(_ pcm16k: Data) {} // Speech recognition runs on device.
    func endAudioStream() {}
    func sendFrame(_ jpeg: Data) { if isReady { latestFrame = jpeg } }
    func sendHistory(_ exchanges: [Exchange]) { if isReady { history = Array(exchanges.suffix(2)) } }

    func sendText(_ text: String, testOnly: Bool = false) {
        guard isReady, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        cancelResponse()
        guard isReady else { return }
        command = text
        submit(testOnly: testOnly)
    }

    func sendToolResponses(_ responses: [ToolResponse], continueTurn: Bool = true) {
        guard isReady, let action = pending, responses.count == 1, let result = responses.first,
              result.id == action.call.id, result.name == action.call.name else { return }
        pending = nil
        guard continueTurn else { cancelResponse(); return }
        // DOM results may describe a different tab than the old desktop image.
        // Only a fresh observation should travel with a completed action.
        latestFrame = result.screenshot
        guard actions < Self.actionLimit else {
            finishTurn("Paused after \(Self.actionLimit) actions to limit spending. Check the result before asking me to continue.")
            return
        }
        guard let data = try? JSONSerialization.data(withJSONObject: result.body) else {
            finishTurn("I couldn’t read the result. Please check the screen before continuing.")
            return
        }
        steps.append(Step(action: action, result: String(decoding: data.prefix(12_000), as: UTF8.self)))
        steps = Array(steps.suffix(2))
        submit(testOnly: false)
    }

    private func input() -> [Item] {
        var input: [Item] = []
        for exchange in history {
            for (role, text) in [("user", exchange.heard), ("assistant", exchange.said)] where !text.isEmpty {
                input.append(["role": role, "content": String(text.prefix(1_000))])
            }
        }
        func content(_ text: String, frame: Bool) -> [Item] {
            var parts: [Item] = [["type": "input_text", "text": text]]
            if frame, let latestFrame {
                parts.append(["type": "input_image", "image_url": "data:image/jpeg;base64," + latestFrame.base64EncodedString()])
            }
            return parts
        }
        input.append(["role": "user", "content": content(command, frame: steps.isEmpty)])
        // Never keep a call without its result or put screen contents in an instruction.
        for (index, step) in steps.enumerated() {
            let last = index == steps.count - 1
            input += step.action.input
            input.append(["type": "function_call_output", "call_id": step.action.call.id,
                          "output": content(last ? step.result : String(step.result.prefix(500)), frame: last)])
        }
        return input
    }

    private func submit(testOnly: Bool) {
        guard isReady, request == nil else { return }
        let body: Item = [
            "model": Self.model, "store": false, "instructions": Prompt.instruction,
            "input": input(), "tools": tools, "tool_choice": testOnly ? "none" : "auto",
            "parallel_tool_calls": false, "reasoning": ["effort": "none"],
            "max_output_tokens": testOnly ? 16 : 512
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: body) else {
            fail(LiveFailure(kind: .invalidRequest, detail: "")); return
        }
        var post = URLRequest(url: URL(string: "https://api.openai.com/v1/responses")!, timeoutInterval: 45)
        post.httpMethod = "POST"
        post.httpBody = data
        post.setValue("application/json", forHTTPHeaderField: "Content-Type")
        post.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        let epoch = generation
        request = Task { [weak self, transport] in
            guard self?.generation == epoch, !Task.isCancelled else { return }
            self?.sent = true
            do {
                let (data, response) = try await transport(post)
                guard let self, self.generation == epoch, !Task.isCancelled else { return }
                self.request = nil
                self.sent = false
                self.consume(data, status: (response as? HTTPURLResponse)?.statusCode, testOnly: testOnly)
            } catch {
                guard let self, self.generation == epoch, !Task.isCancelled else { return }
                self.fail(.transport(status: nil, error: error))
            }
        }
    }

    private func consume(_ data: Data, status: Int?, testOnly: Bool) {
        let response = (try? JSONSerialization.jsonObject(with: data)) as? Item ?? [:]
        let epoch = generation
        if status == 200 || response["usage"] != nil {
            onUsage?(.responsesAPI(response["model"] as? String, response["usage"] as? Item))
        }
        // Reporting usage can synchronously close this session at the spending limit.
        guard isReady, generation == epoch else { return }
        if status != 200 || response["error"] is Item {
            var failure = LiveFailure.server(response["error"] as? Item ?? [:])
            if failure.kind == .unknown, status != 200 {
                failure = .transport(status: status, error: URLError(.badServerResponse))
            }
            fail(failure)
            return
        }
        guard response["status"] as? String == "completed", let output = response["output"] as? [Item] else {
            finishTurn("The response was incomplete. I stopped before taking another action.")
            return
        }
        let calls = output.filter { $0["type"] as? String == "function_call" }
        let parts = output.flatMap { $0["content"] as? [Item] ?? [] }
        let text = parts.compactMap { part -> String? in
            switch part["type"] as? String {
            case "output_text": return part["text"] as? String
            case "refusal": return part["refusal"] as? String
            default: return nil
            }
        }.joined(separator: "\n")
        guard let item = calls.first else {
            finishTurn(text.isEmpty ? "No answer was returned. Please try again." : text)
            return
        }
        guard !testOnly, calls.count == 1, !parts.contains(where: { $0["type"] as? String == "refusal" }),
              item["status"] == nil || item["status"] as? String == "completed",
              let id = item["call_id"] as? String, !id.isEmpty, let name = item["name"] as? String,
              tools.contains(where: { $0["name"] as? String == name }),
              let arguments = item["arguments"] as? String,
              let args = (try? JSONSerialization.jsonObject(with: Data(arguments.utf8))) as? Item else {
            finishTurn("I couldn’t verify the requested action, so I stopped.")
            return
        }
        let call = ToolCall(id: id, name: name, args: args)
        let reasoning = output.filter { $0["type"] as? String == "reasoning" && $0["encrypted_content"] is String }
        let function: Item = ["type": "function_call", "call_id": id, "name": name, "arguments": arguments]
        pending = Pending(call: call, input: reasoning + [function])
        actions += 1
        onEvent?(.toolCalls([call]))
    }

    private func finishTurn(_ text: String) {
        let epoch = generation
        history = Array((history + [Exchange(heard: command, said: text)]).suffix(2))
        steps.removeAll()
        command = ""
        onEvent?(.outputText(text))
        if isReady, epoch == generation { onEvent?(.turnComplete) }
    }

    func cancelResponse() {
        generation += 1
        request?.cancel()
        request = nil
        pending = nil
        steps.removeAll()
        command = ""
        actions = 0
        if sent {
            sent = false
            onUsage?(.interrupted)
        }
    }

    func close() {
        isReady = false
        cancelResponse()
        key = ""
        latestFrame = nil
        history.removeAll()
        onEvent = nil
        onUsage = nil
    }

    private func fail(_ failure: LiveFailure) {
        let callback = onEvent
        close()
        callback?(.closed(failure))
    }
}
