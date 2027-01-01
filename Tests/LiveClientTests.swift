import Foundation
import Testing
@testable import Boomerang

@Suite struct LiveClientTests {
    @Test func realtimeSessionIsInputAudioAndOutputTextOnly() {
        let message = LiveClient.setupMessage(tools: [])
        let session = message["session"] as? [String: Any]
        #expect(message["type"] as? String == "session.update")
        #expect(session?["output_modalities"] as? [String] == ["text"])
        let audio = session?["audio"] as? [String: Any]
        #expect(audio?["input"] != nil)
        #expect(audio?["output"] == nil)
        #expect(Prompt.instruction.contains("Never speak or request audio output"))
    }

    @Test func unexpectedAudioOutputIsDiscarded() {
        #expect(LiveClient.parse(["type": "response.output_audio.delta", "delta": "AQID"]).isEmpty)
        #expect(LiveClient.parse(["type": "response.output_audio_transcript.delta", "delta": "Unexpected"]).isEmpty)
        let events = LiveClient.parse(["type": "response.output_text.delta", "delta": "Please click Continue."])
        #expect(events.count == 1)
        if case .outputText(let text) = events[0] {
            #expect(text == "Please click Continue.")
        } else {
            Issue.record("Expected a text-only assistant event")
        }
    }

    @Test func thresholdIsExactInTheSerializedRequest() throws {
        // Decoding the JSON back into a Double would hide the 17-digit precision bug.
        let data = try JSONSerialization.data(withJSONObject: LiveClient.setupMessage(tools: []))
        let request = String(decoding: data, as: UTF8.self)
        #expect(request.range(of: #""threshold"\s*:\s*0\.6\s*[,}]"#, options: .regularExpression) != nil)
    }

    @Test func imageIDsFitTheRealtimeItemLimit() {
        let ids = (0..<10).map { _ in LiveClient.imageID() }
        #expect(Set(ids).count == ids.count)
        #expect(ids.allSatisfy { $0.hasPrefix("img_") && $0.utf8.count <= 32 })
    }

    @Test func permanentFailuresStopImmediately() {
        let field = "session.audio.input.turn_detection.threshold"
        let invalid = LiveFailure.server(["type": "invalid_request_error", "code": "invalid_value",
                                          "param": field, "message": "Max decimal places exceeded"])
        #expect(invalid.kind == .invalidRequest)
        #expect(invalid.message.contains(field))
        #expect(invalid.retryDelay(after: 1) == nil)
        for (status, expected) in [(401, LiveFailure.Kind.invalidKey), (403, .access), (400, .invalidRequest)] {
            let failure = LiveFailure.transport(status: status, error: URLError(.badServerResponse))
            #expect(failure.kind == expected)
            #expect(failure.retryDelay(after: 1) == nil)
        }
    }

    @Test func transientFailuresHaveBoundedRetries() {
        for kind in [LiveFailure.Kind.network, .timeout, .unavailable] {
            let failure = LiveFailure(kind: kind, detail: "")
            let delays = (1...6).compactMap { failure.retryDelay(after: $0) }
            #expect(delays == [1, 2, 4])
        }
        let limited = LiveFailure.transport(status: 429, error: URLError(.badServerResponse))
        #expect(limited.kind == .rateLimited)
        #expect(limited.retryDelay(after: 1) == 10)
        #expect(limited.retryDelay(after: 2) == nil)
    }

    @Test func invalidRequestsDoNotExposeArbitraryServerText() {
        let failure = LiveFailure.server(["type": "invalid_request_error", "code": "sk-placeholder",
                                          "param": "user supplied text", "message": "Untrusted message sk-placeholder"])
        #expect(failure.kind == .invalidRequest)
        #expect(failure.parameter.isEmpty)
        #expect(failure.code == "invalid_request_error")
        #expect(!failure.message.contains("sk-placeholder"))
        #expect(!failure.message.contains("Untrusted"))
    }

    private var toolOutput: [[String: String]] {
        [["type": "function_call", "call_id": "fake", "name": "click", "arguments": "{}"]]
    }

    @MainActor @Test func repeatedCompletionCannotRepeatAClick() {
        let client = LiveClient()
        var actions = 0
        client.onEvent = { event in
            if case .toolCalls(let calls) = event { actions += calls.count }
        }
        let response: [String: Any] = ["id": "once", "status": "completed", "output": toolOutput]
        let event: [String: Any] = ["type": "response.done", "response": response]
        client.handle(event)
        client.handle(event)
        #expect(actions == 1)
    }

    @MainActor @Test func failedResponseClosesOnceWithoutRunningTools() throws {
        let client = LiveClient()
        var events: [LiveEvent] = []
        client.onEvent = { events.append($0) }
        client.handle(["type": "session.updated"])
        let failure: [String: Any] = ["status": "failed", "output": toolOutput,
                                      "status_details": ["error": ["code": "insufficient_quota"]]]
        client.handle(["type": "response.done", "response": failure])
        client.handle(["type": "response.done", "response": ["status": "completed", "output": toolOutput]])
        #expect(!client.isReady)
        try #require(events.count == 2)
        guard case .closed(let error) = events.last else { Issue.record("Expected a failure"); return }
        #expect(error.kind == .billing)
        #expect(error.retryDelay(after: 1) == nil)
    }

    @MainActor @Test func speechInterruptsOldReplyEvenWhenItCompletesAfterCommit() {
        // Drive the same callbacks as the socket receiver without ever opening a socket.
        let client = LiveClient()
        var events: [String] = []
        client.onEvent = { event in
            switch event {
            case .outputText(let text): events.append(text)
            case .interrupted: events.append("interrupt")
            case .speechCommitted: events.append("commit")
            case .inputText(let text): events.append(text)
            case .toolCalls: events.append("tool")
            case .turnComplete: events.append("end")
            default: break
            }
        }
        client.handle(["type": "session.updated"])
        client.sendText("First request")
        client.handle(["type": "response.created"])
        client.handle(["type": "response.output_text.delta", "delta": "First"])
        client.handle(["type": "input_audio_buffer.speech_started"])
        client.handle(["type": "input_audio_buffer.committed", "item_id": "new"])
        client.handle(["type": "response.output_text.delta", "delta": "discard"])
        client.handle(["type": "response.done", "response": ["status": "completed", "output": toolOutput]])
        client.handle(["type": "response.created"])
        client.handle(["type": "response.output_text.delta", "delta": "Sec"])
        client.handle(["type": "conversation.item.input_audio_transcription.completed", "item_id": "old", "transcript": "stale"])
        client.handle(["type": "conversation.item.input_audio_transcription.completed", "item_id": "new", "transcript": "current"])
        client.handle(["type": "response.output_text.delta", "delta": "ond"])
        client.handle(["type": "response.done", "response": ["status": "completed"]])
        #expect(events == ["First", "interrupt", "commit", "Sec", "current", "ond", "end"])
    }

    @MainActor @Test func explicitCancelDropsLateActionsButAllowsFreshRequest() {
        let client = LiveClient()
        client.handle(["type": "session.updated"])
        var tools: [String] = []
        client.onEvent = { event in
            if case .toolCalls(let calls) = event { tools += calls.map(\.id) }
        }
        let complete: [String: Any] = ["type": "response.done", "response": ["status": "completed", "output": toolOutput]]
        client.sendText("First request")
        client.cancelResponse()
        client.handle(complete)
        #expect(tools.isEmpty)
        client.sendText("New request")
        client.handle(complete)
        #expect(tools == ["fake"])
    }
}
