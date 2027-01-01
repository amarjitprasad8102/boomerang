# Boomerang architecture

```mermaid
flowchart LR
    Fn[Fn key] --> Dictation[On-device dictation]
    Dictation --> Caret[Focused text selection]
    Input[Typed request or Control–Fn] --> Agent[Mac session controller]
    Agent --> Economy[Economy client]
    Agent --> Live[Live client]
    Speech[On-device voice commands] -->|Text| Economy
    Screen[ScreenCaptureKit and Accessibility] -->|On request and after actions| Economy
    Screen -->|Connect, 10s timer, speech and actions| Live
    Mic[Microphone when enabled] --> Live
    Economy <-->|HTTPS| Responses[OpenAI Responses]
    Live <-->|WebSocket| Realtime[OpenAI Realtime]
    Economy -->|Text and function calls| Agent
    Live -->|Text and function calls| Agent
    Agent --> Bar[Conversation bar and captions]
    Agent --> Meter[Local usage meter]
    Meter -->|Stop at estimated limit| Agent
    Meter --> Tab[Model & Usage]
    Agent --> Tools[Mac mouse, keyboard and app tools]
    Agent <--> Bridge[Authenticated loopback bridge]
    Bridge <--> Chrome[Chrome side panel and selected tab]
    Esc[Double Escape] --> Agent
    Esc --> Dictation
```

## Session and model selection

`AssistantModel` reads the saved choice when a session starts. With no saved choice, Boomerang selects Economy. Both clients use the user's OpenAI key from macOS Keychain and the same custom function tools. The optional wake word runs on device. Double Escape stops the active session, cancels actions and disables listening. Requests already sent can still incur charges.

**Economy** uses `gpt-6-luna`. The Mac transcribes voice commands on device. If local recognition is unavailable, the user can type. `EconomyClient` sends a Responses request for a command or a tool result, with at most one screen image. It sends no periodic screenshots or microphone audio. Each request includes the instructions, up to two previous exchanges and up to two recent function calls paired with their results. The client sets `store: false`, keeps this context in memory and clears it on disconnect. It waits for a completed response before passing a single tool call to the agent. After 12 actions it pauses for another request.

**Live** uses `gpt-realtime-2.1-mini` or `gpt-realtime`. The app resamples mono microphone audio from 16 to 24 kHz. OpenAI detects speech boundaries and streams text back. The app sends screenshots on connection, every 10 seconds, during speech and after actions. It keeps the latest three standalone screenshot items in the Realtime conversation. Tool results and the remaining conversation can still contribute to billing.

## Usage and spending

`UsageMeter` receives Responses usage and deduplicated Realtime response and transcription reports. It uses the reported model ID when available, falling back to the configured model. It applies the bundled [OpenAI rates](https://developers.openai.com/api/docs/pricing.md) as reports arrive. Missing reports and unsupported rates can leave partial estimates.

The session total survives reconnects and resets on a new session. Local day and month totals roll over independently. The agent checks the adjustable monthly limit (US$12 by default) before starting and when usage arrives. Requests in flight and missing reports can cause overspending. The estimate covers assistant sessions on this Mac. Command-line diagnostics, other devices and other apps are outside the limit. The portal does not enforce a subscription or receive these totals.

## Local controls

Desktop actions run through `Toolbox` and `Computer`. Coordinates map from 0–999 to the active display. A private event tag distinguishes agent actions from user mouse events. The orange cursor hides the system cursor during action execution and restores it afterward. The setup UI or session error reports permission failures.

Fn dictation works independently of OpenAI and takes no screenshots. It captures the focused Accessibility text element when it starts. On completion, it inserts through AXSelectedText when supported, with a Unicode keyboard fallback. If focus changes, the app copies the transcript to the clipboard instead. Dictation requires a supported on-device language.

The Chrome bridge listens on 127.0.0.1 when enabled by the user. Requests require a random pairing code. The extension retains the code in session storage and polls only while its side panel has an enabled tab. It supports reading, clicking, filling and scrolling. It cannot execute arbitrary model-produced JavaScript. The OpenAI API key stays out of Chrome.

The app targets direct notarized macOS distribution. Signing and notarization require publisher credentials. Local builds use a project-local self-signed certificate.
