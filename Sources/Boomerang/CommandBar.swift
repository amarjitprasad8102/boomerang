import AppKit
import Carbon.HIToolbox
import SwiftUI

/// One system-wide shortcut. Carbon, because it is the only way that also keeps the keys from
/// reaching the front app, and it needs no permission.
final class HotKey {
    /// In words, because not everyone reads ⌥⇧.
    static let label = "option shift space"

    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private let action: () -> Void

    /// Option+Shift+Space. Nil when another app has it.
    init?(_ action: @escaping () -> Void) {
        self.action = action
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return noErr }
            Unmanaged<HotKey>.fromOpaque(context).takeUnretainedValue().action()
            return noErr
        }, 1, &pressed, Unmanaged.passUnretained(self).toOpaque(), &handler)
        let id = EventHotKeyID(signature: 0x5350_4456, id: 1) // "SPDV"
        guard RegisterEventHotKey(UInt32(kVK_Space), UInt32(optionKey | shiftKey), id, GetApplicationEventTarget(), 0, &hotKey) == noErr else {
            return nil
        }
    }

    deinit {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let handler { RemoveEventHandler(handler) }
    }
}

/// Compact command surface below the menu bar and camera notch on the main display.
@MainActor
final class CommandBar {
    private final class Window: NSPanel {
        override var canBecomeKey: Bool { true }
        // Escape is handled by FunctionShortcuts so the documented two-press stop works.
        override func cancelOperation(_ sender: Any?) {}
    }

    private var window: Window?
    var isOpen: Bool { window != nil }

    func open<V: View>(_ view: V, focusSearch: Bool) {
        close()
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        host.sizingOptions = []
        let screen = NSScreen.main ?? NSScreen.screens.first
        let area = screen?.visibleFrame ?? .zero
        let window = Window(contentRect: CGRect(x: area.midX - size.width / 2, y: area.maxY - size.height - 5, width: size.width, height: size.height),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.contentView = host
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.level = .popUpMenu
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.hidesOnDeactivate = false
        if focusSearch { window.makeKeyAndOrderFront(nil) }
        else { window.orderFrontRegardless() }
        self.window = window
    }

    func close() {
        window?.orderOut(nil)
        window = nil
    }
}

struct CommandBarView: View {
    @ObservedObject var agent: Agent
    @ObservedObject var dictation: Dictation
    let autoFocus: Bool
    let connect: () -> Void
    let submit: (String) -> Void
    let expand: () -> Void
    let stop: () -> Void

    @State private var text = ""
    @FocusState private var focused: Bool
    @State private var didFocus = false

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var activeLabel: String {
        if dictation.isListening { return "Dictating" }
        switch agent.phase {
        case .connecting: return "Connecting to OpenAI"
        case .ready: return agent.activityText
        case .failed(let message): return message
        case .off, .disconnected: return "Ready when you are"
        }
    }

    private var isActive: Bool { agent.isOnCall || dictation.isListening }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 10) {
                Button(action: expand) {
                    PointerShape().fill(Brand.gradient)
                        .frame(width: 25, height: 19)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open Boomerang")
                .accessibilityLabel("Open Boomerang controls")

                if agent.isOnCall {
                    AnimatedWaveform().frame(width: 27, height: 22)
                } else {
                    Circle().fill(isActive ? Brand.blue : Brand.cyan).frame(width: 8, height: 8)
                }
                Text(activeLabel)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.94))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if agent.isOnCall || dictation.isListening {
                    Button(action: stop) {
                        Image(systemName: "stop.fill")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 27, height: 27)
                            .background(Circle().fill(.white.opacity(0.14)))
                    }
                    .buttonStyle(.plain)
                    .help("Stop and return to Boomerang. Escape twice also stops.")
                    .accessibilityLabel("Stop and return to Boomerang")
                }
            }

            if !agent.userText.isEmpty || !agent.assistantText.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    if !agent.userText.isEmpty {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("YOU").font(.system(size: 9, weight: .bold)).foregroundStyle(Brand.cyan)
                            Text(agent.userText).font(.system(size: 11)).foregroundStyle(.white.opacity(0.64)).lineLimit(1)
                        }
                    }
                    if !agent.assistantText.isEmpty {
                        Text(agent.assistantText)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentTransition(.opacity)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                            .accessibilityLabel("Boomerang reply. \(agent.assistantText)")
                    } else if agent.isOnCall {
                        Text("Waiting for your reply…")
                            .font(.system(size: 11)).foregroundStyle(.white.opacity(0.5))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .animation(.spring(duration: 0.24), value: agent.assistantText)
            } else {
                Text(isActive ? "Speak or type a request. Replies appear here." : "Speak or type to start. Replies stay on screen as text.")
                    .font(.system(size: 11)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
            }

            HStack(spacing: 10) {
                TextField(isActive ? "Reply or give Boomerang another task…" : "Ask Boomerang…", text: $text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .focused($focused)
                    .onSubmit(send)
                    .onAppear {
                        guard autoFocus, !didFocus else { return }
                        didFocus = true
                        focused = true
                    }
                    .accessibilityLabel("Ask Boomerang")

                Button(action: trimmed.isEmpty ? microphoneAction : send) {
                    Image(systemName: trimmed.isEmpty ? (agent.isOnCall && agent.quiet ? "mic.slash.fill" : "mic.fill") : "arrow.up")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(Brand.blue))
                }
                .buttonStyle(.plain)
                .help(trimmed.isEmpty ? (agent.isOnCall ? "Toggle microphone" : "Start listening") : "Send to Boomerang")
                .accessibilityLabel(trimmed.isEmpty ? (agent.isOnCall ? "Toggle microphone" : "Start listening") : "Send to Boomerang")
            }
            .padding(.horizontal, 11)
            .frame(height: 42)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.085)))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .frame(width: 520, height: 148, alignment: .topLeading)
        .bubble(cornerRadius: 23)
        .padding(12)
    }

    private func send() {
        guard !trimmed.isEmpty else { return }
        submit(trimmed)
        text = ""
    }

    private func microphoneAction() {
        if agent.isOnCall { agent.setQuiet(!agent.quiet) }
        else { connect() }
    }
}

private struct AnimatedWaveform: View {
    private let heights: [CGFloat] = [0.35, 0.65, 1, 0.55, 0.8]

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.08)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 3) {
                ForEach(heights.indices, id: \.self) { index in
                    let wave = abs(sin(time * 4.2 + Double(index) * 0.82))
                    Capsule()
                        .fill(LinearGradient(colors: [Brand.cyan, Brand.blue], startPoint: .top, endPoint: .bottom))
                        .frame(width: 3, height: 5 + 17 * wave * heights[index])
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .accessibilityLabel("Boomerang is active")
    }
}
