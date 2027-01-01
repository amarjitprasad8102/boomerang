# Boomerang 0.1.4 validation · build 9

- All 83 Swift tests passed in the full local run, including local screen capture, display sampling and Accessibility. The release check in `bash scripts/test.sh` passed its 62-test subset.
- Offline Responses fixtures covered the endpoint, function declarations, most recent screenshot, tool results, interrupted requests, malformed actions, error handling, diagnostic restrictions and the 12-action pause. Local speech fixtures covered on-device configuration, utterance handling, cancellation and duplicate suppression.
- Usage checks covered separate cache read and write rates, the long-context threshold, an upgrade from a ledger without elapsed time, month rollover, stopping at the configured limit, unpriced responses and duplicate Realtime completions.
- Rendered the setup pages, model picker, session details, partial reports and rate table using local SwiftUI previews and synthetic usage. Checked light and dark appearances.
- Five Chrome tests passed with `npm test`. The portal production build passed with `cd portal && npm test`. Its download matches the archive verified below.
- The installed Apple Silicon app and a clean extraction of the ZIP passed strict signature checks. The contents matched, the app launched, and the development signing identity was unchanged from 0.1.3. No permission reset was performed.
- Live availability, voice accuracy, computer tasks and actual API spend on the new models remain unverified. No billable reply was requested during these checks. The monthly guard uses local estimates and cannot guarantee a billing ceiling. This developer preview is locally signed and has not been notarized.

## Boomerang 0.1.3 validation · build 8

- 61 offline Swift tests passed. The 13 new usage tests cover model IDs, costs by input type, cached tokens, transcription, duplicate reports, incomplete reports, very small amounts, saved totals and calendar boundaries.
- The usage tab and rate table were rendered locally in a SwiftUI test harness with simulated data. The test exercised light and dark appearance, empty and populated totals, long model IDs and partial totals. No paid OpenAI requests were made to test the new meter.
- Five browser tests and the portal production build passed. The signed release in Applications and a clean extraction of the Mac ZIP passed strict verification. Both bundles have the same contents.
- This version estimates costs from OpenAI events. It does not reconcile against an account invoice or backfill past sessions.

## Boomerang 0.1.2 validation · build 7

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
