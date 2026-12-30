# Boomerang account portal

The portal is a Vite single-page app with AWS Amplify Gen3 email/password authentication. It is configured for `https://boomerang.corevia.in` and the Boomerang macOS custom URL scheme. It does not enable a Google provider.

## Authentication and collected data

The account service stores account email, display name, account creation and last-seen times, and signed-in download events. It does not collect computer screenshots, microphone audio, transcripts, prompts, AI task history, or OpenAI API keys. The OpenAI key belongs in the local macOS Keychain.

Each table has PostgreSQL row-level security. Ordinary users can view and update their own profile and list their own download events. Only profiles explicitly listed in `public.admin_users` can inspect account and download rows for the admin panel. Admin promotion is deliberately not available in the browser.

## Admin bootstrap

After the first owner creates and verifies their account in the production environment, use the Amplify Gen3 CLI to add that user to the access table. Replace the email with the owner’s verified sign-in email.

```sh
id=$(aws amplifygen3 backend user get --env production --email 'OWNER_EMAIL' --query Id --output text)
aws amplifygen3 db query "insert into public.admin_users (user_id) values ('$id') on conflict do nothing" --env production
```

The admin page can then list account profiles and recorded downloads. It cannot read passwords, login sessions, screenshots, audio, prompts, computer actions, or user API keys. Do not add an admin from the browser or from a public migration.

## Handoff to the Mac app

The web app creates a random 256-bit code and saves only its SHA-256 digest in `app_handoffs`. The code expires after five minutes and can be redeemed once with `public.redeem_app_handoff`. It is passed to `boomerang://auth/callback?code=...`. The native client must hash the code and call `/rest/rpc/redeem_app_handoff` with the Amplify publishable key, then discard the raw code. No long-lived Amplify session token is passed through the deep link.

The account portal is the authentication interface. The first native handoff confirms the signed-in account to the Mac app, while OpenAI credentials stay local in Keychain. This handoff alone is not a refreshable native Amplify session.

The Mac app caches the Keychain lookup result for the process lifetime and does not retry a denied or cancelled read on every UI refresh. Saving a replacement key updates the existing item when possible, which preserves its access policy. A new code-signing identity can still require a fresh macOS approval. Keep the local signing identity intact between developer builds. Public releases need the same Apple Developer ID identity across updates so macOS can recognize the app consistently. Build the signed bundle outside synced folders because Finder metadata can invalidate a bundle signature.

The account code pins the Amplify client’s transitive `better-auth` package to version `1.7.32`, which is beyond the affected range reported for GHSA-q747-mqgr-4gh7. The portal enables only email/password authentication. Keep the lockfile override and re-check the advisory when upgrading the Amplify client.

## Local development

```sh
npm ci
npm run dev
```

Copy `.env.example` to `.env.local` and enter the Amplify backend URL and publishable key. Those values are public client configuration, not AWS access credentials. Never put AWS credentials, service-role credentials, OpenAI API keys, or SMTP passwords in this file.

The deployed auth backend uses Amplify’s shared email sender, which currently has a daily account/region limit. Set a verified SMTP provider secret in Amplify if production sign-up volume requires a dedicated sender.

## Cloudflare custom domain

First deploy the branch in Amplify and use its **Custom domains** page to add `boomerang.corevia.in`. Amplify will show the exact Cloudflare DNS records, including ACM certificate validation records. Copy those exact records into Cloudflare DNS. This project does not guess or overwrite existing DNS records. Verify HTTPS and the email verification callback before advertising production authentication.

The planned AWS Amplify **Basic** tier is currently $0/month, with fixed service allowances. Amplify pauses workloads when a Basic allowance is exhausted rather than billing an overage. AWS pricing can change, so verify the account’s selected plan and keep overage billing off. DNS remains on Cloudflare, so this setup does not add a Route 53 hosted zone.

## Mac release

The bundled `public/downloads/Boomerang-Mac.zip` is a developer preview. It is locally signed but is not signed with an Apple Developer ID and is not notarized. A public macOS release requires the owner’s Apple Developer ID signing certificate and notarization credentials. The website account sign-in does not replace the separate macOS Keychain approval for the locally stored OpenAI key. Do not describe the current ZIP as a notarized release.
