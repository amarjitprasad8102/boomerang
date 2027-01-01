import React from 'react';
import { createRoot } from 'react-dom/client';
import './style.css';

function Privacy() {
  return <main className="privacy-page"><a className="back-link" href="/">← Back to Boomerang</a><h1>Privacy, plainly.</h1><p>Last updated January 1, 2027</p>
    <h2>What the account website stores</h2><p>Boomerang’s portal uses AWS Amplify email/password authentication. For account management, the service stores your account email, display name, account creation time, last portal visit, and a record of app download events. The administrator view is limited to these account and release records.</p>
    <h2>What the website does not collect</h2><p>The portal does not receive screenshots, microphone audio, transcribed speech, assistant prompts, computer actions, or your OpenAI API key. Your API key is entered and stored by the Mac app in your local macOS Keychain.</p>
    <h2>What the Mac app sends to OpenAI</h2>
    <p>When you start an assistant task, Boomerang can send your request, screenshots, screen labels and tool results to OpenAI using your API account. Replies appear as text. Check your screen for sensitive information before starting a task.</p>
    <p><strong>Economy</strong> uses on-device speech recognition for voice commands and sends the transcript to OpenAI. Screenshots go with task requests as needed. There are no periodic screen uploads or microphone audio uploads in this mode.</p>
    <p><strong>Live</strong> sends microphone audio while enabled. It sends screenshots on connection, every 10 seconds and during conversations and actions. Press Escape twice within one second to stop the session. Requests already sent may still incur charges.</p>
    <p><strong>Fn dictation</strong> uses Apple’s on-device speech recognition to insert text into the focused field. It does not use OpenAI.</p>
    <h2>Local spending estimates</h2>
    <p>The Mac app saves your spending limit, model names, dates, aggregate usage counts and estimated costs locally. The account website does not receive those records. The limit applies only to this Mac, and actual charges can exceed the estimate.</p>
    <h2>Security and account data</h2><p>Account records use AWS Amplify authentication and PostgreSQL row-level security. The administrator access list is managed outside the public sign-up flow. The site uses one-time, short-lived codes to link an already signed-in website account to the Mac app. It does not place a long-lived login token in the app-link URL.</p>
    <h2>Open-source preview</h2><p>Boomerang is under active development. The downloadable Mac preview is locally code-signed and is not notarized by Apple. Review the source before installing it. A public release will need a Developer ID signature and Apple notarization.</p>
    <h2>Contact</h2><p>For privacy questions, open an issue in the <a className="back-link" href="https://github.com/amarjitprasad8102/boomerang/issues">Boomerang repository</a>.</p>
    <div className="legal-footer">Boomerang · Your Mac, in motion</div>
  </main>;
}
createRoot(document.getElementById('root')!).render(<React.StrictMode><Privacy /></React.StrictMode>);
