import Foundation
import Testing
@testable import Boomerang

/// Exercise the same event path as the socket, without connecting or touching app preferences.
@MainActor @Suite struct UsageTests {
    private func withMeter(_ check: (UsageMeter, LiveClient, UserDefaults) -> Void) {
        let name = "Boomerang.UsageTests." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: name) else {
            Issue.record("Could not create isolated preferences")
            return
        }
        defer { defaults.removePersistentDomain(forName: name) }
        let meter = UsageMeter(defaults: defaults)
        meter.begin(model: "gpt-realtime")
        let client = LiveClient()
        client.onUsage = { event in MainActor.assumeIsolated { _ = meter.receive(event) } }
        check(meter, client, defaults)
    }

    private var textUsage: [String: Any] {
        ["total_tokens": 105, "input_tokens": 100, "output_tokens": 5,
         "input_token_details": ["text_tokens": 100, "audio_tokens": 0, "image_tokens": 0,
                                 "cached_tokens": 10, "cached_tokens_details": ["text_tokens": 10]],
         "output_token_details": ["text_tokens": 5, "audio_tokens": 0]]
    }

    private func done(_ id: String, status: String = "completed", usage: [String: Any]? = nil,
                      output: [[String: String]] = []) -> [String: Any] {
        let response: [String: Any] = ["id": id, "status": status, "usage": usage ?? textUsage, "output": output]
        return ["type": "response.done", "event_id": UUID().uuidString, "response": response]
    }

    @Test func reportedSnapshotTakesPrecedenceOverConfiguredModel() {
        withMeter { meter, client, _ in
            #expect(meter.reportedModel == nil)
            let snapshot = "gpt-realtime-mini-2025-12-15"
            client.handle(["type": "session.created", "session": ["model": snapshot]])
            let audio = ["input": ["transcription": ["model": "gpt-4o-mini-transcribe"]]]
            client.handle(["type": "session.updated", "session": ["audio": audio]])
            #expect(meter.reportedModel == snapshot)
            #expect(meter.reportedTranscription == "gpt-4o-mini-transcribe")
            client.handle(done("resp_mini"))
            // 90 standard inputs, 10 cached inputs and 5 outputs, all at mini rates.
            #expect(meter.session.nanoUSD == 66_600)
            #expect(!meter.session.incomplete)
        }
    }

    @Test func cachedTokensAreSubsetsOfEachInputModality() {
        withMeter { meter, client, _ in
            let cache = ["text_tokens": 20, "image_tokens": 30, "audio_tokens": 10]
            let input: [String: Any] = ["text_tokens": 100, "image_tokens": 80, "audio_tokens": 20,
                                        "cached_tokens": 60, "cached_tokens_details": cache]
            let usage: [String: Any] = ["total_tokens": 210, "input_tokens": 200, "output_tokens": 10,
                                        "input_token_details": input,
                                        "output_token_details": ["text_tokens": 7, "audio_tokens": 3]]
            client.handle(done("resp_mixed", usage: usage))
            #expect(meter.session.tokens == 210)
            #expect(meter.session.cachedTokens == 60)
            // Text 328,000 + image 265,000 + audio 324,000 + outputs 304,000 nanodollars.
            #expect(meter.session.nanoUSD == 1_221_000)
            #expect(!meter.session.incomplete)
        }
    }

    @Test func toolCallsAndReplayedResponseIDsAreCountedOnce() {
        withMeter { meter, client, _ in
            let tool = ["type": "function_call", "call_id": "test_call", "name": "click", "arguments": "{}"]
            client.handle(done("resp_tool", output: [tool]))
            client.handle(done("resp_tool", output: [tool]))
            client.handle(done("resp_final"))
            #expect(meter.session.responses == 2)
            #expect(meter.session.tokens == 210)
            #expect(meter.session.nanoUSD == 888_000)
        }
    }

    @Test func interruptedAndFailedResponsesStillCountReportedUsage() {
        withMeter { meter, client, _ in
            client.handle(["type": "session.updated"])
            client.handle(["type": "response.created", "response": ["id": "resp_cancel"]])
            client.cancelResponse()
            client.handle(done("resp_cancel", status: "cancelled"))
            client.handle(done("resp_cancel", status: "cancelled"))
            #expect(meter.session.nanoUSD == 444_000)
            client.handle(done("resp_failed", status: "failed"))
            #expect(!client.isReady)
            #expect(meter.session.responses == 2)
            #expect(meter.session.nanoUSD == 888_000)
        }
    }

    @Test func lateTranscriptsAreMeteredOncePerItemAndContentIndex() {
        withMeter { meter, client, _ in
            client.handle(["type": "input_audio_buffer.committed", "item_id": "current"])
            let usage: [String: Any] = ["type": "tokens", "total_tokens": 19, "input_tokens": 15,
                                        "input_token_details": ["text_tokens": 2, "audio_tokens": 13],
                                        "output_tokens": 4]
            for (item, index) in [("old", 0), ("old", 0), ("old", 1), ("current", 0)] {
                client.handle(["type": "conversation.item.input_audio_transcription.completed",
                               "event_id": UUID().uuidString, "item_id": item, "content_index": index,
                               "transcript": "Offline test", "usage": usage])
            }
            #expect(meter.session.responses == 0)
            #expect(meter.session.transcriptions == 3)
            #expect(meter.session.tokens == 57)
            #expect(meter.session.nanoUSD == 184_500)
            #expect(!meter.session.incomplete)
        }
    }

    @Test func unsupportedModelKeepsTokenCountsWithoutAssumingARate() {
        withMeter { meter, client, _ in
            client.handle(["type": "session.updated", "session": ["model": "gpt-realtime-unlisted"]])
            client.handle(done("unpriced"))
            #expect(meter.session.tokens == 105)
            #expect(meter.session.nanoUSD == 0)
            #expect(meter.session.incomplete)
            #expect(meter.today.incomplete)
            #expect(meter.month.incomplete)
        }
    }

    @Test func absentUsageMarksPreviouslyPricedTotalAsPartial() {
        withMeter { meter, client, _ in
            client.handle(done("priced"))
            client.handle(["type": "response.done", "response": ["id": "missing", "status": "completed"]])
            #expect(meter.session.incomplete)
            #expect(meter.session.nanoUSD == 444_000)
            #expect(meter.session.tokens == 105)
        }
    }

    @Test func relaunchAndNewSessionKeepDailyAndMonthlyTotals() {
        withMeter { _, client, defaults in
            client.handle(done("first"))
            let restored = UsageMeter(defaults: defaults)
            #expect(restored.session.nanoUSD == 444_000)
            #expect(restored.today.tokens == 105)
            #expect(restored.month.tokens == 105)
            restored.begin(model: "gpt-realtime-mini")
            #expect(restored.session.tokens == 0)
            #expect(restored.session.nanoUSD == 0)
            #expect(restored.today.nanoUSD == 444_000)
            #expect(restored.month.nanoUSD == 444_000)
            #expect(restored.reportedModel == nil)
        }
    }

    @Test func calendarRolloversDoNotResetAnOngoingSession() throws {
        let name = "Boomerang.UsageTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let calendar = Calendar.current
        var now = try #require(calendar.date(from: DateComponents(year: 2026, month: 3, day: 30, hour: 12)))
        let meter = UsageMeter(defaults: defaults, clock: { now })
        meter.begin(model: "gpt-realtime")
        meter.receive(.response(nil, textUsage))
        now = try #require(calendar.date(byAdding: .day, value: 1, to: now))
        #expect(meter.today.tokens == 0)
        #expect(meter.month.tokens == 105)
        meter.receive(.response(nil, textUsage))
        #expect(meter.today.tokens == 105)
        #expect(meter.month.tokens == 210)
        now = try #require(calendar.date(byAdding: .day, value: 1, to: now))
        #expect(meter.month.tokens == 0)
        meter.receive(.response(nil, textUsage))
        #expect(meter.month.tokens == 105)
        #expect(meter.session.tokens == 315)
    }

    @Test func unfinishedRequestsMarkTheSubtotalAsPartialOnlyOnce() {
        withMeter { meter, client, _ in
            client.handle(done("normal"))
            client.handle(["type": "response.created", "response": ["id": "unfinished"]])
            client.close()
            client.close()
            client.handle(done("unfinished"))
            #expect(meter.session.incomplete)
            #expect(meter.session.nanoUSD == 444_000)
            #expect(meter.session.responses == 1)
            #expect(meter.session.tokensPerDollar == nil)
        }
    }

    @Test func inconsistentCacheSplitsAndMissingModalityAreNotGuessed() {
        withMeter { meter, client, _ in
            let input = ["text_tokens": 15, "audio_tokens": 5, "cached_tokens": 10]
            client.handle(done("mixed", usage: ["input_tokens": 20, "input_token_details": input, "output_tokens": 1]))
            client.handle(done("missing", usage: ["input_tokens": 125, "output_tokens": 3]))
            #expect(meter.session.tokens == 149)
            #expect(meter.session.incomplete)
            #expect(meter.session.nanoUSD == 0)
            #expect(UsageDisplay.cost(meter.session) == "—")
        }
    }

    @Test func tinyDollarAmountsAndEffectiveRateStayVisible() {
        withMeter { meter, client, _ in
            #expect(UsageDisplay.cost(meter.session) == "$0.00")
            #expect(UsageDisplay.dollars(60) == "<$0.000001")
            client.handle(done("tiny"))
            #expect(UsageDisplay.cost(meter.session) == "$0.000444")
            #expect(meter.session.tokensPerDollar == 236_486)
        }
    }

    @Test func localRecordExcludesTurnContentAndEventIDs() {
        withMeter { _, client, defaults in
            let tool = [["type":"function_call","call_id":"private-identifier","name":"type","arguments":"{\"text\":\"private-message\"}"]]
            client.handle(done("private-response", output: tool))
            client.handle(["type": "conversation.item.input_audio_transcription.completed",
                           "item_id": "private-item", "transcript": "private-transcript",
                           "usage": ["input_tokens": 1, "input_token_details": ["audio_tokens": 1], "output_tokens": 0]])
            let data = defaults.data(forKey: "boomerang.localUsage.v1")
            #expect(data != nil)
            #expect(!(String(decoding: data ?? Data(), as: UTF8.self).contains("private-")))
        }
    }
}
