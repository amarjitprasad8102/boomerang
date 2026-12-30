# Chrome Web Store handoff

Package: `Boomerang-Chrome.zip` beside the source folder. The manifest is at the ZIP root.

## Listing draft

Name: Boomerang — Browser Companion

Summary: Control a Chrome tab with Boomerang for Mac: read, click, fill and scroll through your OpenAI-powered assistant.

Description:
Boomerang connects a Chrome tab to your Boomerang Mac assistant. Enable a tab explicitly, then ask your assistant to read page content, locate controls, fill text fields or scroll. A side panel shows activity and provides a stop button. Your OpenAI API key stays in macOS Keychain. Requires Boomerang for Mac and a compatible OpenAI API account. The extension connects only to a paired app on your own machine.

Single purpose: give the user's Boomerang desktop assistant controlled access to the web tab the user enables.

## Permission explanations

- activeTab: temporary access to the tab selected through the toolbar action.
- scripting: inject packaged code to read elements and execute the requested browser action.
- sidePanel: show pairing, task input, activity and stop controls.
- storage: hold pairing information in browser session storage.
- http://127.0.0.1:19471/*: communicate with the authenticated Boomerang Mac bridge.

There is no remote executable code, all-sites permission, advertising or analytics.

## Before submission

- Test the installed extension with the signed Mac app and a real OpenAI account, including stop, revoked permissions, navigation and closed tabs.
- Supply a publisher name, support contact and publicly accessible privacy-policy URL. The local `chrome-extension/privacy.html` is a draft disclosure, not a hosted policy URL.
- Accurately complete the dashboard privacy questionnaire: website contents and user task text can reach the Mac app and OpenAI. Do not claim that no data leaves the device.
- Capture real extension screenshots after pairing; supply store-required promotional assets and a public Mac download/support page.
- Publish a properly signed and notarized Mac release if distributing broadly.
- Register/access the Chrome Web Store developer account, upload the ZIP and complete review. Upload and publication have not been performed.

Official reference: https://developer.chrome.com/docs/webstore/prepare
