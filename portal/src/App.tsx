import { useCallback, useEffect, useState } from 'react';
import type { CSSProperties, FormEvent } from 'react';
import { backend, isBackendConfigured } from './client';

type User = { id: string; email: string; name?: string; emailVerified?: boolean };
type Account = { user: User };
type Profile = { id: string; email: string; display_name: string; created_at: string; last_seen_at: string | null };
type Download = { id: number; owner_id: string; artifact: string; created_at: string };
type Mode = 'signin' | 'signup';

const artifact = 'Boomerang-Mac.zip';
const release = '0.1.4';

function errorText(error: unknown): string {
  const e = error as { code?: string; message?: string; retryAfter?: number };
  if (e?.code === 'EMAIL_NOT_VERIFIED') return 'Check your inbox for the verification link, then sign in again.';
  if (e?.code === 'INVALID_EMAIL_OR_PASSWORD') return 'That email and password did not match.';
  if (e?.code === 'USER_ALREADY_EXISTS_USE_ANOTHER_EMAIL') return 'That account already exists. Switch to sign in or reset your password.';
  if (e?.code === 'PASSWORD_TOO_SHORT') return 'Use a password with at least 12 characters.';
  if (e?.retryAfter) return `Please wait ${e.retryAfter} seconds before trying again.`;
  return e?.message || e?.code || 'Something went wrong. Please try again.';
}

function Logo({ small = false }: { small?: boolean }) {
  return <a className={`brand${small ? ' brand-small' : ''}`} href="#top" aria-label="Boomerang home">
    <img src="/boomerang-icon.png" alt="" />
    <span>Boomerang</span>
  </a>;
}

function App() {
  const [account, setAccount] = useState<Account | null>(null);
  const [mode, setMode] = useState<Mode>('signin');
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState('');
  const [resetToken, setResetToken] = useState(new URLSearchParams(location.search).get('token') ?? '');
  const [admin, setAdmin] = useState(false);
  const [profiles, setProfiles] = useState<Profile[]>([]);
  const [downloads, setDownloads] = useState<Download[]>([]);

  const loadAccount = useCallback(async () => {
    if (!backend) return;
    const { data, error } = await backend.auth.getSession();
    if (error) setMessage(errorText(error));
    const next = data?.session?.user ? { user: data.session.user as User } : null;
    setAccount(next);
    return next;
  }, []);

  useEffect(() => { void loadAccount(); }, [loadAccount]);

  useEffect(() => {
    if (!backend || !account) return;
    void (async () => {
      const user = account.user;
      const found = await backend.from('profiles').select('id').eq('id', user.id).maybeSingle();
      if (!found.data) {
        await backend.from('profiles').insert({
          id: user.id,
          email: user.email,
          display_name: user.name || user.email.split('@')[0],
          last_seen_at: new Date().toISOString(),
        });
      } else {
        await backend.from('profiles').update({ last_seen_at: new Date().toISOString() }).eq('id', user.id);
      }
      const adminCheck = await backend.from('admin_users').select('user_id').eq('user_id', user.id).maybeSingle();
      setAdmin(Boolean(adminCheck.data));
    })();
  }, [account]);

  useEffect(() => {
    if (!backend || !account || !admin) return;
    void (async () => {
      const [profileResult, downloadResult] = await Promise.all([
        backend.from('profiles').select('id,email,display_name,created_at,last_seen_at').order('created_at', { ascending: false }).limit(250),
        backend.from('download_events').select('id,owner_id,artifact,created_at').order('created_at', { ascending: false }).limit(500),
      ]);
      setProfiles((profileResult.data ?? []) as Profile[]);
      setDownloads((downloadResult.data ?? []) as Download[]);
    })();
  }, [account, admin]);

  async function submitAuth(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!backend) return;
    setBusy(true); setMessage('');
    const form = new FormData(event.currentTarget);
    const email = String(form.get('email') || '').trim().toLowerCase();
    const password = String(form.get('password') || '');
    const name = String(form.get('name') || '').trim();
    try {
      if (mode === 'signup') {
        const { data, error } = await backend.auth.signUp.email({ email, password, name, callbackURL: location.origin });
        if (error) throw error;
        if (data?.session?.user) setAccount({ user: data.session.user as User });
        else setMessage('Account created. Check your email for a verification link, then sign in here.');
      } else {
        const { data, error } = await backend.auth.signIn.email({ email, password });
        if (error) throw error;
        if (data?.user) setAccount({ user: data.user as User });
        else await loadAccount();
      }
    } catch (error) { setMessage(errorText(error)); }
    finally { setBusy(false); }
  }

  async function forgotPassword() {
    if (!backend) return;
    const email = window.prompt('Enter your account email to receive a reset link');
    if (!email) return;
    setBusy(true); setMessage('');
    try {
      const { error } = await backend.auth.requestPasswordReset({ email: email.trim().toLowerCase(), redirectTo: `${location.origin}/?reset=1` });
      if (error) throw error;
      setMessage('If the account exists, a password reset link is on its way.');
    } catch (error) { setMessage(errorText(error)); }
    finally { setBusy(false); }
  }

  async function resetPassword(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (!backend) return;
    const password = String(new FormData(event.currentTarget).get('password') || '');
    setBusy(true); setMessage('');
    try {
      const { error } = await backend.auth.resetPassword({ token: resetToken, newPassword: password });
      if (error) throw error;
      setResetToken(''); history.replaceState(null, '', '/');
      setMessage('Password updated. Sign in with your new password.');
    } catch (error) { setMessage(errorText(error)); }
    finally { setBusy(false); }
  }

  async function signOut() {
    if (!backend) return;
    const { error } = await backend.auth.signOut();
    if (error) setMessage(errorText(error));
    setAccount(null); setAdmin(false); setProfiles([]); setDownloads([]);
  }

  async function openApp() {
    if (!backend || !account) return;
    setBusy(true); setMessage('');
    try {
      const random = new Uint8Array(32);
      crypto.getRandomValues(random);
      const code = [...random].map((value) => value.toString(16).padStart(2, '0')).join('');
      const hashBuffer = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(code));
      const codeHash = [...new Uint8Array(hashBuffer)].map((value) => value.toString(16).padStart(2, '0')).join('');
      const { error } = await backend.from('app_handoffs').insert({ code_hash: codeHash });
      if (error) throw error;
      location.href = `boomerang://auth/callback?code=${encodeURIComponent(code)}`;
      setMessage('Opening the Mac app… If it did not launch, install Boomerang first and try again.');
    } catch (error) { setMessage(errorText(error)); }
    finally { setBusy(false); }
  }

  async function downloadApp(file = artifact, eventName = 'macos-preview-0.1.4') {
    if (backend && account) {
      const { error } = await backend.from('download_events').insert({ artifact: eventName });
      if (error) setMessage(`Download logging failed: ${errorText(error)}`);
    }
    const link = document.createElement('a');
    link.href = `/downloads/${file}`;
    link.download = file;
    document.body.append(link); link.click(); link.remove();
  }

  return <>
    <header className="topbar" id="top">
      <Logo />
      <nav><a href="#how">How it works</a><a href="#privacy">Privacy</a><a href="#download">Download</a></nav>
      {account ? <div className="user-tools"><span>{account.user.email}</span><button className="quiet-button" onClick={() => void signOut()}>Sign out</button></div> : <a className="top-signin" href="#account">Sign in <span>↗</span></a>}
    </header>

    <main>
      <section className="hero">
        <div className="hero-copy">
          <div className="eyebrow"><span className="live-dot" /> MADE FOR MAC</div>
          <h1>Give your Mac<br /><em>a little momentum.</em></h1>
          <p>Boomerang sees what’s on your screen, listens when you ask, and helps move the work along. You stay in control at every step.</p>
          <div className="hero-actions"><a className="button button-dark" href="#account">Get started <span>↗</span></a><a className="text-link" href="#how">Explore Boomerang <span>↓</span></a></div>
          <div className="hero-meta"><span>⌘ macOS 14+</span><span>·</span><span>Open source</span><span>·</span><span>Bring your OpenAI API key</span></div>
        </div>
        <div className="hero-art" aria-label="Boomerang assistant interface preview">
          <div className="orbit orbit-a" /><div className="orbit orbit-b" />
          <div className="mini-window">
            <div className="window-top"><span /><span /><span /><i>boomerang</i><b>•••</b></div>
            <div className="window-body"><div className="window-label">YOUR DESKTOP, IN MOTION</div><div className="window-title">What can I help<br />you move forward?</div><div className="waveform">{Array.from({ length: 33 }, (_, i) => <i key={i} style={{ '--h': `${10 + ((i * 19 + 13) % 28)}px` } as CSSProperties} />)}</div><div className="prompt-pill"><span className="orange-pip" /> Listening for your next move <b>•••</b></div></div>
            <div className="window-shadow" />
          </div>
          <div className="floating-chip chip-one"><span>↗</span> screen-aware</div><div className="floating-chip chip-two"><span className="blue-spark">✳</span> your OpenAI key</div>
          <div className="boomerang-mark"><img src="/boomerang-icon.png" alt="" /></div>
        </div>
      </section>

      <section className="account-section" id="account">
        <div className="section-kicker">YOUR BOOMERANG ACCOUNT</div>
        <div className="account-grid">
          <div className="account-intro"><h2>One account.<br />Your own assistant.</h2><p>Sign in to connect your Mac, keep up with releases, and get the Boomerang app. No Google sign-in and no API key stored on this website.</p>
            <div className="account-points"><div><b>01</b><span>Email and password through AWS Amplify</span></div><div><b>02</b><span>One-time secure handoff to the Mac app</span></div><div><b>03</b><span>Your OpenAI key stays in your Mac Keychain</span></div></div>
          </div>
          <div className="auth-card">
            {resetToken ? <>
              <div className="card-eyebrow">ACCOUNT RECOVERY</div><h3>Choose a new password</h3>
              <form onSubmit={(event) => void resetPassword(event)}><label>New password<input name="password" type="password" minLength={12} autoComplete="new-password" required /></label><button className="button button-dark wide" disabled={busy}>Update password <span>↗</span></button></form>
            </> : account ? <>
              <div className="card-eyebrow">YOU’RE SIGNED IN</div><h3>Welcome back.</h3><p className="card-copy">{account.user.email}</p>
              <div className="signed-actions"><button className="button button-dark wide" disabled={busy} onClick={() => void openApp()}>Open Boomerang on Mac <span>↗</span></button><button className="button button-outline wide" onClick={() => void downloadApp()}>Download macOS preview <span>↓</span></button><button className="button button-outline wide" onClick={() => void downloadApp('Boomerang-Chrome-Companion.zip', 'chrome-companion-0.1.0')}>Get Chrome companion ZIP <span>↓</span></button></div>
              <div className="small-note">The app download is public. Sign-in records a download event for your account.</div>
            </> : <>
              <div className="card-eyebrow">WELCOME TO THE LOOP</div><h3>{mode === 'signin' ? 'Sign in to Boomerang' : 'Create your account'}</h3>
              {!isBackendConfigured ? <div className="setup-warning"><b>Amplify backend not connected yet.</b><span>Authentication turns on when the Amplify deployment supplies the backend URL and publishable key.</span></div> : null}
              <form onSubmit={(event) => void submitAuth(event)}>
                {mode === 'signup' && <label>Your name<input name="name" autoComplete="name" maxLength={80} required /></label>}
                <label>Email address<input name="email" type="email" autoComplete="email" required /></label>
                <label>Password<input name="password" type="password" minLength={mode === 'signup' ? 12 : 1} autoComplete={mode === 'signin' ? 'current-password' : 'new-password'} required /></label>
                <button className="button button-dark wide" disabled={busy || !isBackendConfigured}>{busy ? 'Please wait…' : mode === 'signin' ? 'Sign in' : 'Create account'} <span>↗</span></button>
              </form>
              <div className="auth-bottom"><button className="link-button" onClick={() => { setMode(mode === 'signin' ? 'signup' : 'signin'); setMessage(''); }}>{mode === 'signin' ? 'Create an account' : 'Already have an account? Sign in'}</button>{mode === 'signin' && <button className="link-button" disabled={!isBackendConfigured || busy} onClick={() => void forgotPassword()}>Forgot password?</button>}</div>
              <div className="auth-provider-note"><span>●</span> AWS Amplify · Email only</div>
            </>}
            {message && <div className="status-message" role="status">{message}</div>}
          </div>
        </div>
      </section>

      {admin && account && <AdminPanel profiles={profiles} downloads={downloads} />}

      <section className="feature-section" id="how">
        <div className="feature-heading"><div className="section-kicker">A NEW WAY TO GET THERE</div><h2>Starts with a thought.<br /><em>Goes wherever you do.</em></h2></div>
        <div className="feature-grid"><Feature number="01" title="A glance, when you need it" body="Boomerang can understand a screenshot during an active session, so you can ask about the work already on your screen." icon="◉" /><Feature number="02" title="Speak or type, get text back" body="Talk to Boomerang or use the compact bar for follow-ups. Replies stay on screen, and Function dictation inserts text at your cursor." icon="〰" /><Feature number="03" title="See what needs your attention" body="Animated marks point to visible controls when Boomerang needs you to take a step. Two Escape presses stop it and return you to the app." icon="↗" /></div>
      </section>

      <section className="privacy-section" id="privacy"><div className="privacy-symbol">✳</div><div><div className="section-kicker">YOUR SCREEN IS YOURS</div><h2>Private by default.<br /><em>Clear about what moves.</em></h2></div><div className="privacy-body"><p>Economy transcribes speech on your Mac and sends text and task screenshots to OpenAI. Live mode sends microphone audio when enabled and screen updates every 10 seconds. Replies are text-only. Your OpenAI API key stays in the Mac Keychain. The account website stores account profile and download-event data. It never receives screenshots, audio, prompts, tasks, or API keys.</p><a href="/privacy.html">Read the privacy details <span>↗</span></a></div></section>

      <section className="download-section" id="download"><div className="download-panel"><div className="download-icon"><img src="/boomerang-icon.png" alt="" /></div><div><div className="section-kicker">BOOMERANG FOR MAC</div><h2>Ready when you are.</h2><p>macOS 14 or later · Version {release} · Open-source developer preview</p></div><button className="button button-light" onClick={() => void downloadApp()}>Download for Mac <span>↓</span></button></div><p className="download-disclaimer">This preview is locally code-signed for development and is not notarized by Apple. macOS may block it on other Macs. A Developer ID signature and notarization are required for a frictionless public release. The Chrome companion ZIP is available after signing in, and is prepared for local loading and a later Chrome Web Store submission.</p></section>
    </main>

    <footer><Logo small /><span>Thoughtful computer use, on your terms.</span><div><a href="https://github.com/amarjitprasad8102/boomerang">GitHub</a><a href="/privacy.html">Privacy</a></div><small>© {new Date().getFullYear()} Boomerang</small></footer>
  </>;
}

function Feature({ number, title, body, icon }: { number: string; title: string; body: string; icon: string }) {
  return <article className="feature-card"><div className="feature-card-top"><span>{number}</span><b>{icon}</b></div><h3>{title}</h3><p>{body}</p></article>;
}

function AdminPanel({ profiles, downloads }: { profiles: Profile[]; downloads: Download[] }) {
  const recent = [...downloads].slice(0, 30);
  const byUser = new Map(profiles.map((profile) => [profile.id, profile]));
  return <section className="admin-section"><div className="admin-top"><div><div className="section-kicker">BOOMERANG ADMIN</div><h2>Usage overview</h2><p>Only account and release activity is collected here. Screen and microphone data never enters this dashboard.</p></div><span className="admin-badge">ADMIN ACCESS</span></div>
    <div className="admin-stats"><div><span>REGISTERED ACCOUNTS</span><b>{profiles.length}</b></div><div><span>RECORDED DOWNLOADS</span><b>{downloads.length}</b></div><div><span>RELEASE</span><b>{release}</b></div></div>
    <div className="admin-table-wrap"><h3>Accounts</h3><table><thead><tr><th>Name</th><th>Email</th><th>Created</th><th>Last seen</th></tr></thead><tbody>{profiles.map((profile) => <tr key={profile.id}><td>{profile.display_name || '—'}</td><td>{profile.email}</td><td>{formatDate(profile.created_at)}</td><td>{formatDate(profile.last_seen_at)}</td></tr>)}</tbody></table>{profiles.length === 0 && <p className="empty-state">No account profiles yet.</p>}</div>
    <div className="admin-table-wrap"><h3>Recent downloads</h3><table><thead><tr><th>Account</th><th>Artifact</th><th>Time</th></tr></thead><tbody>{recent.map((entry) => <tr key={entry.id}><td>{byUser.get(entry.owner_id)?.email || entry.owner_id}</td><td>{entry.artifact}</td><td>{formatDate(entry.created_at)}</td></tr>)}</tbody></table>{recent.length === 0 && <p className="empty-state">No download events yet.</p>}</div>
  </section>;
}

function formatDate(value?: string | null) { return value ? new Date(value).toLocaleString() : '—'; }

export default App;
