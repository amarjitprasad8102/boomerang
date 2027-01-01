import AppKit
import Combine

@main
enum Main {
    @MainActor static func main() {
        if CommandLine.arguments.contains("--check-connection") {
            ConnectionCheck.run()
            return
        }
        let delegate = AppDelegate()
        let app = NSApplication.shared
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let agent = Agent()
    private let dictation = Dictation()
    private var functionKeys: FunctionShortcuts?
    private let setup = SetupWindow()
    private let panel = MenuPanel()
    private let bar = CommandBar()
    private var hotKey: HotKey?
    private var statusItem: NSStatusItem?
    private var settingUp = false
    private var phaseWatcher: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Do not keep a billed session running while the computer is asleep or inactive.
        for notification in [NSWorkspace.screensDidSleepNotification, NSWorkspace.willSleepNotification,
                             NSWorkspace.sessionDidResignActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(forName: notification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.dictation.cancel()
                    self?.agent.stop()
                }
            }
        }
        functionKeys = FunctionShortcuts()
        functionKeys?.onAction = { [weak self] action in
            guard let self else { return }
            switch action {
            case .dictation:
                self.agent.stop()
                self.dictation.toggle()
                self.showCompactBar(focusSearch: false)
            case .assistant:
                self.dictation.cancel()
                if !self.agent.isOnCall { self.begin(startAI: true) }
                else { self.agent.setQuiet(false); self.showCompactBar(focusSearch: false) }
            case .stop:
                self.dictation.cancel()
                self.agent.stop()
                self.showMainPanel()
            }
        }
        BrowserBridge.shared.onTask = { [weak self] text in
            guard let self, self.agent.phase == .ready else { return false }
            self.agent.submit(text); return true
        }
        BrowserBridge.shared.onStop = { [weak self] in self?.agent.stopTask() }
        NSApp.mainMenu = Self.editMenu()

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = Self.menuBarIcon()
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        statusItem = item

        // Dimmed while no call is up.
        phaseWatcher = agent.$phase.sink { [weak item] phase in item?.button?.appearsDisabled = phase != .ready }

        hotKey = HotKey { [weak self] in MainActor.assumeIsolated { self?.toggleBar() } }
        agent.onKeyRejected = { [weak self] reason in self?.askForKey(error: reason) }
        Task { [weak self] in
            await Settings.restoreKey(interactive: false)
            guard let self, !self.agent.isOnCall, !self.dictation.isListening else { return }
            self.begin()
        }
    }

    /// The portal opens Boomerang with a one-time account-link code.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            Task { [weak self] in
                do {
                    _ = try await AccountLink.redeem(url)
                    let alert = NSAlert()
                    alert.messageText = "Boomerang account connected"
                    alert.informativeText = "This Mac is now linked to your Boomerang account. Your OpenAI key remains in this Mac’s Keychain."
                    alert.addButton(withTitle: "Done")
                    alert.runModal()
                } catch {
                    let alert = NSAlert()
                    alert.messageText = "Could not connect Boomerang"
                    alert.informativeText = error.localizedDescription
                    alert.addButton(withTitle: "OK")
                    alert.runModal()
                }
                self?.showMainPanel()
            }
        }
    }

    /// Opening the app again while it runs: finish setup, or show the panel.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if agent.phase == .off { begin() } else if !panel.isOpen { togglePanel() }
        return false
    }

    func applicationWillTerminate(_ notification: Notification) { dictation.cancel(); agent.stop(); BrowserBridge.shared.stop() }

    /// Finish setup whenever Boomerang opens. Start a billed AI session only after explicit activation.
    private func begin(startAI: Bool = false, typed: Bool = false) {
        guard Settings.apiKey != nil else { return askForKey() }
        guard Permissions.canControl, (!startAI || typed || Permissions.microphone) else { return askForPermissions() }
        setup.close()
        functionKeys?.install()
        dictation.cancel()
        if startAI { agent.start(announce: settingUp, muted: typed) }
        showCompactBar(focusSearch: false)
        settingUp = false
    }

    private func askForKey(error: String? = nil) {
        settingUp = true
        agent.stop()
        dictation.cancel()
        panel.close()
        bar.close()
        setup.show(APIKeyView(initialError: error) { [weak self] in self?.begin() })
    }

    private func askForPermissions() {
        settingUp = true
        agent.stop()
        dictation.cancel()
        panel.close()
        bar.close()
        setup.show(PermissionsView { [weak self] in self?.begin() })
    }

    static func relaunch() {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, _ in
            DispatchQueue.main.async { NSApp.terminate(nil) }
        }
    }

    // MARK: Text box

    private func toggleBar() {
        guard !bar.isOpen else { return bar.close() }
        guard Settings.apiKey != nil, Permissions.canControl else { return begin() }
        panel.close()
        agent.pauseForTyping()
        showCompactBar(focusSearch: true)
    }

    private func showCompactBar(focusSearch: Bool) {
        panel.close()
        bar.open(CommandBarView(agent: agent, dictation: dictation, autoFocus: focusSearch,
                                connect: { [weak self] in self?.begin(startAI: true) },
                                submit: { [weak self] text in self?.runCommand(text) },
                                expand: { [weak self] in self?.showMainPanel() },
                                showUsage: { [weak self] in self?.showMainPanel(usage: true) },
                                stop: { [weak self] in self?.stopAndReturnToPanel() }),
                focusSearch: focusSearch)
    }

    private func runCommand(_ text: String) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        if !agent.isOnCall { begin(startAI: true, typed: true) }
        guard agent.isOnCall else { return }
        agent.pauseForTyping()
        agent.submit(text)
        showCompactBar(focusSearch: false)
    }

    private func stopAndReturnToPanel() {
        dictation.cancel()
        agent.stop()
        showMainPanel()
    }

    // MARK: Menu bar

    @objc private func togglePanel() {
        if panel.isOpen { panel.close(); return }
        showMainPanel()
    }

    private func showMainPanel(usage: Bool = false) {
        guard !panel.isOpen, let button = statusItem?.button else { return }
        let returnToBar = usage ? bar.hideForUsage() : nil
        if !usage { bar.close() }
        func closing(_ action: @escaping () -> Void) -> () -> Void {
            { [weak self] in self?.panel.close(); action() }
        }
        panel.open(PanelView(agent: agent, dictation: dictation,
                             toggleDictation: closing { [weak self] in
                                 guard let self else { return }
                                 self.agent.stop(); self.dictation.toggle(); self.showCompactBar(focusSearch: false)
                             },
                             changeKey: closing { [weak self] in self?.askForKey() },
                             fixPermissions: closing { [weak self] in self?.askForPermissions() },
                             connect: { [weak self] in
                                 // Setup opens its own window; the panel would sit on top of it.
                                 if Settings.apiKey == nil || !Permissions.allGranted { self?.panel.close() }
                                 self?.begin(startAI: true)
                             },
                             type: { [weak self] in
                                 guard let self else { return }
                                 if usage { self.panel.close(); self.bar.focus() }
                                 else { self.toggleBar() }
                             },
                             showUsage: usage,
                             panelHeight: min(772, max(280, (button.window?.screen?.visibleFrame.height ?? 640) - 54))),
                   below: button, onDismiss: returnToBar)
    }

    /// The pointer with a small wake behind it, as a template so macOS tints it.
    static func menuBarIcon() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.addPath(PointerShape().path(in: CGRect(x: 2, y: 2, width: 11, height: 11)).cgPath)
            context.fillPath()
            context.setLineCap(.round)
            context.setLineWidth(1.5)
            for (from, to) in [(CGPoint(x: 11.2, y: 11.2), CGPoint(x: 15.6, y: 15.6)), (CGPoint(x: 14.2, y: 9.6), CGPoint(x: 16, y: 11.4)), (CGPoint(x: 9.6, y: 14.2), CGPoint(x: 11.4, y: 16))] {
                context.move(to: from)
                context.addLine(to: to)
            }
            context.strokePath()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Boomerang"
        return image
    }

    /// Never visible, but without it Cmd+V does nothing in the key field.
    private static func editMenu() -> NSMenu {
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let main = NSMenu()
        main.addItem(NSMenuItem())
        let holder = NSMenuItem()
        holder.submenu = edit
        main.addItem(holder)
        return main
    }
}
