import Foundation
import Testing
@testable import Boomerang

@MainActor @Suite struct EconomyClientTests {
    private typealias Item = [String: Any]
    private let tools: [Item] = [
        ["type": "function", "name": "look_again"],
        ["type": "function", "name": "click", "parameters": ["type": "object", "properties": ["x": ["type": "number"]]]]
    ]
    private let call: Item = ["type": "function_call", "call_id": "test-call", "name": "look_again", "arguments": "{}"]
    private let answer: Item = ["type": "message", "content": [["type": "output_text", "text": "Finished."]]]
    private let usage: Item = ["input_tokens": 517, "output_tokens": 17, "input_tokens_details": ["cached_tokens": 256]]

    private func http(_ request: URLRequest, _ body: Item, _ status: Int = 200) throws -> (Data, URLResponse) {
        let url = try #require(request.url)
        let response = try #require(HTTPURLResponse(url: url, statusCode: status,
                                                    httpVersion: "HTTP/1.1", headerFields: nil))
        return (try JSONSerialization.data(withJSONObject: body), response)
    }

    private func requestBody(_ request: URLRequest) throws -> Item {
        let data = try #require(request.httpBody)
        return try #require(try JSONSerialization.jsonObject(with: data) as? Item)
    }

    private func waitUntil(_ predicate: () -> Bool) async {
        for _ in 0..<200 {
            if predicate() { return }
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        Issue.record("Timed out waiting for a local test response")
    }

    @Test func latestFrameOnlyAndOneRequestPerStep() async throws {
        var requests: [Item] = []
        var events = [String]()
        let client = EconomyClient { request in
            #expect(request.url?.absoluteString == "https://api.openai.com/v1/responses")
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture")
            let body = try requestBody(request)
            requests.append(body)
            return try http(request, ["status": "completed", "model": "gpt-6-luna",
                                      "usage": usage, "output": [requests.count == 1 ? call : answer]])
        }
        client.onUsage = { event in
            if case .responsesAPI(let model, let report) = event {
                #expect(model == "gpt-6-luna")
                #expect(report?["input_tokens"] as? Int == 517)
                events.append("usage")
            }
        }
        client.onEvent = { event in
            switch event {
            case .ready: events.append("ready")
            case .toolCalls(let calls):
                #expect(calls.count == 1)
                #expect(calls.first?.id == "test-call")
                events.append("action")
            case .outputText(let text): events.append(text)
            case .turnComplete: events.append("done")
            default: Issue.record("Unexpected event")
            }
        }
        client.connect(apiKey: "fixture", tools: tools, resumeHandle: nil)
        client.sendAudio(Data("ignored-audio".utf8))
        client.sendFrame(Data("old".utf8))
        client.sendFrame(Data("new".utf8))
        await Task.yield()
        #expect(requests.isEmpty)
        client.sendText("Observe")
        await waitUntil { events.contains("action") }
        #expect(events == ["ready", "usage", "action"])
        let first = try #require(requests.first)
        #expect(first["store"] as? Bool == false)
        #expect(first["parallel_tool_calls"] as? Bool == false)
        #expect(first["model"] as? String == "gpt-6-luna")
        #expect(first["max_output_tokens"] as? Int == 512)
        let decl = try #require(first["tools"] as? [Item])
        #expect(decl.count == 2)
        #expect(decl.allSatisfy { $0["strict"] as? Bool == false && $0["parameters"] is Item })
        let messages = try #require(first["input"] as? [Item])
        let content = try #require(messages.last?["content"] as? [Item])
        #expect(content.count == 2)
        #expect(content.last?["image_url"] as? String == "data:image/jpeg;base64," + Data("new".utf8).base64EncodedString())

        let response = ToolResponse(id: "test-call", name: "look_again", body: ["result": "ok"], screenshot: Data("after".utf8))
        client.sendToolResponses([response])
        client.sendToolResponses([response])
        await waitUntil { events.last == "done" }
        #expect(events == ["ready", "usage", "action", "usage", "Finished.", "done"])
        #expect(requests.count == 2)
        let follow = try #require(requests.last?["input"] as? [Item])
        #expect(follow.compactMap { $0["type"] as? String } == ["function_call", "function_call_output"])
        #expect(follow.compactMap { $0["call_id"] as? String } == ["test-call", "test-call"])
        #expect((follow.first?["content"] as? [Item])?.count == 1)
        let parts = try #require(follow.last?["output"] as? [Item])
        #expect(parts.last?["image_url"] as? String == "data:image/jpeg;base64," + Data("after".utf8).base64EncodedString())
        client.close()
    }

    @Test func resultsWithoutFreshScreensDoNotReplayOldImages() async {
        var requests = 0
        var finished = false
        let client = EconomyClient { request in
            requests += 1
            let json = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
            #expect(json.contains("input_image") == (requests == 1))
            return try http(request, ["status": "completed", "output": [requests == 1 ? call : answer], "usage": usage])
        }
        client.onEvent = { [weak client] event in
            if case .toolCalls = event {
                client?.sendToolResponses([ToolResponse(id: "test-call", name: "look_again", body: ["result": "No screen"])])
            }
            if case .turnComplete = event { finished = true }
        }
        client.connect(apiKey: "fixture", tools: tools, resumeHandle: nil)
        client.sendFrame(Data("old".utf8))
        client.sendText("Observe")
        await waitUntil { finished }
        #expect(requests == 2)
        client.close()
    }

    @Test func cancellationAndBudgetStopBlockLateActions() async {
        for budgetStop in [false, true] {
            var started = false
            var returned = false
            var interrupted = 0
            let client = EconomyClient { request in
                started = true
                if !budgetStop { try? await Task.sleep(nanoseconds: 10_000_000_000) }
                returned = true
                return try http(request, ["status": "completed", "output": [call], "usage": usage])
            }
            client.onUsage = { [weak client] event in
                if case .interrupted = event { interrupted += 1 }
                if case .responsesAPI = event, budgetStop { client?.close() }
            }
            client.onEvent = { event in
                if case .ready = event { return }
                Issue.record("Received a stale event")
            }
            client.connect(apiKey: "fixture", tools: tools, resumeHandle: nil)
            client.sendText("Observe")
            await waitUntil { started }
            if !budgetStop { client.cancelResponse() }
            await waitUntil { returned }
            #expect(interrupted == (budgetStop ? 0 : 1))
            client.close()
        }
    }

    @Test func partialAndInvalidActionsNeverExecute() async {
        for mode in ["incomplete", "multiple", "unknown", "diagnostic", "invalidArguments"] {
            var finished = false
            var reports = 0
            let client = EconomyClient { request in
                var action = call
                if mode == "unknown" { action["name"] = "unknown_action" }
                if mode == "invalidArguments" { action["arguments"] = "{" }
                if mode == "diagnostic" {
                    let body = try requestBody(request)
                    #expect(body["tool_choice"] as? String == "none")
                    #expect(body["max_output_tokens"] as? Int == 16)
                }
                return try http(request, ["status": mode == "incomplete" ? "incomplete" : "completed",
                                          "output": mode == "multiple" ? [action, call] : [action], "usage": usage])
            }
            client.onEvent = { event in
                if case .toolCalls = event { Issue.record("Executed \(mode)") }
                if case .turnComplete = event { finished = true }
            }
            client.onUsage = { _ in reports += 1 }
            client.connect(apiKey: "fixture", tools: tools, resumeHandle: nil)
            client.sendText("Test", testOnly: mode == "diagnostic")
            await waitUntil { finished }
            #expect(reports == 1)
            client.close()
        }
    }

    @Test func pausesRunawayLoopsAndAcceptsNextCommand() async {
        var turns = 0
        var calls = 0
        let client = EconomyClient { request in
            let body = try requestBody(request)
            let input = try #require(body["input"] as? [Item])
            #expect(input.count <= 5)
            return try http(request, ["status": "completed", "output": [turns == 0 ? call : answer], "usage": usage])
        }
        client.onEvent = { [weak client] event in
            if case .toolCalls = event {
                calls += 1
                client?.sendToolResponses([ToolResponse(id: "test-call", name: "look_again", body: ["result": "ok"])])
            }
            if case .turnComplete = event { turns += 1 }
        }
        client.connect(apiKey: "fixture", tools: tools, resumeHandle: nil)
        client.sendText("Observe")
        await waitUntil { turns == 1 }
        #expect(calls == EconomyClient.actionLimit)
        client.sendText("Follow up")
        await waitUntil { turns == 2 }
        #expect(calls == EconomyClient.actionLimit)
        client.close()
    }

    @Test func apiErrorClosesWithoutEchoingServerData() async {
        var failed = false
        let client = EconomyClient { request in
            try http(request, ["error": ["message": "Server-provided secret"]], 401)
        }
        client.onEvent = { event in
            if case .closed(let failure) = event {
                #expect(failure.kind == .invalidKey)
                #expect(!failure.message.contains("secret"))
                failed = true
            }
        }
        client.connect(apiKey: "fixture", tools: tools, resumeHandle: nil)
        client.sendText("Observe")
        await waitUntil { failed }
        #expect(!client.isReady)
    }
}
