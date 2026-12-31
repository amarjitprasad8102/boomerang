# Boomerang 0.1.2 validation · build 7

- Release build succeeded with Apple Swift 6.4.4 and the installed macOS 26.5 SDK on Apple Silicon.
- The packaged macOS application passes `codesign --verify --strict` and includes the Boomerang icon, textured cursor and privacy manifest. The installed preview and an independently extracted ZIP passed strict signature verification. The signing identity matches 0.1.1.
- The app includes a compact, notch-adjacent bar with animated listening and working states, an idle task search field and a microphone button. Clicking the boomerang mark opens full controls. Double Escape stops the session and returns to the full panel.
- All 51 Swift tests passed on an unlocked Mac with the display awake. They cover serialized Realtime requests, retry limits, canceled replies, delayed speech transcripts, tool events, screen capture, Fn shortcuts, mouse takeover and the local browser bridge.
- OpenAI rejected a previous build’s voice threshold because its JSON had 17 decimal places. The corrected session sends the exact decimal 0.6. The installed diagnostic successfully negotiated a Realtime session, submitted a generated 64 × 64 gray image and received a single text reply of OK. It sent no screen or microphone content and ran no tools.
- The production portal build passed.
- Five browser tests passed in jsdom 31.3.0, covering manifest scope, element reading and filling, sensitive-field refusal, stale element rejection and page-text limits.
- Chrome JavaScript syntax and plist checks passed.

The setup UI includes a draggable Boomerang app card for Screen & System Audio Recording, a copied-path fallback for the system Add picker, and a relaunch action. macOS System Settings may reject drag-and-drop, so the Add picker remains the supported route.

These checks do not verify an authenticated OpenAI voice session or successful actions in real Mac applications. Those require a user-entered OpenAI key and the requested macOS permissions. Chrome still requires an installed Chrome pairing trial. The development signature is self-signed. No Apple Developer ID signing, notarization or Chrome Web Store review has occurred.
