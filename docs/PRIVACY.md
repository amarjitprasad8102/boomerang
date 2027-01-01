# Boomerang privacy

Typed sessions start with the microphone muted. During an active task, the Mac app can send commands, screenshots, relevant Accessibility labels and tool results directly to OpenAI. Screens and tool results can contain personal information. API billing and data handling follow your OpenAI account terms.

- **Economy** uses the Mac’s on-device speech recognizer for voice commands. OpenAI receives the recognized text and the latest screen image as needed for a task. The app sends no microphone audio or idle screen updates in this mode. Economy sets `store: false` on Responses requests. This disables response storage for later retrieval. It does not establish a Zero Data Retention agreement.
- **Live** sends microphone audio to OpenAI while enabled. It sends a screen image on connection and every 10 seconds, plus updates during speech and after actions. A capture in progress may delay a scheduled update.

Double-Escape within one second or **Stop AI and disconnect** closes the connection, cancels actions, turns off the microphone and cancels periodic capture. Requests already received by OpenAI cannot be recalled. No screenshots are uploaded while disconnected. Display sleep, system sleep or switching out of the current login session stops the assistant. The optional wake word uses on-device recognition. Double Escape disables listening until you explicitly start again.

Fn dictation uses Apple's on-device Speech recognizer with no cloud fallback. Audio is not sent to OpenAI or Apple servers by this dictation implementation. A completed transcript is inserted at the focused text selection. If focus changes, the app copies the transcript to the clipboard and explains why it did not insert it. Password fields are refused. Dictation language support depends on the Mac and installed speech resources.

The OpenAI API key is stored in macOS Keychain. Model and other preferences are stored locally. The separate account portal records profile and signed-in download activity. Your OpenAI API key is never sent to that portal. Session conversation history is held in memory and cleared on disconnect. Requested screenshots can be saved on the user's Desktop.

**Model & Usage** saves model names, tracking dates, aggregate token and request counts, estimated costs, the monthly spending limit and completeness flags in local app preferences. These records stay on this Mac and can include sessions using different API keys. They contain no API keys, account identifiers, prompts, transcripts, audio or screenshots. The account portal receives none of these usage records.

The optional Chrome bridge binds only to 127.0.0.1, requires a pairing token, and starts disabled. The extension shares enabled-tab page text and action results with the Mac app, which can forward them to OpenAI. Disconnect Chrome in the app to close the bridge.

This development version's publisher contact and hosted policy URL must be supplied before public distribution. The bundled privacy manifest declares audio and other user content for app functionality because Live sessions transmit that data to OpenAI. A release review must confirm the final disclosures against the final binary and provider configuration.
