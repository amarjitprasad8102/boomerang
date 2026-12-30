# Admin data boundaries

The admin screen intentionally exposes only account email, display name, profile creation and last-seen timestamps, and download events. The app’s runtime data is private and is not collected by the account service.

Never add screenshots, microphone audio, transcript text, prompts, computer-control event streams, OpenAI keys, AWS credentials, or password/session material to these tables. For a future support feature, obtain a separate opt-in and establish a retention schedule before collecting anything new.
