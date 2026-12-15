import { StrictMode, useCallback, useEffect, useState } from 'react';
import { createRoot } from 'react-dom/client';
import { DEMO, hasSession, loadSession, MerchantSession, openSampleMerchant, signOut, startDemoOnboarding } from './lib/api';
import { merchantHref, merchantPathname } from './lib/site-paths';
import { MerchantWorkspace } from './pages/MerchantWorkspace';
import { LandingPage } from './pages/LandingPage';
import { Onboarding } from './pages/Onboarding';
import { SignIn } from './pages/SignIn';
import { PrismJourney } from './components/PrismJourney';
import './styles.css';
import './prism.css';
import { Splash } from './components/Motion';

type State =
  | { kind: 'checking' }
  | { kind: 'public' }
  | { kind: 'out' }
  | { kind: 'unavailable' }
  | { kind: 'onboarding'; session: MerchantSession }
  | { kind: 'ready' };

/** Shown on every non-production deployment so test money is never mistaken for real money. */
const ENV_LABEL = import.meta.env.VITE_ENV_LABEL as string | undefined;

function App() {
  const [state, setState] = useState<State>({ kind: 'checking' });
  const [path, setPath] = useState(merchantPathname);
  const [sessionRevision, setSessionRevision] = useState(0);

  const navigate = useCallback((next: string, replace = false) => {
    if (replace) window.history.replaceState({}, '', merchantHref(next));
    else window.history.pushState({}, '', merchantHref(next));
    setPath(next);
  }, []);

  useEffect(() => {
    if (path !== '/workspace' && path !== '/login' && path !== '/register') {
      setState({ kind: 'public' });
      return;
    }
    let active = true;
    async function resolveRoute() {
      try {
        const signedIn = await hasSession();
        if (!active) return;
        if (!signedIn) {
          if (path === '/workspace') navigate('/login', true);
          setState({ kind: 'out' });
          return;
        }
        if (path !== '/workspace') {
          navigate('/workspace', true);
          return;
        }
        const session = await loadSession();
        if (active) setState(session.profileComplete && session.businesses.length ? { kind: 'ready' } : { kind: 'onboarding', session });
      } catch {
        if (active) setState({ kind: 'unavailable' });
      }
    }
    void resolveRoute();
    return () => { active = false; };
  }, [navigate, path, sessionRevision]);

  useEffect(() => {
    const onPopState = () => setPath(merchantPathname());
    window.addEventListener('popstate', onPopState);
    return () => window.removeEventListener('popstate', onPopState);
  }, []);

  const out = useCallback(async () => {
    setState({ kind: 'checking' });
    await signOut();
    navigate(DEMO ? '/' : '/login', true);
  }, [navigate]);

  const signedIn = useCallback(() => {
    setState({ kind: 'checking' });
    navigate('/workspace', true);
  }, [navigate]);

  const registering = path === '/register';

  return (
    <>
      {ENV_LABEL && !DEMO && (
        <div className="env-banner prism-env" role="note">
          <b>{ENV_LABEL}</b> · Test environment. Payments here use simulated mobile money and move no real funds.
        </div>
      )}
      {DEMO && (
        <div className="env-banner prism-env">
          <b>Business demo</b> · Use sample details. Payments are simulated.
        </div>
      )}
      {state.kind === 'checking' && <Splash />}
      {state.kind === 'unavailable' && <PrismJourney title="Your Business account" detail="Check your connection, then try opening your workspace again.">
        <section>
          <h1>Business workspace is temporarily unavailable</h1>
          <p className="form-error" role="alert">We could not check your account. Please try again.</p>
          <button className="btn prism-primary" onClick={() => setSessionRevision(value => value + 1)}>Try again</button>
        </section>
      </PrismJourney>}
      {state.kind === 'public' && <LandingPage />}
      {state.kind === 'out' && (DEMO ? (
        <PrismJourney
          title={registering ? 'Set up a merchant account.' : 'Your business payments, in view.'}
          detail={registering ? 'Follow the same steps as a new merchant, from business details to submitting verification.' : 'Open a sample dashboard to explore payments, transactions and verification.'}
        >
            <div className="prism-entrance">
              <h1>{registering ? 'Create a sample business account' : 'Sign in to the Business demo'}</h1>
              <p className="auth-sub">{registering ? 'Try merchant onboarding with fictional business details.' : 'Explore payments, reporting and settings as an existing sample merchant.'}</p>
              <div className="form-actions">
                <button className="btn prism-primary" onClick={() => {
                  if (registering) startDemoOnboarding();
                  else openSampleMerchant();
                  signedIn();
                }}>{registering ? 'Start sample registration' : 'Open sample dashboard'}</button>
              </div>
            </div>
        </PrismJourney>
      ) : <SignIn key={path} initialMode={registering ? 'sign-up' : 'sign-in'} onSignedIn={signedIn} />)}
      {state.kind === 'onboarding' && <Onboarding session={state.session} onDone={() => setSessionRevision(value => value + 1)} onSignOut={out} />}
      {state.kind === 'ready' && <MerchantWorkspace onSignOut={out} />}
    </>
  );
}

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <App />
  </StrictMode>,
);
