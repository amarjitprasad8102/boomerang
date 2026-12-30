import AppKit

/// A bare Fn tap toggles dictation. Ctrl+Fn starts AI once per press.
struct FunctionKeyState {
    enum Action: Equatable { case dictation, assistant, stop }
    private var fnDown = false
    private var usedAsCombo = false
    private var lastEscape = -Double.infinity
    mutating func flags(fn: Bool, control: Bool, other: Bool) -> Action? {
        if fn && !fnDown { usedAsCombo = false }
        defer { fnDown = fn }
        if fn && control && !other && !usedAsCombo { usedAsCombo = true; return .assistant }
        if fn && other { usedAsCombo = true }
        if !fn && fnDown && !usedAsCombo { return .dictation }
        return nil
    }
    mutating func usedWithKey() { if fnDown { usedAsCombo = true } }
    mutating func escape(at now: Double, repeated: Bool) -> Action? {
        guard !repeated else { return nil }
        if now - lastEscape <= 1 { lastEscape = -.infinity; return .stop }
        lastEscape = now; return nil
    }
}

@MainActor
final class FunctionShortcuts {
    var onAction: ((FunctionKeyState.Action) -> Void)?
    private var state = FunctionKeyState()
    private var global: Any?
    private var local: Any?
    init() { install() }
    func install() {
        if let global { NSEvent.removeMonitor(global) }
        if let local { NSEvent.removeMonitor(local) }
        let mask: NSEvent.EventTypeMask = [.flagsChanged, .keyDown]
        global = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
        }
        local = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) }
            return event
        }
    }
    private func handle(_ event:NSEvent) {
        guard event.cgEvent?.getIntegerValueField(.eventSourceUserData) != Computer.eventTag else { return }
        var action: FunctionKeyState.Action?
        if event.type == .flagsChanged {
            let flags = event.modifierFlags
            action = state.flags(fn:flags.contains(.function),control:flags.contains(.control),other:!flags.intersection([.command,.option,.shift]).isEmpty)
        } else if event.keyCode == 53 {
            action = state.escape(at:event.timestamp,repeated:event.isARepeat)
        } else { state.usedWithKey() }
        if let action { onAction?(action) }
    }
}
