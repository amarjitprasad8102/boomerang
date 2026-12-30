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

    private var activeLabel: String? {
        if dictation.isListening { return "Dictating" }
        switch agent.phase {
        case .connecting: return "Connecting"
        case .ready: return agent.isWorking ? "Working" : "Listening"
        case .off, .disconnected, .failed: return nil
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: expand) {
                PointerShape().fill(Brand.gradient)
                    .frame(width: 26, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open Boomerang")
            .accessibilityLabel("Open Boomerang controls")

            if let activeLabel {
                AnimatedWaveform()
                    .frame(width: 34, height: 25)
                Text(activeLabel)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.white.opacity(0.92))
                Spacer(minLength: 4)
                Button(action: stop) {
                    Image(systemName: "stop.fill")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 29, height: 29)
                        .background(Circle().fill(.white.opacity(0.15)))
                }
                .buttonStyle(.plain)
                .help("Stop and return to Boomerang. Escape twice also stops.")
                .accessibilityLabel("Stop and return to Boomerang")
            } else {
                TextField("Ask Boomerang…", text: $text)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .focused($focused)
                    .onSubmit(send)
                    .onAppear {
                        guard autoFocus, !didFocus else { return }
                        didFocus = true
                        focused = true
                    }
                    .accessibilityLabel("Ask Boomerang")

                if trimmed.isEmpty {
                    Button(action: connect) {
                        Image(systemName: "mic.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(Brand.blue))
                    }
                    .buttonStyle(.plain)
                    .help("Start listening")
                    .accessibilityLabel("Start listening")
                } else {
                    Button(action: send) {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(Brand.blue))
                    }
                    .buttonStyle(.plain)
                    .help("Send to Boomerang")
                    .accessibilityLabel("Send to Boomerang")
                }
            }
        }
        .padding(.horizontal, 17)
        .frame(width: 420, height: 58)
        .bubble(cornerRadius: 30)
        .padding(12)
    }

    private func send() {
        guard !trimmed.isEmpty else { return }
        submit(trimmed)
        text = ""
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
