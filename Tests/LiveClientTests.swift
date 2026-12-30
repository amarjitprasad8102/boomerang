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
        let events = LiveClient.parse(["type": "response.output_text.delta", "delta": "Please click Continue."])
        #expect(events.count == 1)
        if case .outputText(let text) = events[0] {
            #expect(text == "Please click Continue.")
        } else {
            Issue.record("Expected a text-only assistant event")
        }
    }
}
