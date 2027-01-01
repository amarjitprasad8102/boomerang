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

        func place(_ size: CGSize) {
            guard size.width > 0, size.height > 0,
                  let area = (screen ?? NSScreen.main ?? NSScreen.screens.first)?.visibleFrame else { return }
            let frame = CGRect(x: area.midX - size.width / 2, y: area.maxY - size.height - 5,
                               width: size.width, height: size.height).integral
            if self.frame != frame { setFrame(frame, display: true) }
        }
    }

    private var window: Window?
    var isOpen: Bool { window != nil }

    func open<V: View>(_ view: V, focusSearch: Bool) {
        close()
        let window = Window(contentRect: .zero,
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        // Resize the actual panel when a reply arrives or dictation ends. A tall
        // transparent window would otherwise swallow clicks on the app behind it.
        let host = NSHostingView(rootView: view.fixedSize().onGeometryChange(for: CGSize.self) { $0.size } action: { [weak window] size in
            DispatchQueue.main.async { window?.place(size) }
        })
        let size = host.fittingSize
        host.sizingOptions = []
        window.contentView = host
        window.place(size)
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

    func focus() { window?.makeKeyAndOrderFront(nil) }

    /// Keep the original SwiftUI view (including any draft) while inspecting usage.
    func hideForUsage() -> () -> Void {
        window?.orderOut(nil)
        return { [weak window] in window?.orderFrontRegardless() }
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
    let showUsage: () -> Void
    let stop: () -> Void

    @State private var text = ""
    @FocusState private var focused: Bool
    @State private var didFocus = false

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var failure: String? {
        if case .failed(let message) = agent.phase { return message }
        return nil
    }

    private var activeLabel: String {
        switch agent.phase {
        case .connecting: return agent.activityText == "Connecting" ? "Connecting to OpenAI…" : agent.activityText
        case .ready: return agent.activityText
        case .failed: return "Boomerang needs attention"
        case .off, .disconnected: return "Ready"
        }
    }

    var body: some View {
        Group {
            if dictation.isListening {
                HStack(spacing: 10) {
                    AnimatedWaveform().frame(width: 27, height: 22)
                    Text("Dictating").font(.system(size: 13, weight: .semibold))
                    Text("Tap Fn to insert").font(.system(size: 12)).foregroundStyle(.secondary)
                    stopButton
                }
                .padding(.horizontal, 14)
                .frame(height: 48)
                .bubble(cornerRadius: 24)
            } else {
                VStack(alignment: .leading, spacing: 9) {
                    if agent.isOnCall || failure != nil { status }
                    if let failure {
                        readout(failure, isError: true)
                    } else if agent.isOnCall {
                        conversation
                    }
                    HStack(spacing: 10) {
                        if !agent.isOnCall && failure == nil { menuButton }
                        composer
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(width: agent.isOnCall || failure != nil ? 484 : 396)
                .bubble(cornerRadius: 23)
            }
        }
        .foregroundStyle(.white)
        .padding(12)
    }

    private var menuButton: some View {
        Button(action: expand) {
            PointerShape().fill(Brand.gradient)
                .frame(width: 25, height: 19)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open Boomerang")
        .accessibilityLabel("Open Boomerang controls")
    }

    private var stopButton: some View {
        Button(action: stop) {
            Image(systemName: "stop.fill")
                .font(.system(size: 10, weight: .bold))
                .frame(width: 27, height: 27)
                .background(Circle().fill(.white.opacity(0.14)))
        }
        .buttonStyle(.plain)
        .help(dictation.isListening ? "Cancel dictation" : "Stop Boomerang or press Escape twice")
        .accessibilityLabel(dictation.isListening ? "Cancel dictation" : "Stop Boomerang")
    }

    private var status: some View {
        HStack(spacing: 10) {
            menuButton
            if failure != nil {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Brand.cyan)
            } else if agent.quiet {
                Image(systemName: "mic.slash.fill").foregroundStyle(Brand.cyan)
            } else {
                AnimatedWaveform().frame(width: 27, height: 22)
            }
            Text(activeLabel).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            if agent.isOnCall {
                Text(agent.economy ? "Economy" : "Live").font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.7))
            }
            Spacer(minLength: 4)
            if agent.isOnCall {
                SessionCostButton(meter: agent.usage, open: showUsage)
                stopButton
            }
        }
        .frame(minHeight: 27)
    }

    @ViewBuilder private var conversation: some View {
        if let message = agent.voiceNotice {
            Text(message).font(.system(size: 11)).foregroundStyle(Brand.cyan)
                .fixedSize(horizontal: false, vertical: true)
        }
        if !agent.userText.isEmpty {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("YOU").font(.system(size: 10, weight: .bold)).foregroundStyle(Brand.cyan)
                Text(agent.userText).font(.system(size: 12)).foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1).help(agent.userText)
            }
        }
        if !agent.assistantText.isEmpty {
            readout(agent.assistantText, isError: false)
        } else if !agent.userText.isEmpty && (agent.activityText == "Thinking" || agent.phase == .connecting) {
            Text("Waiting for Boomerang…")
                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.7))
        }
    }

    private func readout(_ message: String, isError: Bool) -> some View {
        ScrollView(.vertical) {
            Text(verbatim: message)
                .font(.system(size: 14, weight: .medium))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, 10)
                .accessibilityLabel(isError ? "Error. \(message)" : "Boomerang reply. \(message)")
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: 76)
    }

    private var actionLabel: String {
        if !trimmed.isEmpty { return "Send to Boomerang" }
        if !agent.isOnCall { return "Start listening" }
        return agent.quiet ? "Unmute microphone" : "Mute microphone"
    }

    private var composer: some View {
        HStack(spacing: 10) {
            TextField(agent.isOnCall ? "Reply or give another task…" : "Ask Boomerang…", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .focused($focused)
                .onSubmit(send)
                .onAppear {
                    guard autoFocus, !didFocus else { return }
                    didFocus = true
                    focused = true
                }
                .onChange(of: focused) { _, editing in
                    if editing && agent.isOnCall { agent.pauseForTyping() }
                }
                .accessibilityLabel("Ask Boomerang")
            Button(action: trimmed.isEmpty ? microphoneAction : send) {
                Image(systemName: trimmed.isEmpty ? (agent.isOnCall && agent.quiet ? "mic.slash.fill" : "mic.fill") : "arrow.up")
                    .font(.system(size: 13, weight: .bold))
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Brand.blue))
            }
            .buttonStyle(.plain)
            .help(actionLabel)
            .accessibilityLabel(actionLabel)
        }
        .padding(.horizontal, 9)
        .frame(height: 42)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.085)))
    }

    private func send() {
        guard !dictation.isListening, !trimmed.isEmpty else { return }
        submit(trimmed)
        text = ""
    }

    private func microphoneAction() {
        guard !dictation.isListening else { return }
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
