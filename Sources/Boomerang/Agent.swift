import AppKit
import Combine
import os

/// Routes local speech or live audio and screen context to the selected assistant.
@MainActor
final class Agent: ObservableObject {
    enum Phase: Equatable {
        /// Not set up yet.
        case off
        /// Hung up. The wake word or the Connect button starts the next call.
        case disconnected
        case connecting, ready
        case failed(String)
    }

    @Published private(set) var phase: Phase = .off { didSet { updateMood() } }
    /// True while the assistant is carrying out a computer-use turn.
    @Published private(set) var isWorking = false
    /// Mic off and replies as text, for typing instead of talking.
    @Published private(set) var quiet = false
    /// The latest request and on-screen reply, also shown in the compact conversation bar.
    @Published private(set) var userText = ""
    @Published private(set) var assistantText = ""
    @Published private(set) var activityText = "Ready"
    var isOnCall: Bool { phase == .ready || phase == .connecting }
    /// No call, but set up for one: hung up, or the last one failed.
    private var isWaiting: Bool { if case .failed = phase { return true } else { return phase == .disconnected } }
    /// The latest exchange.
    private var heardText = ""
    private var saidText = ""
    private var saidAt = Date.distantPast
    /// OpenAI refused the key; the argument says why.
    var onKeyRejected: ((String) -> Void)?
    /// Called right before tools run.
    var onTask: (() -> Void)?

    private let log = Logger(subsystem: "com.boomerang.app", category: "agent")
    private let overlay = Overlay()
    private let audio = AudioIO()
    private let wake = WakeListener()
    private lazy var toolbox = Toolbox(overlay: overlay)

    let usage: UsageMeter
    private let localCommands = LocalCommands()
    private var client: (any AssistantClient)?
    private var sessionModel = AssistantModel.economy
    var economy: Bool { sessionModel == AssistantModel.economy }
    private var commandGeneration = 0
    @Published private(set) var voiceNotice: String?
    private var resumeHandle: String?
    /// The last few exchanges, for connections that can't be resumed. Kept in memory only.
    private var history: [Exchange] = []
    private var startedFresh = true
    private var failedAttempts = 0
    private var reconnectTask: Task<Void, Never>?
    private var reconnectWhenIdle = false
    private var activity: NSObjectProtocol?
    private var hangUpAfterReply = false

    private var queue: [[ToolCall]] = []
    private var running: [ToolCall] = []
    private var worker: Task<Void, Never>?
    private var cancelledCalls: Set<String> = []
    /// From the first tool call to the end of the model's turn, thinking in between included.
    private var taskRunning = false
    /// The task has used the mouse or keyboard, not just looked or pointed.
    private var usedHands = false
    private var halt = Halt()
    private var takeover = Takeover()

    private var gate = MicGate()
    /// Mic audio waiting for the connection to come up.
    private var pending: [MicGate.Action] = []
    private var capturing = false
    /// The last picture sent on the video stream of this connection.
    private var sentFingerprint: [UInt8] = []
    private var lastFrameAt = Date.distantPast
    private var lastSpeechAt = Date.distantPast

    private var screenTimer: Timer?
    @Published private(set) var screensSent = 0
    @Published private(set) var lastScreenSent: Date?
    private var mouseMonitor: Any?
    /// Stands in for the mic's clock while it is off.
    private var quietTimer: Timer?
    /// This call was started by saying the name.
    private var wasCalled = false
    /// Typed while the connection wasn't up yet.
    private var typedText: String?

    private var saidIsOld = true
    private var announceReady = false

    init(usage: UsageMeter? = nil) {
        self.usage = usage ?? UsageMeter()
        audio.onChunk = { [weak self] pcm, detector in
            MainActor.assumeIsolated { self?.heard(pcm, detector) }
        }
        localCommands.onStart = { [weak self] in
            guard let self, self.isOnCall, self.economy, !self.quiet else { return }
            self.interruptByUser(.typing)
            self.overlay.hideCaption()
            self.assistantText = ""
            self.activityText = "Listening on Mac"
        }
        localCommands.onPartial = { [weak self] text in
            guard let self, self.isOnCall, self.economy, !self.quiet else { return }
            self.userText = text
        }
        localCommands.onCommand = { [weak self] text in
            guard let self, self.isOnCall, self.economy, !self.quiet, !text.isEmpty else { return }
            self.submit(text)
        }
        localCommands.onError = { [weak self] message in
            guard let self, self.isOnCall, self.economy, !self.quiet else { return }
            self.switchToTyping(message)
        }
        wake.onWake = { [weak self] audio in self?.answer(audio) }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.isWaiting { return self.waitForWakeWord() }
                guard self.phase == .ready || self.phase == .connecting else { return }
                if !self.quiet { self.startMic() }
                self.connect()
            }
        }
    }

    // MARK: Lifecycle

    /// Starts a call. `announce` says so under the cursor once it is up, for the first run.
    func start(announce: Bool = false, muted: Bool = false) {
        guard Settings.apiKey != nil else { return }
        stop()
        guard canStartSession() else { return }
        sessionModel = AssistantModel.selected()
        usage.begin(model: sessionModel)
        screensSent = 0
        lastScreenSent = nil
        announceReady = announce
        watchUser()
        if muted { beQuiet() } else { startMic() }
        stayAwake()
        failedAttempts = 0
        connect()
    }

    private func canStartSession() -> Bool {
        if let message = usage.stopReason {
            fail(message)
            return false
        }
        return true
    }

    private func switchToTyping(_ message: String) {
        guard isOnCall else { return }
        setQuiet(true)
        voiceNotice = message
        overlay.showCaption(message, for: 8)
    }

    private func startMic() {
        voiceNotice = nil
        if economy { localCommands.start() }
        audio.start(for: .call) { [weak self] error in
            self?.switchToTyping("Microphone unavailable. Type a task or retry the mic. \(error.localizedDescription)")
        }
    }

    /// Everything off, the mic included.
    func stop() {
        reconnectTask?.cancel()
        localCommands.stop()
        voiceNotice = nil
        commandGeneration &+= 1
        dropConnection()
        usage.endSession()
        audio.stop()
        endQuiet()
        typedText = nil
        overlay.hide()
        wake.reset()
        gate = MicGate()
        pending = []
        wasCalled = false
        // The next call is a new conversation. What was open or said in this one may no longer hold.
        resumeHandle = nil
        history = []
        (heardText, saidText) = ("", "")
        userText = ""
        assistantText = ""
        activityText = "Ready"
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        phase = .off
    }

    /// Keeps macOS from napping a windowless app while it listens.
    private func stayAwake() {
        guard activity == nil else { return }
        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep, reason: "Listening")
    }

    // MARK: Hanging up and waking

    /// Ends the call but keeps the app around. The mic goes off with it, unless the user
    /// turned on the wake word.
    func hangUp() {
        log.info("hung up")
        stop()
        phase = .disconnected
        waitForWakeWord()
    }

    func wakeWordChanged() {
        if isWaiting {
            waitForWakeWord()
        } else if Settings.wakeWord, !wake.isUsable, !WakeListener.isDenied {
            WakeListener.askPermission {}
        }
    }

    private func waitForWakeWord() {
        wake.reset()
        guard Settings.wakeWord, Permissions.microphone else { return audio.stop() }
        guard wake.isUsable else {
            audio.stop()
            if !WakeListener.isDenied {
                WakeListener.askPermission { [weak self] in
                    guard let self, self.isWaiting, self.wake.isUsable else { return }
                    self.waitForWakeWord()
                }
            }
            return
        }
        stayAwake()
        audio.start(for: .wakeWord) { [weak self] error in
            self?.log.error("wake word mic: \(error.localizedDescription, privacy: .public)")
            // Most likely another app or a device change got in the way.
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) {
                guard let self, self.isWaiting else { return }
                self.waitForWakeWord()
            }
        }
    }

    /// The user said the name. The mic keeps running, and what they said goes out first.
    private func answer(_ spoken: [Data]) {
        guard isWaiting else { return }
        log.info("woken up")
        guard canStartSession() else { return }
        sessionModel = AssistantModel.selected()
        usage.begin(model: sessionModel)
        if economy {
            wake.reset()
            watchUser()
            startMic()
            spoken.forEach { localCommands.append($0) }
            failedAttempts = 0
            connect()
            return
        }
        gate = wake.gate
        pending = [.send(spoken)]
        // Recognized only after the user went quiet, so no pause will follow from the mic.
        // The server needs to hear one, or it waits for the end of the sentence forever.
        if !gate.isOpen { pending += [.send([Data(count: 32000)]), .endStream] }
        wasCalled = true
        watchUser()
        // The one that heard the name listens on until this one is ready.
        startMic()
        failedAttempts = 0
        connect()
    }

    /// Esc or reaching for the mouse stops whatever is running, except when Boomerang did it
    /// itself. Installed on start: a monitor added before Accessibility is granted stays deaf.
    private func watchUser() {
        if mouseMonitor == nil {
            mouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] event in
                guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) != Computer.eventTag else { return }
                MainActor.assumeIsolated { self?.userUsedMouse(event) }
            }
        }
    }

    private func userUsedMouse(_ event: NSEvent) {
        let isMove = event.type == .mouseMoved || event.type == .leftMouseDragged
        let wantsMouse = !isMove || takeover.moved(x: event.deltaX, y: event.deltaY, at: event.timestamp)
        guard wantsMouse, taskRunning, halt.reason == nil,
              Takeover.isPossible(usedHands: usedHands, isWorking: worker != nil || !queue.isEmpty,
                                  isTalking: Date().timeIntervalSince(saidAt) < 1) else { return }
        log.info("user took the mouse")
        interruptByUser(.mouse)
        // Not over a reply that is still being read.
        overlay.showCaption("It’s all yours.", for: 2)
    }

    // MARK: Typing

    /// The text box opened. What it says may change the task, and the keys must not mix.
    func pauseForTyping() {
        if taskRunning { interruptByUser(.typing) }
    }

    /// A typed request. One made while connecting goes out as soon as the call is up.
    func submit(_ text: String) {
        guard isOnCall else { return }
        if taskRunning { interruptByUser(.typing) }
        commandGeneration &+= 1
        client?.cancelResponse()
        saidIsOld = true
        userText = text
        assistantText = ""
        activityText = "Thinking"
        typedText = typedText.map { $0 + "\n" + text } ?? text
        if phase == .ready { sendTyped() }
    }

    private func sendTyped(freshScreen: Bool = false) {
        let client = client
        let generation = commandGeneration
        Task {
            // A task stopped for this still has to report back first.
            await worker?.value
            guard self.client === client, phase == .ready else { return }
            guard generation == commandGeneration else { return }
            // An older command is waiting on the screen. Its completion will
            // pick up the newest input and capture again before sending.
            if economy && capturing { return }
            if !freshScreen { await sendFrame(force: economy) }
            guard generation == commandGeneration else {
                if self.client === client, typedText != nil, phase == .ready, !capturing { sendTyped() }
                return
            }
            guard self.client === client, phase == .ready, let text = typedText else { return }
            typedText = nil
            halt.end()
            heardText = text
            activityText = "Thinking"
            client?.sendText(text)
        }
    }

    func setQuiet(_ on: Bool) {
        guard isOnCall, on != quiet else { return }
        if !on && !Permissions.microphone {
            Permissions.requestMicrophone()
            voiceNotice = "Allow the microphone, then tap the mic again. You can keep typing."
            return
        }
        if on {
            localCommands.stop()
            audio.stop()
            beQuiet()
        } else {
            endQuiet()
            startMic()
        }
        activityText = quiet ? "Mic off" : "Listening"
    }

    private func beQuiet() {
        quiet = true
        guard !economy else { return }
        // Silence keeps the connection alive and lets due reconnects happen, as the mic would.
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.heard(Data(count: 32000), SpeechDetector()) }
        }
        RunLoop.main.add(timer, forMode: .common)
        quietTimer = timer
    }

    private func endQuiet() {
        quietTimer?.invalidate()
        quietTimer = nil
        quiet = false
    }

    private static var now: Double { ProcessInfo.processInfo.systemUptime }

    // MARK: Text conversation

    private func dropConnection() {
        screenTimer?.invalidate()
        screenTimer = nil
        BrowserBridge.shared.cancelPending()
        let old = client
        client = nil
        old?.close()
        capturing = false
        cancelledCalls.removeAll()
        queue = []
        worker?.cancel()
        isWorking = false
        taskRunning = false
        halt = Halt()
        toolbox.computer.releaseAll()
        reconnectWhenIdle = false
        hangUpAfterReply = false
        // Whatever comes next is a new exchange, even if the last one was cut short.
        saidIsOld = true
    }

    private func connect() {
        guard let key = Settings.apiKey else { return }
        reconnectTask?.cancel()
        dropConnection()
        phase = .connecting
        activityText = "Connecting"
        sentFingerprint = []
        startedFresh = resumeHandle == nil
        let client = AssistantModel.makeClient(model: sessionModel)
        self.client = client
        client.onUsage = { [weak self, weak client] event in
            MainActor.assumeIsolated {
                guard let self else { return }
                let stop = self.usage.receive(event)
                guard let client, self.client === client else { return }
                if let reason = stop { self.fail(reason) }
            }
        }
        client.onEvent = { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
        }
        client.connect(apiKey: key, tools: Toolbox.declarations, resumeHandle: resumeHandle)
    }

    private func fail(_ message: String) {
        stop()
        phase = .failed(message)
        activityText = "Needs attention"
        overlay.showCaption(message, for: 10)
    }

    private func connectionClosed(_ failure: LiveFailure) {
        log.error("OpenAI session closed: \(failure.kind.rawValue, privacy: .public) \(failure.code, privacy: .public) \(failure.parameter, privacy: .public)")
        dropConnection()
        resumeHandle = nil
        failedAttempts += 1
        guard !economy, let delay = failure.retryDelay(after: failedAttempts) else {
            fail(failure.message)
            if failure.kind == .invalidKey { onKeyRejected?(failure.message) }
            return
        }
        phase = .connecting
        activityText = "Reconnecting in \(Int(delay))s…"
        overlay.hidePointer()
        overlay.showCaption(activityText, for: delay)
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1e9))
            guard !Task.isCancelled else { return }
            self?.connect()
        }
    }

    private func reconnectIfDue() {
        guard reconnectWhenIdle, phase == .ready, worker == nil, queue.isEmpty,
              Date().timeIntervalSince(lastSpeechAt) > 2 else { return }
        connect()
    }

    // MARK: Events from OpenAI

    private func handle(_ event: LiveEvent) {
        switch event {
        case .ready:
            guard let current = client, phase == .connecting else { return }
            if startedFresh { current.sendHistory(history) }
            // Keep speech and typed input queued until the screen is in the conversation.
            Task { [weak self] in
                guard let self, self.client === current else { return }
                if !self.economy { await self.sendFrame(force: true, initial: true) }
                guard self.client === current, self.phase == .connecting else { return }
                self.phase = .ready
                self.activityText = self.quiet ? "Mic off" : "Listening"
                self.overlay.show()
                if !self.economy { self.startScreenTimer() }
                if self.announceReady {
                    self.announceReady = false
                    self.overlay.showCaption("Ready. Ctrl–Fn starts AI. Esc twice disconnects.", for: 5)
                }
                if self.wasCalled, !self.wake.heardMore, Date().timeIntervalSince(self.lastSpeechAt) > 0.5 {
                    self.pending = []
                    current.sendText("(The user called you by your name and is waiting. Reply with exactly \"Yes?\" and nothing else.)")
                }
                self.wasCalled = false
                self.wake.reset()
                let waiting = self.pending
                self.pending = []
                waiting.forEach(self.transmit)
                if self.typedText != nil { self.sendTyped(freshScreen: !self.economy) }
            }
            Task { [weak self, weak current] in
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                guard let self, let current, self.client === current else { return }
                self.failedAttempts = 0
            }
        case .outputText(let text):
            saidText = saidIsOld ? text : saidText + text
            saidIsOld = false
            assistantText = Overlay.tail(saidText, limit: 1200)
            activityText = "Replying"
            saidAt = Date()
            overlay.showCaption(saidText)
        case .inputText(let text):
            // Transcription is asynchronous and can finish after the answer.
            heardText = text
            userText = text
        case .speechCommitted:
            halt.end()
            heardText = ""
            userText = ""
            assistantText = ""
            activityText = "Thinking"
        case .interrupted:
            stopActions(.escape)
            overlay.hideCaption()
            assistantText = ""
            activityText = quiet ? "Mic off" : "Listening"
            saidIsOld = true
        case .turnComplete:
            if !saidIsOld {
                history = (history + [Exchange(heard: heardText, said: saidText)]).suffix(12)
            }
            saidIsOld = true
            if (worker == nil || economy), queue.isEmpty {
                taskRunning = false
                halt.end()
                // The model can forget a key_up or mouse_up, and Cmd would stay down for the user.
                toolbox.computer.releaseAll()
            }
            activityText = quiet ? "Mic off" : "Listening"
            overlay.hideCaption(after: min(15, 3 + Double(saidText.count) * 0.05))
            if hangUpAfterReply { finishHangUp() }
        case .toolCalls(let calls):
            activityText = "Working"
            saidIsOld = true
            if !taskRunning {
                taskRunning = true
                usedHands = false
                takeover.taskStarted(at: Self.now)
            }
            queue.append(calls)
            runNext()
        case .toolCallsCancelled(let ids):
            cancelledCalls.formUnion(ids)
            worker?.cancel()
            taskRunning = false
            hangUpAfterReply = false
        case .resumeHandle(let handle):
            resumeHandle = handle
        case .goAway:
            reconnectWhenIdle = true
        case .closed(let failure):
            connectionClosed(failure)
        }
    }

    // MARK: Microphone and screen

    private func heard(_ pcm: Data, _ detector: SpeechDetector) {
        if isWaiting { return wake.hear(pcm, isSound: detector.isSound) }
        guard phase == .ready || phase == .connecting else { return }
        if economy {
            if !quiet { localCommands.append(pcm) }
            if detector.isSpeech { lastSpeechAt = Date() }
            updateMood()
            return
        }
        if wasCalled { wake.hear(pcm, isSound: detector.isSound) }
        let action = gate.pass(pcm, isSound: detector.isSound)
        if phase == .ready, pending.isEmpty {
            transmit(action)
        } else if action != .nothing, action != .keepAlive, pending.count < 300 {
            // Still connecting: hold on to what the user is saying.
            pending.append(action)
        }
        if detector.isSpeech {
            lastSpeechAt = Date()
            halt.userIsSpeaking()
            // Also refresh on speech between the ten-second screen updates.
            if worker == nil { sendFrameSoon() }
        }
        updateMood()
        reconnectIfDue()
    }

    private func transmit(_ action: MicGate.Action) {
        switch action {
        case .send(let chunks): chunks.forEach { client?.sendAudio($0) }
        case .endStream: client?.endAudioStream()
        case .keepAlive:
            client?.sendAudio(Data(count: 3200))
            client?.endAudioStream()
        case .nothing: break
        }
    }

    private func sendFrameSoon() {
        guard phase == .ready, !capturing, Date().timeIntervalSince(lastFrameAt) >= 1 else { return }
        Task { await sendFrame() }
    }

    private func startScreenTimer() {
        screenTimer?.invalidate()
        let timer = Timer(timeInterval: 10, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.phase == .ready else { return }
                Task { await self.sendFrame(force: true) }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        screenTimer = timer
    }

    private func sendFrame(force: Bool = false, initial: Bool = false) async {
        guard (phase == .ready || initial), !capturing, let current = client, current.isReady else { return }
        guard Permissions.screen else {
            fail("Screen Recording permission was removed. Enable it in Privacy & Security before reconnecting.")
            return
        }
        capturing = true
        defer { if client === current { capturing = false } }
        let frame: Frame
        do {
            frame = try await Screen.capture()
        } catch {
            guard client === current else { return }
            fail((error as? ActionError)?.errorDescription ?? "Screen capture failed. Check Screen Recording permission, then reopen Boomerang.")
            return
        }
        guard client === current, force || worker == nil else { return }
        guard let jpeg = try? frame.jpeg() else {
            fail("Couldn’t capture the display. Check Screen Recording permission, then quit and reopen Boomerang.")
            return
        }
        toolbox.bounds = frame.bounds
        lastFrameAt = Date()
        let fingerprint = frame.fingerprint
        guard force || Frame.changed(fingerprint, sentFingerprint) else { return }
        sentFingerprint = fingerprint
        current.sendFrame(jpeg)
        screensSent += 1
        lastScreenSent = Date()
    }

    // MARK: Tool calls

    private func runNext() {
        guard worker == nil, !queue.isEmpty, let client else { return }
        let calls = queue.removeFirst()
        running = calls
        worker = Task { [weak self] in
            await self?.run(calls, for: client)
            self?.running = []
            self?.worker = nil
            self?.updateMood()
            self?.runNext()
        }
        updateMood()
    }

    private func run(_ calls: [ToolCall], for client: any AssistantClient) async {
        let ids = calls.map(\.id)
        var isStopped: Bool { ids.contains { halt.reason(for: $0) != nil } }
        if !isStopped {
            onTask?()
            if calls.contains(where: { !Toolbox.handsOff.contains($0.name) }) { usedHands = true }
        }
        let began = Date()
        var responses: [ToolResponse] = []
        var lastTried: ToolCall?
        var hasFailed = false
        for call in calls {
            log.info("tool \(call.name, privacy: .public)")
            if call.name == Toolbox.endCall, !Task.isCancelled, !isStopped {
                hangUpAfterReply = true
                responses.append(ToolResponse(id: call.id, name: call.name, body: ["result": "Hanging up now. If you already said goodbye, say nothing more."]))
                continue
            }
            var body: [String: Any]
            do {
                try Task.checkCancellation()
                if halt.reason(for: call.id) != nil { throw CancellationError() }
                // It would hit whatever is there instead, like typing into the wrong app.
                if hasFailed { throw ActionError("Not done, because the step before it failed.") }
                lastTried = call
                body = try await toolbox.run(call)
            } catch is CancellationError {
                toolbox.computer.releaseAll()
                body = ["error": "Cancelled"]
            } catch {
                body = ["error": error.localizedDescription]
                hasFailed = true
            }
            responses.append(ToolResponse(id: call.id, name: call.name, body: body))
        }

        if !Task.isCancelled, !isStopped, let lastTried, let last = calls.last, !last.name.hasPrefix("browser_"), !Toolbox.changesNothing.contains(last.name) {
            do {
                let (frame, facts) = try await toolbox.observe(after: lastTried)
                lastFrameAt = Date()
                responses[responses.count - 1].screenshot = try frame.jpeg()
                if !facts.isEmpty { responses[responses.count - 1].body["screen"] = facts }
            } catch {
                responses[responses.count - 1].body["screenshot"] = "unavailable: \(error.localizedDescription)"
            }
        }

        defer { halt.answered(ids) }
        guard self.client === client else { return }
        var wanted = responses.filter { !cancelledCalls.contains($0.id) }
        cancelledCalls.subtract(ids)
        guard !wanted.isEmpty else { return }
        for i in wanted.indices {
            if let reason = halt.reason(for: wanted[i].id) { wanted[i].body["error"] = reason.rawValue }
        }
        // Keeps the reply in the user's language, and the request in view when a long task
        // pushes the original out of the compressed context.
        if !heardText.isEmpty { wanted[wanted.count - 1].body["user_said"] = heardText }
        log.info("took \(Date().timeIntervalSince(began), format: .fixed(precision: 2), privacy: .public) s")
        // A local action limit can finish the turn synchronously.
        client.sendToolResponses(wanted, continueTurn: !Task.isCancelled && !isStopped)
        if hangUpAfterReply {
            // In case no goodbye comes.
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                guard let self, self.client === client, self.hangUpAfterReply else { return }
                self.finishHangUp()
            }
        }
    }

    private func finishHangUp() {
        hangUpAfterReply = false
        hangUp()
    }

    /// Chrome Stop must also discard buffered speech and pending server turns.
    func stopTask() {
        if isOnCall { stop() }
    }

    private func stopActions(_ reason: Halt.Reason) {
        halt.stop(reason, calls: (running + queue.joined()).map(\.id), at: Self.now)
        worker?.cancel()
        BrowserBridge.shared.cancelPending()
        taskRunning = false
        hangUpAfterReply = false
        toolbox.computer.releaseAll()
    }

    private func interruptByUser(_ reason: Halt.Reason) {
        commandGeneration &+= 1
        client?.cancelResponse()
        typedText = nil
        stopActions(reason)
        activityText = quiet ? "Mic off" : "Listening"
        guard reason.silences else { return }
        overlay.hideCaption()
        assistantText = ""
        userText = ""
        saidIsOld = true
    }

    private func updateMood() {
        overlay.level = CGFloat(audio.level)
        isWorking = phase == .ready && worker != nil
        if phase != .ready { overlay.mood = .offline }
        else if worker != nil { overlay.mood = .working }
        else if Date().timeIntervalSince(lastSpeechAt) < 0.6 { overlay.mood = .hearing }
        else { overlay.mood = .listening }
    }
}
