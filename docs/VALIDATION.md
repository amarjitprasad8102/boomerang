# Validation record

- Release build succeeded with Apple Swift 6.4.4 and the installed macOS 26.5 SDK on Apple Silicon.
- The packaged macOS application passes `codesign --verify --strict` and includes the Boomerang icon, textured cursor and privacy manifest. The build script provisions a stable, project-local self-signed signing identity because the old Keychain certificate had no private key. The current app uses that identity, so macOS may ask for its privacy permissions again once.
- The app includes a compact, notch-adjacent bar with animated listening and working states, an idle task search field and a microphone button. Clicking the boomerang mark opens full controls. Double Escape stops the session and returns to the full panel.
- 20 Swift tests passed, covering OpenAI Realtime event handling, tool calls, 16-to-24 kHz resampling, keyboard mapping, Fn and Control–Fn shortcuts, double-Escape timing and a local bridge exchange including authorization and stale-action rejection.
- Five browser tests passed in jsdom 31.3.0, covering manifest scope, element reading and filling, sensitive-field refusal, stale element rejection and page-text limits.
- Chrome JavaScript syntax and plist checks passed.

The setup UI includes a draggable Boomerang app card for Screen & System Audio Recording, a copied-path fallback for the system Add picker, and a relaunch action. macOS System Settings may reject drag-and-drop, so the Add picker remains the supported route.

These checks do not verify an authenticated OpenAI voice session or successful actions in real Mac applications. Those require a user-entered OpenAI key and the requested macOS permissions. Chrome still requires an installed Chrome pairing trial. The development signature is self-signed. No Apple Developer ID signing, notarization or Chrome Web Store review has occurred.
