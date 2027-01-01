# OpenAI API migration decision ledger

**Boomerang 0.1.4 for macOS** · This release targets lower OpenAI costs and clear model and dollar usage reporting. The implementation adds an on-demand mode and retains the original live connection. The existing direct OpenAI integration uses URLSession and the user's Keychain credential. The existing credential and account portal remain compatible.

## Model selection and implementation stages

1. **Requests and voice.** With no saved model, select [GPT-6 Luna](https://developers.openai.com/api/docs/models/gpt-6-luna) for image input, text replies and sequential function calls. Local transcription and on-demand images reduce billable input. Waiting for complete replies can add latency.
2. **Compatibility.** Preserve explicitly saved selections and allow [Realtime 2.1 mini](https://developers.openai.com/api/docs/models/gpt-realtime-2.1-mini) or the original `gpt-realtime` for streaming. Model access depends on the user's project. The client never silently changes models or switches local speech to cloud audio.
3. **Meter and controls.** Apply [published prices](https://developers.openai.com/api/docs/pricing.md) to reported usage. Offer an adjustable estimated US$12 monthly limit per Mac. Usage can overshoot and does not establish a profitable subscription allowance.

## Migrate from Chat Completions to the Responses API

The previous integration used Realtime. There was no Chat Completions route to remove. The table records source decisions for the new Responses path and the retained routes. Swift source files are under `Sources/Boomerang`. Checks refer to offline suites or explicit local checks, with results recorded separately.

| Workflow | Route and evidence | Check |
| --- | --- | --- |
| Typed tasks | `Agent.submit` → `EconomyClient` → POST /v1/responses with the latest screen image. Live remains selectable. | EconomyClientTests |
| Voice tasks | `LocalCommands` requires on-device recognition. Economy sends transcripts. Live sends enabled microphone audio. | LocalCommandsTests and a Mac speech trial |
| Live conversation | `LiveClient` streams text over Realtime. Only Live starts the 10-second screenshot timer in `Agent`. | LiveClientTests |
| Mac actions | `Agent` routes declared functions through `Toolbox` and reports the matching result with the latest observation. | EconomyClientTests and a supervised Mac trial |
| Paired Chrome actions | `BrowserBridge` retains the authenticated local bridge and enabled-tab restriction. | BrowserBridgeTests and `npm test` |
| Fn dictation and wake word | `Dictation` and `WakeWord` recognize locally. Dictation inserts text without a model request. | FunctionShortcutsTests and a Mac keyboard trial |
| Key and connection checks | `ConnectionCheck` uses the saved key. Economy checks model access by GET. Live submits a synthetic image. Neither requires generation. | `--check-connection` |
| Optional generation diagnostic | `--test-reply` adds one billable short reply to a synthetic image. No desktop capture, microphone or tool execution. | Separate explicit opt-in |
| Costs and stopping | `UsageMeter` handles both transports. `Agent` checks estimated spend before starting and after reports. | EconomyUsageTests, UsageTests and Model & Usage review |

## Guidance decisions

| Guidance | Applicability and support | Decision and evidence |
| --- | --- | --- |
| Instruction file naming | No instruction file change needed | Keep existing project files and reuse `Prompt.instruction`. |
| Streaming and WebSocket mode | Existing Live streaming works independently of Responses | Keep the Realtime socket. Economy uses sequential HTTPS and waits for completed output before dispatching any action. A second socket would complicate cancellation and recovery. |
| Data privacy and residency | Account retention and regional requirements unknown | `store: false` disables response retrieval. The direct endpoint has no regional override. No Zero Data Retention or residency guarantee. Keep prompts, images and transcripts out of metering and the portal. |
| Processing tiers | Interactive requests need timely feedback | Leave service tier unset. Batch processing would delay actions. Estimates use standard pricing. |
| Prompt caching, keys, retention and breakpoints | Shared instructions and tools, changing screens | No custom key, extended retention or explicit cache breakpoint. No measured reuse justifies a paid cache write policy. Earlier-model retention settings do not apply to Luna. |
| Prompt cache diagnostics | Supported through usage reports | `UsageTotals.luna` separates ordinary input, cached reads and write durations. It flags invalid totals as incomplete. No prompt logging. |
| State management and instruction persistence | Stateless requests need explicit context | `EconomyClient.submit` sends instructions each time. `input()` replays up to two exchanges and two matched call/result pairs. No stored thread or previous response ID. |
| Reasoning effort, encrypted items and preservation | Short sequential actions favor low latency | Set effort to `none`. Preserve any returned encrypted reasoning alongside the associated function call in bounded memory. No explicit request for additional reasoning data. |
| Reasoning summaries and tool-call preambles | No visible reasoning feed needed | Display final text and local activity status. Do not request summaries or replay preambles as answers. |
| Verbosity and maximum output tokens | Compact text and function arguments | Leave verbosity at default. Bound responses to 512 tokens and the optional diagnostic to 16. Incomplete output stops the turn before dispatch. |
| Assistant message phases | No streamed Economy assistant history | Keep completed exchanges only. Intermediate tool steps use function items. No phase reconstruction from text. |
| Context compaction | Local bounded history replaces long threads | Keep at most one image per request and truncate older text. Pause after 12 actions. No remote compaction job. |
| Structured outputs | Text replies plus custom functions | Preserve optional arguments with `strict: false`. Check completion, tool name, call ID and JSON object arguments before dispatch. No separate JSON schema for user-facing prose. |
| Tool choice, search and additional tools | Existing fixed declarations suffice | Use `auto` for tasks and `none` for diagnostics. No hosted search or additional tool discovery needed. |
| Parallel and programmatic tool calling | Screen actions depend on the previous result | Disable parallel calls. Accept one action at a time. Keep execution in the app with existing permission and stop controls. No generated programs. |
| Model-aligned tool interfaces | Existing Mac and Chrome functions fit the task | Keep normalized screen coordinates, paired browser actions and result IDs. Repository editing tools are outside this workload. |

## Outcome

Source changes cover the three stages above. See [architecture](docs/ARCHITECTURE.md), [privacy](docs/PRIVACY.md) and the [user guide](README.md). The local estimate cannot enforce a cross-device plan. No production billing change is part of this migration.

**Verification** · All three implementation stages passed the offline checks. The [validation log](docs/VALIDATION.md) records 83 local Swift tests, including 62 also tested in release configuration, five Chrome tests, the portal build and app signature checks. Model access, real speech, live task quality, latency and practical per-user cost require a separate supervised trial. No billable reply was requested.
