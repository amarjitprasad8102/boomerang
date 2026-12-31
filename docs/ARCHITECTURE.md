# Boomerang architecture

```mermaid
flowchart LR
    Fn[Fn key] --> Dictation[On-device Speech recognizer]
    Dictation --> Caret[Focused text selection]
    CtrlFn[Control–Fn] --> Agent[Mac session controller]
    Agent --> Audio[Microphone when enabled]
    Agent --> Capture[ScreenCaptureKit + Accessibility]
    Capture -->|Every 10s and after actions| OpenAI[OpenAI Realtime]
    Audio --> OpenAI
    OpenAI -->|Streamed text| Bar[Conversation bar and captions]
    OpenAI -->|Model IDs and token counts| Meter[Local usage meter]
    Meter -->|Session estimate| Bar
    Meter --> Tab[Model & Usage]
    OpenAI -->|Function calls| Agent
    Agent --> Tools[Mac mouse / keyboard / app tools]
    Agent <--> Bridge[Authenticated 127.0.0.1 bridge]
    Bridge <--> Chrome[Chrome side panel and selected-tab actions]
    Esc[Double-Escape] --> Stop[Cancel tasks, timer, microphone and connection]
    Stop --> Agent
    Stop --> Dictation
```

The app sends custom JSON function tools to OpenAI Realtime. It resamples mono PCM microphone chunks from 16kHz to 24kHz. Server VAD detects speech boundaries; response creation is coordinated with tool completion to avoid simultaneous responses. Realtime image inputs receive sampled screenshots. Only the most recent three standalone screenshot items are retained in the Realtime conversation; tool results and the rest of the session still contribute to context and billing.

Each socket has a `UsageFeed` that reads model IDs and deduplicates response and transcription reports before the conversation filters out canceled replies or late transcripts. `UsageMeter` uses the reported model when available and falls back to the configured model. It applies the bundled [OpenAI rates](https://developers.openai.com/api/docs/pricing.md) when each report arrives, counting cached input once at its own rate. Missing reports or unsupported rates mark estimates as partial.

The meter preserves session totals across automatic reconnects. Starting a new session resets that total. Local day and month totals roll over independently. Only the Mac assistant connects the feed to the meter, so command-line diagnostics and on-device dictation do not contribute.

Each desktop action runs through Toolbox and Computer. Coordinates are normalized to 0–999 and mapped to the active display. User mouse events and posted agent events are distinguished by a private event tag. The orange cursor hides the normal cursor only during action execution and restores it afterward. An operating-system permission denial is surfaced through the setup UI or session error.

Fn dictation is independent of OpenAI and does not take screenshots. It captures the focused Accessibility text element at the start. On completion, it inserts through AXSelectedText when supported, with a Unicode keyboard fallback. A changed focus prevents blind insertion; the transcript is copied instead. This mode requires an available on-device Speech recognition language.

The Chrome bridge is a local HTTP listener bound to loopback, started by the user. Requests require a random pairing code. The extension retains the code in session storage and polls only while its side panel has an enabled tab. Browser action execution is limited to four named operations; it cannot execute arbitrary model-produced JavaScript. The OpenAI API key never enters Chrome.

The app uses developer-controlled native execution, so it is intended for direct notarized macOS distribution. Signing and notarization need publisher-owned credentials; the local development build uses a project-local self-signed certificate. The project does not claim a sandboxed Mac App Store approval path.
