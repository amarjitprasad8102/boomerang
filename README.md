# Boomerang

A native macOS computer-use assistant powered by your OpenAI API key. Talk or type, let Boomerang inspect the screen, and steer it as it clicks, types, scrolls and switches apps. The companion Chrome extension adds page text and DOM-based actions for a tab you explicitly enable.

## Start on your Mac

1. Open **Boomerang** in Applications. For a new installation, unzip the [Mac preview](https://boomerang.corevia.in/downloads/Boomerang-Mac.zip) and move **Boomerang.app** to Applications before opening it. Use the same copy each time.
2. If Boomerang offers **Unlock saved key**, click it and approve the macOS Keychain dialog. Only enter your Mac login password in the system dialog. Otherwise, enter your OpenAI API key in the setup window when requested. It is checked against the selected model and saved to **macOS Keychain**, under `com.boomerang.app`. API usage is billed to your OpenAI account.
3. Grant Microphone, Screen Recording and Accessibility permissions when macOS asks. If Boomerang is missing from Screen & System Audio Recording, the setup window offers a draggable app card. The supported fallback is **+**, choose Boomerang, and turn on its switch. You can copy the app location from the card and use **Command–Shift–G** in the picker.
4. After setup, a compact Boomerang bar sits just below the menu bar near the notch. Press **Control–Fn** to start an AI session or **Fn** to dictate into the focused text field. The bar shows animated waves while listening or working. Click its boomerang mark, or the menu bar icon, to open the full controls. Press **Esc twice within one second** to stop and return to the full Boomerang panel.
5. Start with a harmless task, such as “Open Calculator and calculate 12 times 8.” Watch the result before trying consequential work.

The current development build is signed with a local self-signed certificate, not an Apple Developer ID certificate. It is built for this Mac's architecture and is not notarized for public distribution.

## Keyboard controls

| Shortcut | Behavior |
| --- | --- |
| Fn / Globe tap | Show the compact bar and start local dictation; tap again to insert the finished transcript at the caret. The bar then returns to its search-and-mic state. |
| Control–Fn | Start the OpenAI computer-use session. |
| Esc twice within one second | Stop dictation/actions, close OpenAI, cancel screen uploads and open the full Boomerang panel. |
| Option–Shift–Space | Focus the compact search bar. |

The idle compact bar accepts typed tasks. Press Return or its send button to connect with the microphone muted and submit the request. Click the mic button or press Control–Fn for voice input. Replies appear as text. Clicking the boomerang mark expands the full settings panel. The floating bar stays visible while Boomerang runs and does not start an AI session on its own.

In **System Settings → Keyboard**, set **Press Fn / Globe key to → Do Nothing** to avoid Apple's built-in Fn shortcut. Some external keyboards do not expose their Fn key; use the menu controls in that case.

The AI session sends a screenshot on connection and **every 10 seconds**, plus conversational and post-action frames. It remains connected after finishing a task. Double Escape ends the session. Display sleep, Mac sleep and switching to another user also end it. Screenshots provide context; they do not authorize unrelated new tasks. The menu panel shows that API usage is active. Fn dictation uses on-device speech recognition and requires Speech Recognition permission and a supported local language. It does not spend OpenAI credits.

## Model & Usage

Click the Boomerang menu bar icon and select **Model & Usage**, or click the dollar amount in the active conversation bar. The tab shows the Realtime and transcription model IDs that OpenAI reports. When an ID is unavailable, Boomerang shows the configured model. If OpenAI returns an alias, the exact model snapshot may remain unknown.

- **Session** shows estimated USD for the current session. Its total stays visible after disconnecting until you start another session.
- **Today** and **This month** include Boomerang sessions tracked on this Mac since tracking began, using the Mac’s local calendar. They exclude other apps, other devices and command-line diagnostics.
- **Tokens per $1** divides reported tokens by estimated USD. The result depends on the mix of text, images, audio, cached input, output and transcription. For example, 5,000 tokens costing $0.25 works out to 20,000 tokens per dollar for that mix.

Boomerang calculates estimates locally from usage reports and [OpenAI’s published rates](https://developers.openai.com/api/docs/pricing.md). Missing usage details, interrupted reports or unknown prices can leave a partial total. Unpriced tokens may still incur charges. Check the [OpenAI usage dashboard](https://platform.openai.com/usage) for account-wide costs.

## What is implemented

- OpenAI Realtime WebSocket connection with microphone input, live transcripts, text-only assistant replies and function tools.
- A compact two-way conversation bar under the menu bar, with animated status and assistant replies that remain visible while tasks run.
- Animated, labeled screen highlights when the assistant asks the user to perform a visible step.
- Screen capture and Accessibility context; screenshot after desktop actions.
- Click, double/triple/right/middle click, drag, scroll, type, key combinations, held keys, app switching, navigation, desktop and screenshot tools.
- Boomerang artwork, warm orange/coral theme, menu icon and textured boomerang assistant cursor. The system cursor is temporarily hidden during AI actions and restored afterward.
- Local Keychain credential storage. No Gemini calls or Google AI credentials.
- Manifest V3 Chrome companion: selected-tab reading, clicking, filling and scrolling; paired loopback bridge; a visible stop control.

## Chrome setup

1. Visit `chrome://extensions`, enable Developer mode, then choose **Load unpacked** and select `chrome-extension` in this folder.
2. In Boomerang's Mac menu, choose **Chrome companion → Pair**. This enables the local bridge and copies a random pairing code.
3. On a normal web page, click the extension's toolbar icon. Paste the pairing code into the side panel and choose **Enable this tab**.
4. Keep the panel open. Connect the Mac assistant, then speak, type in the Mac bar, or send a task from the side panel.
5. After navigation to a different origin, click the toolbar icon again and enable the tab if Chrome revoked its temporary permission.

The extension is a companion to the Mac app, not a standalone AI client. No API key is stored in Chrome. The bridge binds only to `127.0.0.1:19471` and requires the pairing code. It starts disabled each app launch. **Disconnect Chrome** in the Mac app turns it off.

## Account portal

The companion portal in [`portal/`](portal/) provides AWS Amplify Gen3 email/password authentication, an RLS-protected account/download dashboard, and a short-lived one-time website-to-app handoff. It is configured for `boomerang.corevia.in` and does not use Google sign-in. The admin bootstrap, Cloudflare DNS steps, privacy data boundaries, and the current unnotarized macOS preview warning are in [`portal/docs/DEPLOYMENT.md`](portal/docs/DEPLOYMENT.md).

## Build and checks

Requires macOS 14+, Apple Command Line Tools and a compatible macOS SDK. This machine's SDK 27 compiler plugin was incomplete, so `scripts/bundle.sh` selects the installed macOS 26.5 SDK when available.

```sh
bash scripts/bundle.sh
open "${BOOMERANG_BUILD_ROOT:-${TMPDIR:-/tmp}/BoomerangBuild}/Boomerang.app"
```

The signed app bundle is built outside the synced workspace to avoid Finder metadata invalidating its signature. `BOOMERANG_BUILD_ROOT` can override its location. The build script provisions a stable, self-signed signing identity in the ignored `.build/signing` directory. It does not require an AWS access key or a Keychain password. If the local signing identity changes, macOS may need the app's privacy permissions and Keychain access approved again.

The default model is `gpt-realtime`. You may choose another image-capable, function-calling Realtime model supported by your OpenAI account:

```sh
defaults write com.boomerang.app openaiModel -string gpt-realtime
```

Restart the app after changing the model. This is a custom function-tool desktop controller; it does not use the separate Responses API computer tool.

## Troubleshooting

If OpenAI rejects the session, read the error in the bar. Check the API project if you see a key, access or billing error. A temporary network failure gets up to three automatic retries. A rejected configuration stops immediately.

This optional diagnostic uses the saved key, connects to OpenAI and submits a blank image. It never activates the microphone, captures a screen or runs computer actions. By default, it requests no model reply.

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

Derived from [Spacedive by abuzar0013](https://github.com/abuzar0013/spacedive), under the MIT license, preserved in `LICENSE`. This fork replaces the Gemini transport with OpenAI Realtime, introduces the Boomerang brand, and adds the Chrome companion and local bridge. It is independent of OpenAI, Google and the original project. Source is available at [amarjitprasad8102/boomerang](https://github.com/amarjitprasad8102/boomerang).
