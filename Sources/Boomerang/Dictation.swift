import AppKit
import AVFoundation
import Speech
import Combine

/// Local speech recognition. Fn starts; Fn again finishes and inserts at the original caret.
@MainActor
final class Dictation: ObservableObject {
    @Published private(set) var isListening = false
    @Published private(set) var status = "Fn: dictate into the focused field"
    private let audio = AudioIO()
    private let overlay = Overlay()
    private let computer = Computer()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var target: AXUIElement?
    private var transcript = ""
    private var finishing = false
    private var generation = 0
    private var insertion: Task<Void,Never>?
    private static let format = AVAudioFormat(commonFormat:.pcmFormatInt16,sampleRate:16000,channels:1,interleaved:true)!

    func toggle() {
        if isListening { finish(); return }
        if finishing { return }
        guard Permissions.microphone else { Permissions.requestMicrophone(); message("Allow the microphone, then focus a text field and tap Fn."); return }
        guard Permissions.accessibility else { Permissions.requestAccessibility(); message("Allow Accessibility, then focus a text field and tap Fn."); return }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
            if SFSpeechRecognizer.authorizationStatus() == .notDetermined { WakeListener.askPermission {} }
            else { Permissions.openSettings("Privacy_SpeechRecognition") }
            message("Allow Speech Recognition, then tap Fn again."); return
        }
        let recognizer = SFSpeechRecognizer(locale:Locale.current)
        guard let recognizer, recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            message("On-device dictation is unavailable for this Mac’s language. Enable a supported dictation language in Keyboard settings."); return
        }
        guard let focused = Self.focusedElement(), Self.isTextField(focused), !Self.isSecure(focused) else {
            message("Place the caret in a normal text field before tapping Fn."); return
        }
        target = focused; transcript = ""; generation += 1
        let epoch = generation
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        self.request = request
        isListening = true; status = "Dictating locally · tap Fn to insert"
        overlay.mood = .hearing; overlay.show(); overlay.showCaption(status)
        task = recognizer.recognitionTask(with:request) { [weak self] result,error in
            DispatchQueue.main.async {
                guard let self, self.generation == epoch else { return }
                if let result {
                    self.transcript = result.bestTranscription.formattedString
                    self.overlay.showCaption(self.transcript.isEmpty ? self.status : self.transcript)
                    if result.isFinal { self.commit(epoch:epoch); return }
                }
                if let error {
                    if self.finishing && !self.transcript.isEmpty { self.commit(epoch:epoch) }
                    else { self.cancel(); self.message("Dictation stopped: \(error.localizedDescription)") }
                }
            }
        }
        audio.onChunk = { [weak self] data,_ in
            MainActor.assumeIsolated {
                guard let self, self.isListening, let request = self.request else { return }
                let count = AVAudioFrameCount(data.count / 2)
                guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat:Self.format,frameCapacity:count) else { return }
                buffer.frameLength = count
                data.withUnsafeBytes { raw in
                    if let samples = raw.bindMemory(to:Int16.self).baseAddress { buffer.int16ChannelData![0].update(from:samples,count:Int(count)) }
                }
                request.append(buffer)
            }
        }
        audio.start(for:.wakeWord) { [weak self] error in self?.cancel(); self?.message("Microphone: \(error.localizedDescription)") }
    }
    func finish() {
        guard isListening else { return }
        isListening = false; finishing = true; audio.stop(); request?.endAudio()
        let epoch = generation
        Task { try? await Task.sleep(nanoseconds:1_500_000_000); if self.finishing { self.commit(epoch:epoch) } }
    }
    func cancel() {
        insertion?.cancel(); insertion = nil
        generation += 1; isListening = false; finishing = false
        audio.stop(); request?.endAudio(); task?.cancel(); request = nil; task = nil
        target = nil; transcript = ""; overlay.hide(); status = "Fn: dictate into the focused field"
    }
    private func commit(epoch:Int) {
        guard generation == epoch else { return }
        let text = transcript.trimmingCharacters(in:.whitespacesAndNewlines)
        let destination = target
        cancel()
        guard !text.isEmpty else { message("No speech detected."); return }
        guard let destination, let current = Self.focusedElement(), CFEqual(current,destination), !Self.isSecure(current) else {
            NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text,forType:.string)
            message("Focus changed. Your dictation is copied; paste it where you want."); return
        }
        // Accessibility inserts at the selection without touching the clipboard.
        if AXUIElementSetAttributeValue(current,kAXSelectedTextAttribute as CFString,text as CFTypeRef) == .success {
            message("Dictation inserted."); return
        }
        insertion = Task {
            guard let focused = Self.focusedElement(), CFEqual(focused,destination), !Self.isSecure(focused) else { message("Focus changed. Dictation was not inserted."); return }
            do { try await computer.type(text); message("Dictation inserted.") }
            catch { message("Could not insert dictation: \(error.localizedDescription)") }
        }
    }
    private func message(_ value:String) { status = value; overlay.showCaption(value,for:5) }
    private static func focusedElement() -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(AXUIElementCreateSystemWide(),kAXFocusedUIElementAttribute as CFString,&value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }
    private static func isTextField(_ element:AXUIElement) -> Bool {
        var role: CFTypeRef?
        AXUIElementCopyAttributeValue(element,kAXRoleAttribute as CFString,&role)
        return ["AXTextField","AXTextArea","AXComboBox","AXSearchField"].contains(role as? String ?? "")
    }
    private static func isSecure(_ element:AXUIElement) -> Bool {
        var subrole: CFTypeRef?
        AXUIElementCopyAttributeValue(element,kAXSubroleAttribute as CFString,&subrole)
        return subrole as? String == "AXSecureTextField"
    }
}
