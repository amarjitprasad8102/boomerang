import Foundation

/// A session uses exactly one route. No silent fallback to a different model or
/// to cloud microphone input if speech recognition fails on the Mac.
enum AssistantModel {
    static let economy = "gpt-6-luna"
    static let liveMini = "gpt-realtime-2.1-mini"
    static let original = "gpt-realtime"
    static let choices = [economy, liveMini, original]

    static func selected(in defaults: UserDefaults = .standard) -> String {
        let value = defaults.string(forKey: "openaiModel")?.trimmingCharacters(in: .whitespacesAndNewlines)
        return value.flatMap { $0.isEmpty ? nil : $0 } ?? economy
    }

    @MainActor static func makeClient(model: String) -> any AssistantClient {
        if model == economy { return EconomyClient() }
        return LiveClient(selectedModel: model)
    }
}

@MainActor
protocol AssistantClient: AnyObject {
    var onEvent: ((LiveEvent) -> Void)? { get set }
    var onUsage: ((UsageEvent) -> Void)? { get set }
    var isReady: Bool { get }
    func connect(apiKey: String, tools: [[String: Any]], resumeHandle: String?)
    func sendAudio(_ pcm16k: Data)
    func endAudioStream()
    func sendHistory(_ exchanges: [Exchange])
    func sendText(_ text: String, testOnly: Bool)
    func sendFrame(_ jpeg: Data)
    func sendToolResponses(_ responses: [ToolResponse], continueTurn: Bool)
    func cancelResponse()
    func close()
}

extension AssistantClient {
    func sendText(_ text: String) { sendText(text, testOnly: false) }
}

extension LiveClient: AssistantClient {}
