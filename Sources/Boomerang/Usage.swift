import Foundation
import Combine

/// Standard OpenAI prices in nanodollars per token. One dollar per million = 1,000.
/// https://developers.openai.com/api/docs/pricing.md (Realtime and transcription).
/// Only explicit model IDs are priced. Record costs when received so new prices
/// do not change previously recorded amounts.
struct TokenRates {
    let text: Int64
    let audio: Int64
    let image: Int64
    let cachedText: Int64
    let cachedAudio: Int64
    let cachedImage: Int64
    let output: Int64
    let audioOutput: Int64

    static func realtime(_ model: String) -> Self? {
        switch model {
        case "gpt-realtime", "gpt-realtime-2025-08-28", "gpt-realtime-1.5":
            return Self(text: 4000, audio: 32000, image: 5000, cachedText: 400,
                        cachedAudio: 400, cachedImage: 500, output: 16000, audioOutput: 64000)
        case "gpt-realtime-2", "gpt-realtime-2.1":
            return Self(text: 4000, audio: 32000, image: 5000, cachedText: 400,
                        cachedAudio: 400, cachedImage: 500, output: 24000, audioOutput: 64000)
        case "gpt-realtime-mini", "gpt-realtime-mini-2025-10-06", "gpt-realtime-mini-2025-12-15",
             "gpt-realtime-2.1-mini":
            return Self(text: 600, audio: 10000, image: 800, cachedText: 60,
                        cachedAudio: 300, cachedImage: 80, output: 2400, audioOutput: 20000)
        default: return nil
        }
    }

    static func transcription(_ model: String) -> (text: Int64, audio: Int64, output: Int64)? {
        switch model {
        case "gpt-4o-mini-transcribe", "gpt-4o-mini-transcribe-2025-12-15", "gpt-4o-mini-transcribe-2025-03-20":
            return (1250, 3000, 5000)
        default: return nil
        }
    }
}

enum UsageCategory: String, Codable, CaseIterable {
    case text, image, audio, cached, output, transcription, unpriced
}

struct UsageAmount: Codable {
    var tokens = 0
    var nanoUSD: Int64 = 0
}

struct UsageTotals: Codable {
    var amounts: [UsageCategory: UsageAmount] = [:]
    var responses = 0
    var transcriptions = 0
    var incomplete = false
    var tokens: Int { amounts.values.reduce(0) { $0 + $1.tokens } }
    var nanoUSD: Int64 { amounts.values.reduce(0) { $0 + $1.nanoUSD } }
    var cachedTokens: Int { amounts[.cached]?.tokens ?? 0 }
    var tokensPerDollar: Int? {
        guard !incomplete, nanoUSD > 0 else { return nil }
        return Int(Double(tokens) * 1_000_000_000 / Double(nanoUSD))
    }

    mutating func merge(_ entry: Self) {
        responses += entry.responses
        transcriptions += entry.transcriptions
        incomplete = incomplete || entry.incomplete
        for (category, amount) in entry.amounts {
            amounts[category, default: UsageAmount()].tokens += amount.tokens
            amounts[category, default: UsageAmount()].nanoUSD += amount.nanoUSD
        }
    }

    private mutating func add(_ category: UsageCategory, _ count: Int, rate: Int64) {
        guard count > 0 else { return }
        amounts[category, default: UsageAmount()].tokens += count
        amounts[category, default: UsageAmount()].nanoUSD += Int64(count) * rate
    }

    /// Cache counts are subsets of input counts. Never price a cached token twice.
    static func entry(_ usage: [String: Any]?, model: String, transcription: Bool) -> Self {
        var result = Self(responses: transcription ? 0 : 1, transcriptions: transcription ? 1 : 0)
        let reported = TokenReport(usage)
        func unpriced() -> Self {
            var missing = result
            missing.incomplete = true
            missing.add(.unpriced, reported.total, rate: 0)
            return missing
        }
        guard reported.valid else { return unpriced() }
        if transcription {
            guard let prices = TokenRates.transcription(model), reported.image == 0,
                  reported.cached == 0, reported.audioOutput == 0 else { return unpriced() }
            result.add(.transcription, reported.audio, rate: prices.audio)
            result.add(.transcription, reported.text, rate: prices.text)
            result.add(.transcription, reported.output, rate: prices.output)
            return result
        }
        guard let prices = TokenRates.realtime(model) else { return unpriced() }
        result.add(.text, reported.text - reported.cachedText, rate: prices.text)
        result.add(.audio, reported.audio - reported.cachedAudio, rate: prices.audio)
        result.add(.image, reported.image - reported.cachedImage, rate: prices.image)
        result.add(.cached, reported.cachedText, rate: prices.cachedText)
        result.add(.cached, reported.cachedAudio, rate: prices.cachedAudio)
        result.add(.cached, reported.cachedImage, rate: prices.cachedImage)
        result.add(.output, reported.output - reported.audioOutput, rate: prices.output)
        result.add(.output, reported.audioOutput, rate: prices.audioOutput)
        return result
    }
}

/// Decode only billing fields. Missing or inconsistent modality splits cannot yield
/// a reliable dollar amount, though the total token count can still be displayed.
private struct TokenReport {
    var total = 0
    var text = 0, audio = 0, image = 0, output = 0, audioOutput = 0
    var cachedText = 0, cachedAudio = 0, cachedImage = 0
    var cached: Int { cachedText + cachedAudio + cachedImage }
    var valid = false

    init(_ usage: [String: Any]?) {
        guard let usage else { return }
        var malformed = false
        func count(_ data: [String: Any], _ name: String, fallback: Int = 0) -> Int {
            guard let raw = data[name] else { return fallback }
            guard let n = raw as? Int, (0...1_000_000_000).contains(n) else {
                malformed = true
                return 0
            }
            return n
        }
        let input = usage["input_token_details"] as? [String: Any] ?? [:]
        let cache = input["cached_tokens_details"] as? [String: Any] ?? [:]
        let out = usage["output_token_details"] as? [String: Any] ?? [:]
        text = count(input, "text_tokens")
        image = count(input, "image_tokens")
        audio = count(input, "audio_tokens")
        let inputCount = count(usage, "input_tokens", fallback: text + image + audio)
        output = count(usage, "output_tokens")
        audioOutput = count(out, "audio_tokens")
        total = count(usage, "total_tokens", fallback: inputCount + output)
        cachedText = count(cache, "text_tokens")
        cachedImage = count(cache, "image_tokens")
        cachedAudio = count(cache, "audio_tokens")
        let cacheCount = count(input, "cached_tokens", fallback: cached)
        if cacheCount > 0 && cached == 0 {
            // A single input modality makes an aggregate cache count unambiguous.
            if text == inputCount { cachedText = cacheCount }
            else if audio == inputCount { cachedAudio = cacheCount }
            else if image == inputCount { cachedImage = cacheCount }
        }
        let outText = count(out, "text_tokens", fallback: output - audioOutput)
        valid = !malformed && usage["output_tokens"] != nil && (usage["input_tokens"] != nil || !input.isEmpty)
            && inputCount == text + audio + image && total == inputCount + output
            && cached == cacheCount && cachedText <= text && cachedImage <= image && cachedAudio <= audio
            && audioOutput <= output && outText + audioOutput == output
    }
}

/// The event payload is temporary. The persistent record contains no IDs, prompts,
/// images, transcripts, audio, keys or user/account identifiers.
enum UsageEvent {
    case models(String?, String?)
    case response(String?, [String: Any]?)
    case transcript([String: Any]?)
    case interrupted
}

/// One instance per socket. Observe before filtering cancelled replies or late transcripts.
struct UsageFeed {
    private var seen: Set<String> = []
    private var pending: Set<String> = []

    mutating func observe(_ message: [String: Any]) -> UsageEvent? {
        let type = message["type"] as? String
        switch type {
        case "session.created", "session.updated":
            guard let session = message["session"] as? [String: Any] else { return nil }
            let audio = session["audio"] as? [String: Any]
            let input = audio?["input"] as? [String: Any]
            let transcription = (input?["transcription"] ?? session["input_audio_transcription"]) as? [String: Any]
            let model = session["model"] as? String
            let transcriber = transcription?["model"] as? String
            return model == nil && transcriber == nil ? nil : .models(model, transcriber)
        case "response.created", "response.done":
            guard let response = message["response"] as? [String: Any] else { return nil }
            let id = response["id"] as? String
            if type == "response.created" {
                if let id { pending.insert("r:" + id) }
                return nil
            }
            if let id { pending.remove("r:" + id) }
            if let key = id ?? message["event_id"] as? String, !seen.insert("r:" + key).inserted { return nil }
            return .response(response["model"] as? String, response["usage"] as? [String: Any])
        case "input_audio_buffer.committed":
            if let id = message["item_id"] as? String { pending.insert("t:" + id) }
            return nil
        case "conversation.item.input_audio_transcription.completed", "conversation.item.input_audio_transcription.failed":
            let item = message["item_id"] as? String
            if let item { pending.remove("t:" + item) }
            let index = message["content_index"] as? Int ?? 0
            if let key = item ?? message["event_id"] as? String, !seen.insert("t:\(key):\(index)").inserted { return nil }
            return .transcript(message["usage"] as? [String: Any])
        default: return nil
        }
    }

    var awaitingUsage: Bool { !pending.isEmpty }
}

@MainActor
final class UsageMeter: ObservableObject {
    private struct Ledger: Codable {
        var trackingSince: Date
        var periodDate: Date
        var session = UsageTotals()
        var today = UsageTotals()
        var month = UsageTotals()
        var requested: String?
        var reported: String?
        var transcriber: String?
    }

    private static let key = "boomerang.localUsage.v1"
    private let defaults: UserDefaults
    private let clock: () -> Date
    @Published private var ledger: Ledger
    var session: UsageTotals { ledger.session }
    var today: UsageTotals { sameDay ? ledger.today : UsageTotals() }
    var month: UsageTotals { sameMonth ? ledger.month : UsageTotals() }
    var reportedModel: String? { ledger.reported }
    var reportedTranscription: String? { ledger.transcriber }
    var requestedModel: String? { ledger.requested }
    var trackingSince: Date { ledger.trackingSince }
    private var sameDay: Bool { Calendar.current.isDate(ledger.periodDate, inSameDayAs: clock()) }
    private var sameMonth: Bool { Calendar.current.isDate(ledger.periodDate, equalTo: clock(), toGranularity: .month) }

    init(defaults: UserDefaults = .standard, clock: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.clock = clock
        ledger = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Ledger.self, from: $0) }
            ?? Ledger(trackingSince: clock(), periodDate: clock())
    }

    func begin(model: String) {
        var next = ledger
        next.requested = model
        next.reported = nil
        next.transcriber = nil
        next.session = UsageTotals()
        save(next)
    }

    func receive(_ event: UsageEvent) {
        var next = ledger
        let entry: UsageTotals
        switch event {
        case .models(let model, let transcriber):
            next.reported = model ?? next.reported
            next.transcriber = transcriber ?? next.transcriber
            save(next)
            return
        case .response(let model, let usage):
            next.reported = model ?? next.reported
            entry = .entry(usage, model: next.reported ?? next.requested ?? LiveClient.model, transcription: false)
        case .transcript(let usage):
            entry = .entry(usage, model: next.transcriber ?? LiveClient.transcriptionModel, transcription: true)
        case .interrupted:
            entry = UsageTotals(incomplete: true)
        }
        if !sameDay { next.today = UsageTotals() }
        if !sameMonth { next.month = UsageTotals() }
        next.periodDate = clock()
        next.today.merge(entry)
        next.month.merge(entry)
        next.session.merge(entry)
        save(next)
    }

    private func save(_ value: Ledger) {
        ledger = value
        if let data = try? JSONEncoder().encode(value) { defaults.set(data, forKey: Self.key) }
    }
}
