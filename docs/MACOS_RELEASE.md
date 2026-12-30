# macOS distribution

Boomerang is a native macOS app intended for direct distribution using Developer ID signing and Apple notarization. Desktop control uses Accessibility and Screen Recording; this project is not currently packaged or represented as a sandboxed Mac App Store submission.

## Permissions

- Microphone: voice instructions and Fn dictation. Requested through macOS authorization.
- Accessibility: keyboard/mouse actions, focused-field insertion and global shortcuts. A user must grant this in System Settings; the app cannot grant itself access.
- Screen Recording: screenshot context, every 10 seconds during connected AI sessions and after actions. Off when disconnected.
- Speech Recognition: optional on-device dictation and wake word. No cloud fallback for dictation; unsupported local languages produce a visible error.
- Desktop folder access: only when the user requests saving a screenshot there.

Fn shortcuts are observed through NSEvent and require Accessibility authorization. In Keyboard settings, set the Globe/Fn key action to Do Nothing to avoid the built-in emoji/dictation shortcut. External keyboards may not expose Fn to macOS; menu controls and Option–Shift–Space remain available. No app can bypass the user's macOS permission decisions.

## Release prerequisites

1. An Apple Developer Program membership and a valid **Developer ID Application** signing certificate in Keychain.
2. A stable unique bundle identifier. This build uses `com.boomerang.app`; select an identifier owned by the publisher before public distribution. Changing it later changes permission and credential identity.
3. A notarytool authentication profile stored in Keychain. Use `xcrun notarytool store-credentials` interactively; never put Apple credentials in the repository.
4. A final live trial on clean macOS accounts with permission denial, later permission grants, shortcut collisions, sleep/wake, dual displays, speech availability, a real OpenAI account, and the double-Escape disconnect.
5. Publisher contact/support details and a public privacy policy covering screen/audio submission to OpenAI.

Run `scripts/release-macos.sh` with `BOOMERANG_SIGNING_IDENTITY` and `BOOMERANG_NOTARY_PROFILE` configured. It builds Apple Silicon + Intel binaries, signs with hardened runtime and secure timestamp, submits to Apple, staples the ticket, validates Gatekeeper, and produces a signed/notarized DMG only after acceptance.

This workflow has not been run against Apple. The development app is locally signed with a self-signed certificate to keep its macOS permission identity stable between builds. It is not signed with Developer ID and is not notarized. Do not advertise Apple notarization or approval before the service accepts the release. Notarization checks the signed software; it does not certify AI task accuracy.

References:
- https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution
- https://developer.apple.com/documentation/security/hardened-runtime
