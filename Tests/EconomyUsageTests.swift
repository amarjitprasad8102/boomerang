import Foundation
import Testing
@testable import Boomerang

@MainActor @Suite struct EconomyUsageTests {
    private typealias Item = [String: Any]

    private func isolated(_ body: (UserDefaults) throws -> Void) throws {
        let name = "Boomerang.EconomyUsageTests." + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        try body(defaults)
    }

    @Test func economyIsDefaultAndExplicitLiveChoicePersists() throws {
        try isolated { defaults in
            #expect(AssistantModel.selected(in: defaults) == AssistantModel.economy)
            #expect(AssistantModel.makeClient(model: AssistantModel.economy) is EconomyClient)
            for model in [AssistantModel.liveMini, AssistantModel.original] {
                defaults.set(model, forKey: "openaiModel")
                #expect(AssistantModel.selected(in: defaults) == model)
                #expect(AssistantModel.makeClient(model: model) is LiveClient)
            }
        }
    }

    @Test func cacheAndReasoningAreEachCountedOnce() {
        let detail: Item = ["cached_tokens": 4000, "cache_write_tokens": 7000,
                            "cache_write_tokens_details": ["ttl_30m_tokens": 5000, "ttl_12h_tokens": 2000]]
        let report: Item = ["input_tokens": 12000, "output_tokens": 500, "total_tokens": 12500,
                            "input_tokens_details": detail, "output_tokens_details": ["reasoning_tokens": 100]]
        let entry = UsageTotals.luna(report, model: AssistantModel.economy)
        #expect(!entry.incomplete)
        #expect(entry.tokens == 12500)
        #expect(entry.cachedTokens == 4000)
        #expect(entry.amounts[.writes]?.tokens == 7000)
        #expect(entry.nanoUSD == 1_515_000)
    }

    @Test func shortAndExtendedContextPrices() {
        for (n, amount) in [(272000, 27_200_500), (272001, 54_400_950)] {
            let entry = UsageTotals.luna(["input_tokens": n, "output_tokens": 1], model: AssistantModel.economy)
            #expect(entry.nanoUSD == amount)
        }
        let standard = UsageTotals.luna(["input_tokens": 10000, "output_tokens": 250], model: AssistantModel.economy)
        #expect(standard.nanoUSD == 1_125_000)
    }

    @Test func missingInvalidAndUnpricedUsagePauseWhenLimited() throws {
        try isolated { defaults in
            let meter = UsageMeter(defaults: defaults)
            meter.begin(model: AssistantModel.economy)
            #expect(meter.receive(.interrupted) == nil)
            #expect(meter.receive(.responsesAPI(nil, nil)) != nil)
            let bad: Item = ["input_tokens": 100, "output_tokens": 5,
                             "input_tokens_details": ["cached_tokens": 55, "cache_write_tokens": 50]]
            #expect(meter.receive(.responsesAPI(nil, bad)) != nil)
            #expect(meter.receive(.responsesAPI("unknown", ["input_tokens": 11, "output_tokens": 1])) != nil)
            #expect(meter.session.incomplete && meter.month.tokens == 117)
            #expect(meter.month.nanoUSD == 0)
            defaults.set(0, forKey: UsageMeter.limitKey)
            #expect(meter.receive(.responsesAPI(nil, nil)) == nil)
        }
    }

    @Test func spendSurvivesModelSwitchAndResetsNextCalendarMonth() throws {
        try isolated { defaults in
            let calendar = Calendar.current
            var now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 12)))
            let meter = UsageMeter(defaults: defaults, clock: { now })
            #expect(meter.limit == 12)
            defaults.set(-1, forKey: UsageMeter.limitKey)
            #expect(meter.limit == 12)
            defaults.set(1, forKey: UsageMeter.limitKey)
            meter.begin(model: AssistantModel.economy)
            let dollar: Item = ["input_tokens": 0, "output_tokens": 2_000_000]
            #expect(meter.receive(.responsesAPI(AssistantModel.economy, dollar)) != nil)
            #expect(meter.month.nanoUSD == 1_000_000_000)
            now.addTimeInterval(92)
            meter.endSession()
            now.addTimeInterval(20)
            let restored = UsageMeter(defaults: defaults, clock: { now })
            #expect(restored.sessionSeconds == 92)
            #expect(restored.stopReason != nil)
            restored.begin(model: AssistantModel.liveMini)
            #expect(restored.session.tokens == 0 && restored.stopReason != nil)
            now = try #require(calendar.date(byAdding: .day, value: 2, to: now))
            #expect(restored.month.nanoUSD == 0 && restored.stopReason == nil)
            let live: Item = ["input_token_details": ["text_tokens": 100], "output_tokens": 1]
            #expect(restored.receive(.response(nil, live)) == nil)
            #expect(restored.month.nanoUSD == 62_400)
        }
    }

    @Test func loadsOldLedgerWithNoSessionDuration() throws {
        try isolated { defaults in
            let meter = UsageMeter(defaults: defaults)
            meter.begin(model: AssistantModel.original)
            meter.receive(.response(nil, ["input_token_details": ["text_tokens": 100], "output_tokens": 1]))
            let key = "boomerang.localUsage.v1"
            let data = try #require(defaults.data(forKey: key))
            var old = try #require(try JSONSerialization.jsonObject(with: data) as? Item)
            old.removeValue(forKey: "sessionSeconds")
            defaults.set(try JSONSerialization.data(withJSONObject: old), forKey: key)
            let restored = UsageMeter(defaults: defaults)
            #expect(restored.sessionSeconds == nil)
            #expect(restored.month.nanoUSD == 416_000)
        }
    }

    @Test func liveLimitStopsBeforeToolIsDispatched() throws {
        try isolated { defaults in
            defaults.set(1, forKey: UsageMeter.limitKey)
            let meter = UsageMeter(defaults: defaults)
            meter.begin(model: AssistantModel.original)
            let client = LiveClient(selectedModel: AssistantModel.original)
            var stopped = false
            client.onUsage = { [weak client] event in
                MainActor.assumeIsolated {
                    if meter.receive(event) != nil {
                        stopped = true
                        client?.close()
                    }
                }
            }
            client.onEvent = { event in
                if case .toolCalls = event { Issue.record("Dispatched after budget stop") }
            }
            let report: Item = ["input_token_details": ["text_tokens": 250000], "output_tokens": 1]
            let call = ["type": "function_call", "call_id": "fixture", "name": "click", "arguments": "{}"]
            let response: Item = ["id": "example", "status": "completed", "output": [call], "usage": report]
            client.handle(["type": "response.done", "response": response])
            #expect(stopped && meter.month.nanoUSD == 1_000_016_000)
        }
    }
}
