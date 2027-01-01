# Boomerang

A native macOS computer-use assistant powered by your OpenAI API key. Talk or type, let Boomerang inspect the screen, and steer it as it clicks, types, scrolls and switches apps. The companion Chrome extension adds page text and DOM-based actions for a tab you explicitly enable.

## Start on your Mac

1. Open **Boomerang** in Applications. For a new installation, unzip the [Mac preview](https://boomerang.corevia.in/downloads/Boomerang-Mac.zip) and move **Boomerang.app** to Applications before opening it. Use the same copy each time.
2. If Boomerang offers **Unlock saved key**, click it and approve the macOS Keychain dialog. Only enter your Mac login password in the system dialog. Otherwise, enter your OpenAI API key in the setup window when requested. It is checked against the selected model and saved to **macOS Keychain**, under `com.boomerang.app`. API usage is billed to your OpenAI account.
3. Allow Screen Recording and Accessibility. Enable Microphone for voice commands or select **Continue with typing**. If Boomerang is missing from Screen & System Audio Recording, the setup window offers a draggable app card. The supported fallback is **+**, choose Boomerang, and turn on its switch. You can copy the app location from the card and use **Command–Shift–G** in the picker.
4. After setup, a compact Boomerang bar sits just below the menu bar near the notch. Press **Control–Fn** to start an AI session or **Fn** to dictate into the focused text field. The bar shows animated waves while listening or working. Click its boomerang mark, or the menu bar icon, to open the full controls. Press **Esc twice within one second** to stop and return to the full Boomerang panel.
5. Start with a harmless task, such as “Open Calculator and calculate 12 times 8.” Watch the result before trying consequential work.

The current development build is signed with a local self-signed certificate, not an Apple Developer ID certificate. It is built for this Mac's architecture and is not notarized for public distribution.

## Keyboard controls

| Shortcut | Behavior |
| --- | --- |
| Fn / Globe tap | Start local dictation in the compact bar. Tap again to insert the finished transcript at the caret. The bar then returns to its search-and-mic state. |
| Control–Fn | Start the OpenAI computer-use session. |
| Esc twice within one second | Stop dictation/actions, close OpenAI, cancel screen uploads and open the full Boomerang panel. |
| Option–Shift–Space | Focus the compact search bar. |

The idle compact bar accepts typed tasks. Press Return or its send button to connect with the microphone muted and submit the request. Click the mic button or press Control–Fn for voice input. Replies appear as text. Clicking the boomerang mark expands the full settings panel. The floating bar stays visible while Boomerang runs and does not start an AI session on its own.

In **System Settings → Keyboard**, set **Press Fn / Globe key to → Do Nothing** to avoid Apple's built-in Fn shortcut. If your keyboard does not expose its Fn key, use the menu controls.

## Choosing a model

Open the Boomerang menu bar icon and select **Model & Usage**, or click the dollar amount in the active conversation bar. Disconnect before changing the model. The same OpenAI key, Mac controls and paired Chrome tools work across modes, subject to your project's model access.

| Mode | How it handles your task | What reaches OpenAI |
| --- | --- | --- |
| **Economy** (default) | GPT-6 Luna (`gpt-6-luna`) uses the Responses API. macOS recognizes spoken commands on device. | Typed commands or transcripts, the latest screenshot when a task needs it and tool results. No microphone audio or periodic screen uploads. |
| **Live** | Realtime 2.1 mini (`gpt-realtime-2.1-mini`) or the original `gpt-realtime` uses a Realtime connection. | Typed commands, microphone audio while enabled and screenshots on connection, every 10 seconds, during conversation and after actions. |

For Economy voice commands, allow **Speech Recognition** and use a language supported on this Mac. You can type if local speech is unavailable. **Fn** alone always dictates into the current text field on device without using OpenAI credits.

A session stays open after the task ends. Press **Esc twice** to stop. Display sleep, Mac sleep and switching users also end the session.

## Model & Usage

The tab shows model IDs reported by OpenAI or the configured name when no ID is available. An alias can leave the exact snapshot unknown.

- **Session** shows estimated USD for the current session. Its total stays visible after disconnecting until you start another session.
- **Today** and **This month** include Boomerang sessions tracked on this Mac since tracking began, using the Mac’s local calendar. They exclude other apps, other devices and command-line diagnostics.
- **Tokens per $1** divides reported tokens by estimated USD. The result depends on the mix of text, images, audio, cached input, output and transcription. For example, 5,000 tokens costing $0.25 works out to 20,000 tokens per dollar for that mix.

The **monthly spending limit** defaults to **US$12**. Adjust it in **Model & Usage**. The app stops work when its local estimate reaches the limit for this calendar month. With the limit enabled, Boomerang also stops if a completed model response cannot be priced. Requests already in flight can put the total over the limit. This setting covers only this Mac and cannot enforce an account-wide cap. The preview has no paid subscription or checkout.

Boomerang calculates estimates locally from usage reports and [OpenAI’s published rates](https://developers.openai.com/api/docs/pricing.md). Missing usage details, interrupted reports or unknown prices can leave a partial total. Unpriced tokens may still incur charges. Check the [OpenAI usage dashboard](https://platform.openai.com/usage) for account-wide costs.

## What is implemented

- Economy and Live task execution with text-only replies and custom function tools.
- A compact two-way conversation bar under the menu bar, with animated status and assistant replies that remain visible while tasks run.
- Animated, labeled screen highlights when the assistant asks the user to perform a visible step.
- Screen capture, Accessibility context and post-action screenshots.
- Click, double/triple/right/middle click, drag, scroll, type, key combinations, held keys, app switching, navigation, desktop and screenshot tools.
- Boomerang artwork, warm orange/coral theme, menu icon and textured boomerang assistant cursor. The system cursor is temporarily hidden during AI actions and restored afterward.
- Local Keychain credential storage. No Gemini calls or Google AI credentials.
- Manifest V3 Chrome companion with selected-tab reading, clicking, filling and scrolling, a paired loopback bridge and a visible stop control.

## Chrome setup

1. Visit `chrome://extensions`, enable Developer mode, then choose **Load unpacked** and select `chrome-extension` in this folder.
2. In Boomerang's Mac menu, choose **Chrome companion → Pair**. This enables the local bridge and copies a random pairing code.
3. On a normal web page, click the extension's toolbar icon. Paste the pairing code into the side panel and choose **Enable this tab**.
4. Keep the panel open. Connect the Mac assistant, then speak, type in the Mac bar, or send a task from the side panel.
5. After navigation to a different origin, click the toolbar icon again and enable the tab if Chrome revoked its temporary permission.

The extension is a companion to the Mac app, not a standalone AI client. No API key is stored in Chrome. The bridge binds only to `127.0.0.1:19471` and requires the pairing code. It starts disabled each app launch. **Disconnect Chrome** turns off the bridge. Both that button and the extension’s Stop button end any active AI session, including buffered voice input.

## Account portal

The companion portal in [`portal/`](portal/) provides AWS Amplify Gen3 email/password authentication, an RLS-protected account/download dashboard, and a short-lived one-time website-to-app handoff. It is configured for `boomerang.corevia.in` and does not use Google sign-in. The admin bootstrap, Cloudflare DNS steps, privacy data boundaries, and the current unnotarized macOS preview warning are in [`portal/docs/DEPLOYMENT.md`](portal/docs/DEPLOYMENT.md).

## Build and checks

Requires macOS 14+, Apple Command Line Tools and a compatible macOS SDK. This machine's SDK 27 compiler plugin was incomplete, so `scripts/bundle.sh` selects the installed macOS 26.5 SDK when available.

```sh
bash scripts/bundle.sh
open "${BOOMERANG_BUILD_ROOT:-${TMPDIR:-/tmp}/BoomerangBuild}/Boomerang.app"
```

The signed app bundle is built outside the synced workspace to avoid Finder metadata invalidating its signature. `BOOMERANG_BUILD_ROOT` can override its location. The build script provisions a stable, self-signed signing identity in the ignored `.build/signing` directory. It does not require an AWS access key or a Keychain password. If the local signing identity changes, macOS may need the app's privacy permissions and Keychain access approved again.

Use **Model & Usage** to select the model. Both transports use the app's custom function tools for Mac actions.

## Troubleshooting

If OpenAI rejects the session, read the error in the bar. Check the API project if you see a key, access or billing error. Live retries a temporary network failure up to three times. A rejected configuration stops immediately.

The optional diagnostic checks model availability with the saved key in Economy mode. In Live mode it opens a session and submits a synthetic blank image. It never activates the microphone, captures a screen or runs computer actions. By default, it requests no model reply.

```sh
/Applications/Boomerang.app/Contents/MacOS/Boomerang --check-connection
```

Add `--unlock` to permit a macOS Keychain prompt. Add `--test-reply` only if you intend to request one short, billable text response. The diagnostic disables model tools for that request. If a display check fails during a local test, wake and unlock the Mac and confirm that Screen Recording is enabled.

Run the offline protocol, keyboard and interruption checks with the following command.

```sh
bash scripts/test.sh
```

Browser action tests: `npm install` then `npm test`.

## Current limitations

A successful build and offline checks do not prove live model accuracy. OpenAI account access, actual voice latency, permissions and real computer tasks require an authenticated local trial. The assistant observes sampled screenshots, not a full desktop video stream. Some apps expose little Accessibility information. Browser scripts cannot run on Chrome internal pages, the Web Store or pages Chrome restricts. DOM clicks are synthetic and some sites ignore them. Sensitive fields are blocked by the extension. Prompts ask before consequential actions; this is model behavior, not a guaranteed approval barrier. Observe tasks and interrupt mistakes.

The Chrome ZIP is prepared for local loading and a later store upload, not published or approved. macOS release signing/notarization is prepared in `scripts/release-macos.sh`; see `docs/MACOS_RELEASE.md`. See `docs/CHROME_STORE.md` for the remaining publisher requirements.

## Source and license

Derived from [Spacedive by abuzar0013](https://github.com/abuzar0013/spacedive), under the MIT license, preserved in `LICENSE`. This fork uses OpenAI Responses and Realtime, introduces the Boomerang brand, and adds the Chrome companion and local bridge. It is independent of OpenAI, Google and the original project. Source is available at [amarjitprasad8102/boomerang](https://github.com/amarjitprasad8102/boomerang).
