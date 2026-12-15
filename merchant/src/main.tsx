import { StrictMode, useCallback, useEffect, useState } from 'react';
import { createRoot } from 'react-dom/client';
import { DEMO, hasSession, loadSession, MerchantSession, signOut, startDemoOnboarding } from './lib/api';
import { MerchantWorkspace } from './pages/MerchantWorkspace';
import { LandingPage } from './pages/LandingPage';
import { Onboarding } from './pages/Onboarding';
import { SignIn } from './pages/SignIn';
import './styles.css';
import './horizon.css';
import { Splash } from './components/Motion';

type State =
  | { kind: 'checking' }
  | { kind: 'public' }
  | { kind: 'out' }
  | { kind: 'onboarding'; session: MerchantSession }
  | { kind: 'ready' };

/** Shown on every non-production deployment so test money is never mistaken for real money. */
const ENV_LABEL = import.meta.env.VITE_ENV_LABEL as string | undefined;

function App() {
  const [state, setState] = useState<State>({ kind: 'checking' });
  const [path, setPath] = useState(window.location.pathname);

  const navigate = useCallback((next: string, replace = false) => {
    if (replace) window.history.replaceState({}, '', next);
    else window.history.pushState({}, '', next);
    setPath(window.location.pathname);
  }, []);

  const route = useCallback(async () => {
    try {
      if (!(await hasSession())) {
        if (path === '/workspace') {
          window.history.replaceState({}, '', '/login');
          setPath('/login');
          setState({ kind: 'out' });
          return;
        }
        setState(path === '/login' || path === '/register' ? { kind: 'out' } : { kind: 'public' });
        return;
      }
      const session = await loadSession();
      setState(session.profileComplete && session.businesses.length ? { kind: 'ready' } : { kind: 'onboarding', session });
    } catch {
      setState(path === '/login' || path === '/register' ? { kind: 'out' } : { kind: 'public' });
    }
  }, [path]);

  useEffect(() => {
    void route();
  }, [route]);

  useEffect(() => {
    const onPopState = () => setPath(window.location.pathname);
    window.addEventListener('popstate', onPopState);
    return () => window.removeEventListener('popstate', onPopState);
  }, []);

  const out = useCallback(() => {
    void signOut();
    if (DEMO) {
      void route();
      return;
    }
    navigate('/login');
    setState({ kind: 'out' });
  }, [navigate, route]);

  const signedIn = useCallback(() => {
    navigate('/workspace', true);
    void route();
  }, [navigate, route]);

  return (
    <>
      {ENV_LABEL && !DEMO && (
        <div className="env-banner" role="note">
          <b>{ENV_LABEL}</b> · Test environment. Payments here use simulated mobile money and move no real funds.
        </div>
      )}
      {DEMO && (
        <div className="env-banner">
          <b>Business demo</b> · Use sample details. Payments are simulated.
          {state.kind === 'ready' && (
            <button type="button" className="btn sm" onClick={() => setState({ kind: 'onboarding', session: startDemoOnboarding() })}>
              Try merchant onboarding
            </button>
          )}
        </div>
      )}
      {state.kind === 'checking' && <Splash />}
      {state.kind === 'public' && <LandingPage />}
      {state.kind === 'out' && <SignIn initialMode={path === '/register' ? 'sign-up' : 'sign-in'} onSignedIn={signedIn} />}
      {state.kind === 'onboarding' && <Onboarding session={state.session} onDone={() => void route()} onSignOut={out} />}
      {state.kind === 'ready' && <MerchantWorkspace onSignOut={out} />}
    </>
  );
}

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <App />
  </StrictMode>,
);
