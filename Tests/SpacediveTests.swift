import AppKit
import Testing
@testable import Boomerang

@Suite struct KeysTests {
    @Test func parsesCombos() throws {
        #expect(try Keys.parse("cmd+shift+t") == .init(modifiers: ["cmd", "shift"], key: "t"))
        #expect(try Keys.parse("Enter") == .init(key: "enter"))
        #expect(try Keys.parse("Page Down") == .init(key: "pagedown"))
        #expect(try Keys.parse("cmd++") == .init(modifiers: ["cmd", "shift"], key: "="))
        #expect(try Keys.parse("cmd+plus") == .init(modifiers: ["cmd", "shift"], key: "="))
        #expect(try Keys.parse("shift") == .init(modifiers: ["shift"]))
        #expect(throws: ActionError.self) { try Keys.parse("hyper+q") }
        #expect(throws: ActionError.self) { try Keys.parse("a+b") }
        #expect(throws: ActionError.self) { try Keys.parse("") }
    }
}

@Suite struct KeyNameTests {
    /// Or "key_up command" would leave a key held that "key_down cmd" pressed.
    @Test func everyKeyHasOneName() throws {
        for (one, other) in [("command", "cmd"), ("control+c", "ctrl+c"), ("alt+tab", "option+tab"), ("return", "enter"), ("delete", "backspace"),
                             ("esc", "escape"), ("space bar", "space"), ("arrow_up", "up"), ("cmd+minus", "cmd+-")] {
            #expect(try Keys.parse(one) == Keys.parse(other), "\(one)")
        }
        #expect(Set(Keys.codes.values).count == Keys.codes.count)
        #expect(Keys.stroke(for: " ")?.code == 49)
    }
}

/// Without these flags macOS ignores Ctrl+arrow and F11, and there is no way out of a full screen app.
@Suite struct SystemShortcutTests {
    @Test func arrowsAndFunctionKeysCarryWhatAKeyboardSends() {
        for key in ["left", "right", "up", "down"] {
            #expect(Keys.hardwareFlags(for: Keys.codes[key]!) == [.maskSecondaryFn, .maskNumericPad], "\(key)")
        }
        for key in (1...12).map({ "f\($0)" }) + ["home", "end", "pageup", "pagedown", "forwarddelete"] {
            #expect(Keys.hardwareFlags(for: Keys.codes[key]!) == .maskSecondaryFn, "\(key)")
        }
        for key in ["a", " ", "enter", "backspace", "escape", "tab", "1"] {
            #expect(Keys.hardwareFlags(for: Keys.codes[key]!).isEmpty, "\(key)")
        }
    }
}

@Suite struct TakeoverTests {
    private func moves(x: Double, y: Double, _ now: Double, _ mouse: inout Takeover) -> Bool { mouse.moved(x: x, y: y, at: now) }

    @Test func reachingForTheMouseCountsAndANudgeDoesNot() {
        var nudge = Takeover()
        nudge.taskStarted(at: 10)
        #expect(moves(x: 6, y: 3, 11, &nudge) == false)
        #expect(moves(x: 6, y: 3, 11.05, &nudge) == false)
        // Jitter back and forth never adds up.
        for i in 0..<500 { #expect(moves(x: i % 2 == 0 ? 3 : -3, y: 0, 12 + Double(i) * 0.01, &nudge) == false) }

        var reach = Takeover()
        reach.taskStarted(at: 10)
        let took = (0..<10).map { reach.moved(x: 10, y: 0, at: 11 + Double($0) * 0.02) }
        #expect(took == [false, false, false, true, true, true, true, true, true, true])
    }

    @Test func movingWhileAskingIsNotTakingOver() {
        var mouse = Takeover()
        _ = mouse.moved(x: 30, y: 0, at: 9.9)
        mouse.taskStarted(at: 10)
        for i in 0..<45 { #expect(moves(x: 10, y: 0, 10 + Double(i) * 0.02, &mouse) == false) }
        // Still going a second later: they mean it.
        let took = (0..<10).map { mouse.moved(x: 10, y: 0, at: 11.01 + Double($0) * 0.02) }
        #expect(took.contains(true))
    }

    @Test func explainingLeavesTheMouseToTheUser() {
        func possible(hands: Bool = true, working: Bool = false, talking: Bool = false) -> Bool {
            Takeover.isPossible(usedHands: hands, isWorking: working, isTalking: talking)
        }
        #expect(possible(working: true))
        #expect(possible()) // thinking about the next step
        #expect(possible(working: true, talking: true))
        #expect(!possible(talking: true)) // the spoken answer at the end
        #expect(!possible(hands: false, working: true)) // "where is the export button?"
    }
}

@Suite struct HaltTests {
    @Test func aLateTranscriptDoesNotRestartAStoppedTask() {
        var halt = Halt()
        halt.stop(.escape, calls: ["1", "2"], at: 10)
        halt.heardWords(at: 10.8) // the end of the request, transcribed late
        #expect(halt.reason == .escape)
        #expect(halt.reason(for: "3") == .escape)
    }

    @Test func aNewRequestEndsTheStopButNotForTheOldCalls() {
        var halt = Halt()
        halt.stop(.mouse, calls: ["1", "2"], at: 10)
        halt.userIsSpeaking()
        halt.heardWords(at: 11)
        #expect(halt.reason == nil)
        #expect(halt.reason(for: "1") == .mouse)
        #expect(halt.reason(for: "2") == .mouse)
        #expect(halt.reason(for: "3") == nil)
        halt.answered(["1"])
        #expect(halt.reason(for: "1") == nil)

        // Too quiet for the mic's speech detector, but long after the stop.
        halt.stop(.escape, calls: [], at: 20)
        halt.heardWords(at: 24)
        #expect(halt.reason == nil)
    }

    @Test func onlyEscCutsOffTheVoice() {
        #expect(Halt.Reason.escape.silences)
        #expect(!Halt.Reason.mouse.silences)
        #expect(!Halt.Reason.typing.silences)
    }

    @Test func speechBeforeTheStopDoesNotCount() {
        var halt = Halt()
        halt.userIsSpeaking()
        halt.stop(.escape, calls: [], at: 10)
        halt.heardWords(at: 10.5)
        #expect(halt.reason == .escape)
    }
}

@Suite struct SettlingTests {
    private func picture(_ shade: UInt8) -> [UInt8] { Array(repeating: shade, count: 48 * 30) }

    /// When waiting ends, for what a glimpse every 50 ms would show.
    private func end(quiet: Double = 0.25, limit: Double = 0.7, _ screen: (Double) -> UInt8) -> Double {
        var settling = Settling(quiet: quiet, limit: limit, before: picture(0))
        for step in 1...100 {
            let time = Double(step) * 0.05
            if settling.isDone(picture(screen(time)), at: time) { return time }
        }
        return .infinity
    }

    @Test func waitsOnlyAsLongAsTheScreenNeeds() {
        #expect(abs(end { $0 < 0.1 ? 0 : 100 } - 0.35) < 0.06) // reacts at once
        #expect(abs(end { _ in 0 } - 0.7) < 0.01)                // nothing happens: the old fixed wait
        #expect(abs(end { UInt8($0 * 1000 / 5) } - 0.7) < 0.01)  // never stops moving
        #expect(abs(end { $0 < 0.1 ? 0 : $0 < 0.3 ? 100 : 200 } - 0.55) < 0.06) // a second change starts over
    }

    @MainActor @Test func returnGetsTimeToLoadAPage() {
        func wait(_ name: String, _ args: [String: Any] = [:]) -> (quiet: Double, limit: Double) { Toolbox.settling(after: ToolCall(id: "1", name: name, args: args)) }
        let typed = wait("type", ["text": "lo-fi", "press_enter": true])
        #expect(typed == wait("press_key", ["key": "Return"]) && typed == wait("hotkey", ["keys": "cmd+enter"]))
        #expect(wait("type", ["text": "lo-fi"]) == (0.2, 0.7))
        #expect(wait("press_key", ["key": "tab"]) == (0.2, 0.7))
        // The suggestions close at once and the page follows half a second later.
        #expect(end(quiet: typed.quiet, limit: typed.limit) { $0 < 0.1 ? 0 : $0 < 0.45 ? 100 : 200 } > 0.8)
    }
}

@Suite struct TypingTests {
    @Test func findsTheRealKeyBehindACharacter() throws {
        let star = try #require(Keys.stroke(for: "*")), capital = try #require(Keys.stroke(for: "Q")), four = try #require(Keys.stroke(for: "4"))
        #expect(star.code == 28 && star.shift)
        #expect(capital.code == 12 && capital.shift)
        #expect(four.code == 21 && !four.shift)
        #expect(Keys.stroke(for: "न") == nil)
        #expect(Keys.stroke(for: "👋") == nil)
    }
}

@Suite struct ScreenTests {
    /// The fallback for apps without accessible controls has to place text correctly.
    @Test func readsTextWithItsPosition() throws {
        let image = NSImage(size: NSSize(width: 1000, height: 600), flipped: true) { rect in
            NSColor.white.setFill(); rect.fill()
            ("Submit order" as NSString).draw(at: NSPoint(x: 700, y: 480), withAttributes: [.font: NSFont.systemFont(ofSize: 30), .foregroundColor: NSColor.black])
            return true
        }
        let cgImage = try #require(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let found = Frame(bounds: .zero, image: cgImage).readText()
        let button = try #require(found.first { $0.label.contains("Submit") })
        #expect((750...850).contains(button.x) && (800...870).contains(button.y))
    }

    /// Corners are where rounding and clamping go wrong.
    @Test func reachesEveryCornerAndEdge() {
        for bounds in [CGRect(x: 0, y: 0, width: 1440, height: 900), CGRect(x: -1920, y: 200, width: 1920, height: 1080), CGRect(x: 1440, y: -300, width: 2560, height: 1440)] {
            for dx in [0, 1, 12, bounds.width / 2, bounds.width - 12, bounds.width - 1] {
                for dy in [0, 1, 12, bounds.height / 2, bounds.height - 12, bounds.height - 1] {
                    let real = CGPoint(x: bounds.minX + dx, y: bounds.minY + dy)
                    let seen = Screen.toNormalized(real, in: bounds)
                    let back = Screen.toScreen(x: Double(seen.x), y: Double(seen.y), in: bounds)
                    #expect(abs(back.x - real.x) <= 2 && abs(back.y - real.y) <= 2, "\(real) came back as \(back)")
                    #expect(bounds.contains(back))
                }
            }
            // The model sometimes counts to 1000.
            #expect(Screen.toScreen(x: 1000, y: 1000, in: bounds) == CGPoint(x: bounds.maxX - 1, y: bounds.maxY - 1))
        }
    }

    @Test func staysOutOfHotCornersOnly() {
        let bounds = CGRect(x: 0, y: 0, width: 1440, height: 900)
        func moved(_ x: CGFloat, _ y: CGFloat) -> CGPoint { Screen.avoidingHotCorner(CGPoint(x: x, y: y), in: bounds) }
        #expect(moved(0, 0) == CGPoint(x: 5, y: 5) && moved(1439, 899) == CGPoint(x: 1434, y: 894))
        #expect(moved(1439, 0) == CGPoint(x: 1434, y: 5) && moved(2, 899) == CGPoint(x: 5, y: 894))
        // Edges, where a hidden Dock or menu bar waits, and anything else stay as they are.
        for (x, y) in [(720, 0), (720, 899), (0, 450), (1439, 450), (14, 14), (1426, 886), (700, 300)] as [(CGFloat, CGFloat)] { #expect(moved(x, y) == CGPoint(x: x, y: y)) }
    }

    @Test func mapsCoordinatesOnASecondDisplay() {
        let bounds = CGRect(x: -1920, y: 100, width: 1920, height: 1080)
        #expect(Screen.toScreen(x: 0, y: 0, in: bounds) == CGPoint(x: -1920, y: 100))
        #expect(Screen.toScreen(x: 999, y: 5000, in: bounds) == CGPoint(x: -1, y: 1179))
        let n = Screen.toNormalized(Screen.toScreen(x: 412, y: 733, in: bounds), in: bounds)
        #expect(n == (412, 733))
    }
}

@Suite struct LiveTests {
    @MainActor @Test func sendsOpenAISessionAndTools() throws {
        let json = LiveClient.setupMessage(output: .audio, voice: .charon, tools: Toolbox.declarations, resumeHandle:nil)
        #expect(JSONSerialization.isValidJSONObject(json))
        #expect(json["type"] as? String == "session.update")
        let session = try #require(json["session"] as? [String:Any])
        #expect(session["output_modalities"] as? [String] == ["audio"])
        let tools = try #require(session["tools"] as? [[String:Any]])
        #expect(tools.allSatisfy { $0["type"] as? String == "function" })
        #expect(tools.contains { $0["name"] as? String == "browser_read" })
        let text = LiveClient.setupMessage(output:.text,voice:.charon,tools:[],resumeHandle:nil)["session"] as? [String:Any]
        #expect(text?["output_modalities"] as? [String] == ["text"])
    }
    @Test func parsesCompletedToolCallsBeforeEndingTurn() throws {
        let events = LiveClient.parse(["type":"response.done","response":["status":"completed","output":[["type":"function_call","call_id":"call1","name":"click","arguments":"{\"x\":50,\"y\":60}"]]]])
        #expect(events.count == 1)
        guard case .toolCalls(let calls) = events[0] else { Issue.record("Expected tool calls"); return }
        #expect(calls[0].id == "call1")
        #expect(calls[0].args["x"] as? Int == 50)
    }
    @Test func audioIsResampledTo24k() {
        let samples: [Int16] = [0,3000,6000,9000]
        let input = samples.withUnsafeBytes { Data($0) }
        let output = LiveClient.resample(input)
        #expect(output.count == 12)
        let result = output.withUnsafeBytes { Array($0.bindMemory(to:Int16.self)) }
        #expect(result == [0,2000,4000,6000,8000,9000])
    }
    @Test func handlesSpeechAndTranscript() {
        guard case .interrupted = LiveClient.parse(["type":"input_audio_buffer.speech_started"])[0] else { Issue.record("Expected interrupt"); return }
        guard case .inputText(let text) = LiveClient.parse(["type":"conversation.item.input_audio_transcription.completed","transcript":"hello"])[0] else { Issue.record("Expected transcript"); return }
        #expect(text == "hello")
    }
    @Test func cancelledResponsesNeverRunTools() {
        let events = LiveClient.parse(["type":"response.done","response":["status":"cancelled","output":[["type":"function_call","call_id":"old","name":"click","arguments":"{}"]]]])
        #expect(events.count == 1)
        guard case .turnComplete = events[0] else { Issue.record("Cancelled response must not execute tools"); return }
    }
}

@MainActor @Suite struct ToolboxTests {
    /// Every declared tool must have code behind it. Empty arguments make the ones
    /// that act fail before touching the mouse or keyboard.
    @Test func everyToolNeedingArgumentsIsHandled() async {
        let toolbox = Toolbox(overlay: Overlay())
        for function in Toolbox.functions {
            let name = function["name"] as! String
            guard let parameters = function["parameters"] as? [String: Any], parameters["required"] != nil, name != "wait" else { continue }
            do {
                _ = try await toolbox.run(ToolCall(id: "1", name: name, args: [:]))
                Issue.record("\(name) ran without its required arguments")
            } catch {
                #expect(!error.localizedDescription.contains("no tool called"), "\(name) is not handled")
            }
        }
    }

    @Test func opensOnlyWebLinks() {
        for bad in ["file:///etc/passwd", "javascript:alert(1)", "ssh://host", "https://"] {
            #expect(throws: ActionError.self) { try Computer().openURL(bad) }
        }
    }

    @Test func findsApps() {
        #expect(Computer.findApp("Notes")?.lastPathComponent == "Notes.app")
        #expect(Computer.findApp("finder")?.lastPathComponent == "Finder.app")
        #expect(Computer.findApp("safari") != nil)
        #expect(Computer.findApp("no such app at all") == nil)
    }

    @Test func thePointerKeepsUpWhenFramesAreDropped() {
        /// What is left of the distance after a tenth of a second, at a given frame rate.
        func left(fps: Double) -> Double { (0..<Int(fps / 10)).reduce(1.0) { rest, _ in rest * (1 - Overlay.catchUp(after: 1 / fps)) } }
        #expect(left(fps: 60) < 0.03)
        #expect(abs(left(fps: 60) - left(fps: 20)) < 0.01)
    }

    @Test func captionKeepsTheLatestWords() {
        let text = (0..<200).map { "word\($0)" }.joined(separator: " ")
        let tail = Overlay.tail(text)
        #expect(tail.hasPrefix("…word") && tail.hasSuffix("word199") && tail.count <= 281)
    }
}

@Suite struct SpeechTests {
    private func tone(_ amplitude: Double) -> Data {
        var data = Data()
        for i in 0..<1600 { withUnsafeBytes(of: Int16(sin(Double(i) * 0.2) * amplitude * 32767).littleEndian) { data.append(contentsOf: $0) } }
        return data
    }

    @Test func noticesSpeechOverSilence() {
        var detector = SpeechDetector()
        func hears(_ amplitude: Double) -> Bool { detector.hear(tone(amplitude)); return detector.isSpeech }
        for _ in 0..<20 { #expect(hears(0.001) == false) }
        _ = hears(0.2)
        #expect(hears(0.2))
        #expect(hears(0.001) == false)
    }
}

@Suite struct WakeWordTests {
    @Test func wakesOnlyWhenCalled() {
        for call in ["Hey Boomerang", "hey juno YouTube kholo", "Boomerang open Safari", "so anyway hey Boomerang what is this", "Arre Boomerang suno", "Hey Juneau"] {
            #expect(WakeListener.wordsAfterCall(in: call) != nil, "\(call)")
        }
        for other in ["Hey you know what let us order food", "Are June mein chalte hain", "I read about Boomerang", "play some music", "hey", "", "Juneau is in Alaska", "Hi John", "Do you know", "Hey Juna", "Hey Junaid kal milte hain"] {
            #expect(WakeListener.wordsAfterCall(in: other) == nil, "\(other)")
        }
    }

    /// The name alone gets a plain "Yes?", a request goes to OpenAI as it was spoken.
    @Test func tellsACallFromARequest() {
        for only in ["Hey Boomerang", "hey juno hey juno", "Boomerang"] { #expect(WakeListener.wordsAfterCall(in: only) == [], "\(only)") }
        #expect(WakeListener.wordsAfterCall(in: "Hey Boomerang YouTube kholo") == ["youtube", "kholo"])
    }
}

@Suite struct MicGateTests {
    private let chunk = Data(count: 3200) // 100 ms

    @Test func sendsSoundWithItsLeadInAndStopsAfterSilence() {
        var gate = MicGate()
        for _ in 0..<50 { #expect(isNothing(&gate, sound: false)) }
        guard case .send(let first) = gate.pass(chunk, isSound: true) else { Issue.record("sound was dropped"); return }
        #expect(first.count == 5)
        // A pause inside a sentence stays open.
        for _ in 0..<15 { #expect(sends(&gate, sound: false)) }
        #expect(sends(&gate, sound: true))
        for _ in 0..<19 { #expect(sends(&gate, sound: false)) }
        let end = gate.pass(chunk, isSound: false)
        #expect(end == .endStream)
        #expect(isNothing(&gate, sound: false))
    }

    @Test func keepsAnIdleSessionAlive() {
        var gate = MicGate()
        let actions = (0..<1500).map { _ in gate.pass(chunk, isSound: false) }
        #expect(actions.filter { $0 == .keepAlive }.count == 2)
        #expect(actions.filter { $0 != .keepAlive && $0 != .nothing }.isEmpty)
    }

    private func sends(_ gate: inout MicGate, sound: Bool) -> Bool { if case .send = gate.pass(chunk, isSound: sound) { return true } else { return false } }
    private func isNothing(_ gate: inout MicGate, sound: Bool) -> Bool { gate.pass(chunk, isSound: sound) == .nothing }
}

@Suite struct LiveMachineTests {
    /// Needs Screen Recording for the app running the tests.
    @Test(.enabled(if: CGPreflightScreenCaptureAccess())) func capturesTheScreen() async throws {
        let frame = try await Screen.capture()
        let image = try #require(NSBitmapImageRep(data: frame.jpeg()))
        #expect(max(image.pixelsWide, image.pixelsHigh) <= 1536)
        #expect(abs(Double(image.pixelsWide) / Double(image.pixelsHigh) - frame.bounds.width / frame.bounds.height) < 0.01)
    }

    /// One comes before every action, so it has to be quick.
    @Test(.enabled(if: CGPreflightScreenCaptureAccess())) func glimpsesAreCheap() async throws {
        let first = try #require(await Screen.glimpse())
        #expect(first.count == 48 * 30)
        let start = Date()
        _ = await Screen.glimpse()
        #expect(Date().timeIntervalSince(start) < 0.5)
    }

    @Test(.enabled(if: AXIsProcessTrusted())) func readsElementsOfTheFrontApp() throws {
        let app = try #require(NSWorkspace.shared.frontmostApplication)
        let start = Date()
        let found = UIElements.read(pid: app.processIdentifier, in: CGDisplayBounds(CGMainDisplayID()))
        #expect(Date().timeIntervalSince(start) < 4)
        print("elements found:", found.count)
        #expect(found.allSatisfy { (0...999).contains($0.x) && (0...999).contains($0.y) })
    }
}
