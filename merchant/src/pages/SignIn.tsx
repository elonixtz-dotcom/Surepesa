import { FormEvent, useState } from 'react';
import { signIn, signUp } from '../lib/api';
import { PrismJourney } from '../components/PrismJourney';

type Mode = 'sign-in' | 'sign-up';

/** Sign in, or create a merchant account. Neon Auth holds the credentials; SurePesa never sees the password at rest. */
export function SignIn({ onSignedIn, initialMode = 'sign-in' }: { onSignedIn: () => void; initialMode?: Mode }) {
  const [mode, setMode] = useState<Mode>(initialMode);
  const [name, setName] = useState('');
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [showPassword, setShowPassword] = useState(false);
  const [authorised, setAuthorised] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [verifySent, setVerifySent] = useState(false);

  const signingUp = mode === 'sign-up';
  const passwordOk = password.length >= 8;
  const canSubmit = email.includes('@') && password.length > 0 && (!signingUp || (name.trim().length >= 2 && passwordOk && authorised));

  function switchTo(next: Mode) {
    setMode(next);
    setError(null);
  }

  async function submit(e: FormEvent) {
    e.preventDefault();
    if (!canSubmit) return;
    setBusy(true);
    setError(null);
    try {
      if (signingUp) {
        const result = await signUp(name.trim(), email.trim(), password);
        if (result === 'verify-email') {
          setVerifySent(true);
          return;
        }
      } else {
        await signIn(email.trim(), password);
      }
      onSignedIn();
    } catch (err) {
      setError(err instanceof Error ? err.message : 'Something went wrong. Please try again.');
    } finally {
      setBusy(false);
    }
  }

  return (
    <PrismJourney
      title={signingUp ? 'Set up your merchant account.' : 'Your business payments, in view.'}
      detail={signingUp ? 'Start with your email. Next you’ll add your business details and submit the supporting document for review.' : 'Sign in to see payments, verification status and reports for your business.'}
    >
      <div className="auth-form prism-entrance">
          {verifySent ? (
            <div className="notice-block" role="status">
              <h1>Confirm your email</h1>
              <p>
                We sent a confirmation link to <b>{email}</b>. Open it to activate your account, then sign in here.
              </p>
              <button className="btn" onClick={() => { setVerifySent(false); switchTo('sign-in'); }}>Back to sign in</button>
            </div>
          ) : (
            <>
              <h1>{signingUp ? 'Create your business account' : 'Sign in to SurePesa for Business'}</h1>
              <p className="auth-sub">
                {signingUp ? 'It takes a few minutes. You will need your BRELA number or TIN.' : 'Use the email and password you registered with.'}
              </p>

              <form onSubmit={submit} noValidate>
                {signingUp && (
                  <div className="field">
                    <label htmlFor="name">Full name</label>
                    <input id="name" className="text-input" autoComplete="name" value={name} onChange={(e) => setName(e.target.value)} placeholder="As on your national ID" />
                  </div>
                )}
                <div className="field">
                  <label htmlFor="email">Work email</label>
                  <input id="email" className="text-input" type="email" autoComplete="email" inputMode="email" value={email} onChange={(e) => setEmail(e.target.value)} />
                </div>
                <div className="field">
                  <label htmlFor="password">Password</label>
                  <div className="password-wrap">
                    <input
                      id="password"
                      className="text-input"
                      type={showPassword ? 'text' : 'password'}
                      autoComplete={signingUp ? 'new-password' : 'current-password'}
                      value={password}
                      onChange={(e) => setPassword(e.target.value)}
                      aria-describedby={signingUp ? 'pw-rule' : undefined}
                    />
                    <button type="button" className="reveal" onClick={() => setShowPassword((v) => !v)} aria-label={showPassword ? 'Hide password' : 'Show password'}>
                      {showPassword ? 'Hide' : 'Show'}
                    </button>
                  </div>
                  {signingUp && (
                    <span id="pw-rule" className={`hint ${password && !passwordOk ? 'bad' : ''}`}>
                      At least 8 characters. Do not reuse your mobile money PIN.
                    </span>
                  )}
                </div>

                {signingUp && (
                  <label className="check">
                    <input type="checkbox" checked={authorised} onChange={(e) => setAuthorised(e.target.checked)} />
                    <span>I am authorised to open an account for this business, and the details I provide are accurate.</span>
                  </label>
                )}

                {error && <p className="form-error" role="alert">{error}</p>}

                <button className="btn prism-primary block" disabled={busy || !canSubmit}>
                  {busy ? (signingUp ? 'Creating account…' : 'Signing in…') : signingUp ? 'Create account' : 'Sign in'}
                </button>
              </form>

              <div className="prism-account-switch">
                <span>{signingUp ? 'Already have an account?' : 'New to SurePesa for Business?'}</span>
                <button className="text-action" type="button" disabled={busy} onClick={() => switchTo(signingUp ? 'sign-in' : 'sign-up')}>
                  {signingUp ? 'Go to sign in' : 'Create a business account'}
                </button>
              </div>
              <p className="security-note">
                SurePesa staff will never ask for your password or PIN by phone, SMS or email.
              </p>
            </>
          )}
      </div>
    </PrismJourney>
  );
}
