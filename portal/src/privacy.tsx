import React from 'react';
import { createRoot } from 'react-dom/client';
import './style.css';

function Privacy() {
  return <main className="privacy-page"><a className="back-link" href="/">← Back to Boomerang</a><h1>Privacy, plainly.</h1><p>Last updated December 30, 2026</p>
    <h2>What the account website stores</h2><p>Boomerang’s portal uses AWS Amplify email/password authentication. For account management, the service stores your account email, display name, account creation time, last portal visit, and a record of app download events. The administrator view is limited to these account and release records.</p>
    <h2>What the website does not collect</h2><p>The portal does not receive screenshots, microphone audio, transcribed speech, assistant prompts, computer actions, or your OpenAI API key. Your API key is entered and stored by the Mac app in your local macOS Keychain.</p>
    <h2>What the Mac app sends to OpenAI</h2><p>During an assistant session that you start, Boomerang may send screenshots and your prompt or voice input to OpenAI for processing. Assistant replies appear as text on screen. Boomerang does not produce spoken reply audio. The app stops sending screen updates when you stop the session. Dictation mode uses Apple's on-device speech recognition and inserts recognized text into the focused field. Use the app only with information you are comfortable sending to your configured OpenAI account.</p>
    <h2>Security and account data</h2><p>Account records use AWS Amplify authentication and PostgreSQL row-level security. The administrator access list is managed outside the public sign-up flow. The site uses one-time, short-lived codes to link an already signed-in website account to the Mac app. It does not place a long-lived login token in the app-link URL.</p>
    <h2>Open-source preview</h2><p>Boomerang is under active development. The downloadable Mac preview is locally code-signed and is not notarized by Apple. Review the source before installing it. A public release will need a Developer ID signature and Apple notarization.</p>
    <h2>Contact</h2><p>For privacy questions, open an issue in the <a className="back-link" href="https://github.com/amarjitprasad8102/boomerang/issues">Boomerang repository</a>.</p>
    <div className="legal-footer">Boomerang · Your Mac, in motion</div>
  </main>;
}
createRoot(document.getElementById('root')!).render(<React.StrictMode><Privacy /></React.StrictMode>);
