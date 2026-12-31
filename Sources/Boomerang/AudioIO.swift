import AVFoundation

/// Input only. Mic samples arrive on the main actor as 16 kHz mono PCM16.
@MainActor
final class AudioIO {
    enum Purpose { case call, wakeWord }

    var onChunk: ((Data, SpeechDetector) -> Void)?
    var level: Float { min(1, speech.level * 12) }

    private var speech = SpeechDetector()
    private var generation = 0
    private var capture: Capture?

    /// All microphone users share a serial queue, including dictation and the wake listener.
    /// This keeps engine shutdown ahead of the next launch even when shortcuts are pressed rapidly.
    nonisolated private static let queue = DispatchQueue(label: "com.boomerang.audio", qos: .userInitiated)

    func start(for purpose: Purpose, failed: @escaping @MainActor @Sendable (Error) -> Void) {
        stop()
        let id = generation
        let next = Capture()
        capture = next

        let deliver: @Sendable (Data) -> Void = { [weak self] pcm in
            DispatchQueue.main.async {
                guard let self, self.generation == id else { return }
                self.speech.hear(pcm)
                self.onChunk?(pcm, self.speech)
            }
        }
        let restart: @Sendable () -> Void = { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.generation == id else { return }
                self.start(for: purpose, failed: failed)
            }
        }
        Self.queue.async { [weak self] in
            do {
                try next.start(deliver: deliver, restart: restart)
            } catch {
                DispatchQueue.main.async {
                    guard let self, self.generation == id else { return }
                    self.stop()
                    failed(error)
                }
            }
        }
    }

    func stop() {
        generation += 1
        speech = SpeechDetector()
        if let capture { Self.queue.async { capture.stop() } }
        capture = nil
    }

    deinit {
        if let capture { Self.queue.async { capture.stop() } }
    }

    /// Only accessed on AudioIO.queue. A configuration change can arrive during shutdown.
    private final class Capture: @unchecked Sendable {
        private var engine: AVAudioEngine?
        private var observer: NSObjectProtocol?

        func start(deliver: @escaping @Sendable (Data) -> Void, restart: @escaping @Sendable () -> Void) throws {
            let engine = AVAudioEngine()
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            guard format.sampleRate.isFinite, format.sampleRate > 0, format.channelCount > 0 else {
                throw NSError(domain: "Boomerang", code: 1, userInfo: [NSLocalizedDescriptionKey: "No microphone found"])
            }
            // Let AVAudioEngine choose its native format. Device changes can invalidate a cached format.
            let converter = MicConverter()
            input.installTap(onBus: 0, bufferSize: 4800, format: nil) { buffer, _ in
                if let pcm = converter.convert(buffer) { deliver(pcm) }
            }
            self.engine = engine
            observer = NotificationCenter.default.addObserver(
                forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
            ) { [weak self] _ in
                AudioIO.queue.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                    guard let engine = self?.engine, !engine.isRunning else { return }
                    restart()
                }
            }
            do {
                engine.prepare()
                try engine.start()
            } catch {
                stop()
                throw error
            }
        }

        func stop() {
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
            engine?.inputNode.removeTap(onBus: 0)
            engine?.stop()
            engine = nil
        }
    }
}

/// Turns whatever the mic delivers into 16 kHz PCM16 mono. Used on the tap's thread only.
private final class MicConverter: @unchecked Sendable {
    private static let output = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16000, channels: 1, interleaved: true)!
    private var converter: AVAudioConverter?
    /// The synchronous converter can ask for more input after consuming this buffer.
    private var nextInput: AVAudioPCMBuffer?

    func convert(_ buffer: AVAudioPCMBuffer) -> Data? {
        let rate = buffer.format.sampleRate
        guard rate.isFinite, rate > 0, buffer.format.channelCount > 0 else { return nil }
        if converter?.inputFormat.sampleRate != rate {
            converter = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1)
                .flatMap { AVAudioConverter(from: $0, to: Self.output) }
        }
        guard let converter, let source = buffer.floatChannelData, buffer.frameLength > 0,
              let mono = AVAudioPCMBuffer(pcmFormat: converter.inputFormat, frameCapacity: buffer.frameLength) else { return nil }
        // Select the first input channel on multichannel devices.
        mono.frameLength = buffer.frameLength
        let stride = buffer.stride
        for i in 0..<Int(buffer.frameLength) { mono.floatChannelData![0][i] = source[0][i * stride] }

        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * Self.output.sampleRate / rate) + 32
        guard let result = AVAudioPCMBuffer(pcmFormat: Self.output, frameCapacity: capacity) else { return nil }
        nextInput = mono
        defer { nextInput = nil }
        var error: NSError?
        converter.convert(to: result, error: &error) { [self] _, status in
            guard let input = nextInput else { status.pointee = .noDataNow; return nil }
            nextInput = nil
            status.pointee = .haveData
            return input
        }
        guard error == nil, result.frameLength > 0 else { return nil }
        return Data(bytes: result.int16ChannelData![0], count: Int(result.frameLength) * 2)
    }
}

/// Rough local sound detector, for any chunk length. OpenAI does the real turn detection;
/// this only decides what is worth sending at all.
struct SpeechDetector {
    private(set) var level: Float = 0
    private var floor: Float = 0.005
    private var loudTime: Double = 0

    /// Anything above the room's background, so quiet speech passes too.
    private(set) var isSound = false
    /// Clearly someone talking, for at least a moment.
    private(set) var isSpeech = false

    mutating func hear(_ pcm: Data) {
        let count = pcm.count / 2
        guard count > 0 else { return }
        let sum = pcm.withUnsafeBytes { raw in
            raw.bindMemory(to: Int16.self).reduce(Float(0)) { $0 + (Float($1) / 32768) * (Float($1) / 32768) }
        }
        let duration = Double(count) / 16000
        level = (sum / Float(count)).squareRoot()
        isSound = level > max(0.0025, floor * 2)
        loudTime = level > max(0.008, floor * 3) ? loudTime + duration : 0
        isSpeech = loudTime >= 0.15
        // Follow quiet at once and noise slowly, so steady noise stops counting.
        floor = level < floor ? level : floor + (level - floor) * Float(min(1, duration * 0.1))
    }
}

/// Lets sound through and keeps silence on this Mac. Live audio is billed for as long as it
/// streams, and an empty room is nobody's business.
struct MicGate {
    enum Action: Equatable { case send([Data]), endStream, keepAlive, nothing }

    /// Sent ahead of the first sound, so words don't lose their beginning.
    private static let leadIn = 0.5
    /// Well past the server's own end-of-turn silence, which needs to hear the pause.
    private static let tail = 2.0
    /// The server hangs up after 120 seconds without a message.
    private static let keepAliveEvery = 60.0

    private var waiting: [Data] = []
    private var waitingTime = 0.0
    private var quietTime = 0.0
    private(set) var isOpen = false

    mutating func pass(_ chunk: Data, isSound: Bool) -> Action {
        let duration = Double(chunk.count / 2) / 16000
        quietTime = isSound ? 0 : quietTime + duration
        if isOpen {
            guard quietTime >= Self.tail else { return .send([chunk]) }
            isOpen = false
            quietTime = 0
            return .endStream
        }
        waiting.append(chunk)
        waitingTime += duration
        while waitingTime > Self.leadIn, waiting.count > 1 {
            waitingTime -= Double(waiting.removeFirst().count / 2) / 16000
        }
        if isSound {
            defer { waiting = []; waitingTime = 0 }
            isOpen = true
            return .send(waiting)
        }
        if quietTime >= Self.keepAliveEvery {
            quietTime = 0
            return .keepAlive
        }
        return .nothing
    }
}
