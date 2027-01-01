import AVFoundation
import Speech

/// Tracks one utterance. A timeout from an older hypothesis must never submit
/// the replacement early, and a late final result must never submit it twice.
struct LocalCommandTurn {
    enum Event: Equatable {
        case began
        case partial(String)
        case ended(String?)
    }

    private(set) var revision = 0
    private var text = ""
    private var ended = false

    mutating func receive(_ transcript: String, final: Bool) -> [Event] {
        guard !ended else { return [] }
        let words = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard words.contains(where: { $0.isLetter || $0.isNumber }) else {
            // A retracted hypothesis invalidates its outstanding timeout.
            if !text.isEmpty { revision += 1; text = "" }
            guard final else { return [] }
            ended = true
            return [.ended(nil)]
        }
        var events: [Event] = []
        if words != text {
            if revision == 0 { events.append(.began) }
            revision += 1
            text = words
            events.append(.partial(words))
        }
        if final {
            ended = true
            events.append(.ended(words))
        }
        return events
    }

    mutating func pause(after expected: Int) -> [Event] {
        guard !ended, expected == revision, !text.isEmpty else { return [] }
        ended = true
        return [.ended(text)]
    }

    mutating func cancel() { ended = true; text = "" }
}

/// Voice commands for Economy mode. The agent owns the microphone and provides
/// mono PCM16 chunks. Only the completed text is handed to the task controller.
@MainActor
final class LocalCommands {
    var onStart: (() -> Void)?
    var onPartial: ((String) -> Void)?
    var onCommand: ((String) -> Void)?
    var onError: ((String) -> Void)?

    private static let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000,
                                              channels: 1, interleaved: true)!
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var pause: Task<Void, Never>?
    private var restart: Task<Void, Never>?
    private var turn = LocalCommandTurn()
    private var generation = 0
    private var buffered: [Data] = []

    func start() {
        stop()
        let token = generation
        if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
            SFSpeechRecognizer.requestAuthorization { [weak self] _ in
                DispatchQueue.main.async { self?.authorize(token) }
            }
        } else {
            authorize(token)
        }
    }

    private func authorize(_ token: Int) {
        guard generation == token else { return }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
            fail("Enable Boomerang in Privacy & Security → Speech Recognition, or type a request.")
            return
        }
        guard let local = SFSpeechRecognizer(locale: .current), local.supportsOnDeviceRecognition else {
            fail("On-device speech is unavailable for this language. Enable a supported dictation language or type a request.")
            return
        }
        recognizer = local
        listen()
    }

    static func makeRequest() -> SFSpeechAudioBufferRecognitionRequest {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        return request
    }

    private func listen() {
        guard let recognizer, recognizer.supportsOnDeviceRecognition, recognizer.isAvailable,
              SFSpeechRecognizer.authorizationStatus() == .authorized else {
            fail("On-device speech is unavailable. Try the mic again or type a request.")
            return
        }
        let token = generation
        turn = LocalCommandTurn()
        let request = Self.makeRequest()
        self.request = request
        recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let final = result?.isFinal == true
            let code = (error as NSError?)?.code
            DispatchQueue.main.async {
                guard let self, self.generation == token else { return }
                if let code {
                    // Idle speech requests may end with "no speech detected".
                    if code == 1110 { self.advance(nil) }
                    else { self.fail("Local speech recognition stopped. Try the mic again or type a request.") }
                    return
                }
                if let text {
                    let events = self.turn.receive(text, final: final)
                    self.deliver(events, token: token)
                }
            }
        }
        let waiting = buffered
        buffered.removeAll()
        waiting.forEach(append)
    }

    func append(_ pcm16k: Data) {
        guard recognizer != nil, !pcm16k.isEmpty, pcm16k.count.isMultiple(of: 2),
              let frames = AVAudioFrameCount(exactly: pcm16k.count / 2) else { return }
        guard let request else {
            // Preserve the beginning of an immediate follow-up during a short restart.
            if restart != nil, buffered.count < 4 { buffered.append(pcm16k) }
            return
        }
        guard let buffer = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: frames),
              let channel = buffer.int16ChannelData?[0] else { return }
        buffer.frameLength = frames
        pcm16k.copyBytes(to: UnsafeMutableRawBufferPointer(start: channel, count: pcm16k.count))
        request.append(buffer)
    }

    private func deliver(_ events: [LocalCommandTurn.Event], token: Int) {
        for event in events {
            guard token == generation else { return }
            switch event {
            case .began: onStart?()
            case .partial(let text):
                pause?.cancel()
                let revision = turn.revision
                pause = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(1)) } catch { return }
                    guard let self, self.generation == token else { return }
                    let events = self.turn.pause(after: revision)
                    self.deliver(events, token: token)
                }
                onPartial?(text)
            case .ended(let command): advance(command)
            }
        }
    }

    private func advance(_ command: String?) {
        retire()
        let token = generation
        restart = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
            guard let self, self.generation == token else { return }
            self.restart = nil
            self.listen()
        }
        if let command { onCommand?(command) }
    }

    private func retire() {
        generation += 1
        turn.cancel()
        pause?.cancel()
        pause = nil
        restart?.cancel()
        restart = nil
        request?.endAudio()
        request = nil
        recognition?.cancel()
        recognition = nil
        buffered.removeAll()
    }

    private func fail(_ message: String) {
        stop()
        let token = generation
        // Allow the agent to finish its startup transition before it mutes the mic.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.generation == token else { return }
            self.onError?(message)
        }
    }

    func stop() {
        retire()
        recognizer = nil
    }
}
