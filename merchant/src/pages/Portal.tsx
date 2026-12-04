import { ReactNode, useCallback, useEffect, useState } from 'react';
import { Brand } from '../components/Brand';
import { business, BusinessAccess } from '../lib/business';
import { titleCase } from '../lib/format';
import { Dashboard } from './Dashboard';
import { Developers } from './business/Developers';
import { Links } from './business/Links';
import { Payments } from './business/Payments';
import { Pos } from './business/Pos';
import { Reports } from './business/Reports';
import { Team } from './business/Team';

type Section = 'overview' | 'payments' | 'links' | 'pos' | 'team' | 'developers' | 'reports';

interface NavItem {
  key: Section;
  label: string;
  icon: ReactNode;
  allowed: (p: BusinessAccess['permissions']) => boolean;
}

const I = (d: string) => (
  <svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round" aria-hidden>
    <path d={d} />
  </svg>
);

const NAV: NavItem[] = [
  { key: 'overview', label: 'Overview', icon: I('M3 12l9-8 9 8M5 10v10h5v-6h4v6h5V10'), allowed: (p) => p.manageBusiness }, // /v1/merchant/overview is owner-only
  { key: 'payments', label: 'Payment requests', icon: I('M4 6h16v12H4zM4 10h16M8 15h3'), allowed: (p) => p.acceptPayments },
  { key: 'links', label: 'Payment links', icon: I('M10 14a4 4 0 0 0 5.7 0l3-3a4 4 0 0 0-5.7-5.7l-1 1M14 10a4 4 0 0 0-5.7 0l-3 3a4 4 0 0 0 5.7 5.7l1-1'), allowed: (p) => p.acceptPayments },
  { key: 'pos', label: 'Outlets & POS', icon: I('M6 3h12v18H6zM9 7h6M9 11h6M9 15h2'), allowed: (p) => p.acceptPayments },
  { key: 'team', label: 'Team', icon: I('M16 19v-1a4 4 0 0 0-8 0v1M12 11a3 3 0 1 0 0-6 3 3 0 0 0 0 6M20 19v-1a3 3 0 0 0-3-3M17 5a3 3 0 0 1 0 6'), allowed: (p) => p.manageBusiness },
  { key: 'reports', label: 'Reports', icon: I('M5 20V10M12 20V4M19 20v-7'), allowed: (p) => p.viewFinance },
  { key: 'developers', label: 'Developers', icon: I('M8 8l-4 4 4 4M16 8l4 4-4 4M13.5 5l-3 14'), allowed: (p) => p.manageIntegrations },
];

const fromHash = (): Section | null => {
  const k = location.hash.replace('#', '') as Section;
  return NAV.some((n) => n.key === k) ? k : null;
};

/**
 * The merchant portal (MVP V2): a side rail of sections, each shown only to roles that can use it.
 * The server still checks the role on every request; the rail just keeps the screen honest.
 */
export function Portal({ onSignOut }: { onSignOut: () => void }) {
  const [access, setAccess] = useState<BusinessAccess | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [section, setSection] = useState<Section>(fromHash() ?? 'overview');
  const [menuOpen, setMenuOpen] = useState(false);

  const load = useCallback(async () => {
    try {
      const ws = (await business.workspaces()).find((w) => w.kind === 'BUSINESS');
      if (!ws) throw new Error('No business is linked to this account yet.');
      setAccess(await business.access(ws.id));
      setError(null);
    } catch (e) {
      if ((e as { status?: number })?.status === 401) return onSignOut();
      setError(e instanceof Error ? e.message : 'Could not open your business');
    }
  }, [onSignOut]);
  useEffect(() => void load(), [load]);

  useEffect(() => {
    const onHash = () => {
      const s = fromHash();
      if (s) setSection(s);
    };
    window.addEventListener('hashchange', onHash);
    return () => window.removeEventListener('hashchange', onHash);
  }, []);

  const items = access ? NAV.filter((n) => n.allowed(access.permissions)) : [];
  const current = items.some((n) => n.key === section) ? section : items[0]?.key;

  const go = (s: Section) => {
    setSection(s);
    setMenuOpen(false);
    history.replaceState(null, '', `#${s}`);
    window.scrollTo({ top: 0 });
  };

  if (error) {
    return (
      <div className="shell">
        <header className="topbar"><Brand /></header>
        <div className="card empty enter">
          <h3>We couldn't open your business</h3>
          <p>{error}</p>
          <button className="btn" onClick={() => void load()}>Try again</button>
        </div>
      </div>
    );
  }

  const id = access?.business.id ?? '';
  const p = access?.permissions;
  return (
    <div className="portal">
      <aside className={`rail${menuOpen ? ' open' : ''}`} aria-label="Sections">
        <div className="rail-brand"><Brand /></div>
        {access && (
          <div className="rail-biz">
            <b>{access.business.tradingName}</b>
            <span>
              Till <code>{access.business.merchantCode}</code> · {titleCase(access.role)}
            </span>
          </div>
        )}
        <nav>
          {items.map((n) => (
            <button key={n.key} className={`rail-item${current === n.key ? ' on' : ''}`} aria-current={current === n.key ? 'page' : undefined} onClick={() => go(n.key)}>
              {n.icon}
              <span>{n.label}</span>
            </button>
          ))}
        </nav>
        <div className="spacer" />
        <div className="rail-foot">
          <span className="pill warn">Sandbox</span>
          <button className="btn ghost sm" onClick={onSignOut}>Sign out</button>
        </div>
      </aside>
      {menuOpen && <div className="rail-scrim" onClick={() => setMenuOpen(false)} />}

      <main className="portal-main">
        <div className="portal-mobilebar">
          <button className="btn ghost sm" aria-label="Open menu" aria-expanded={menuOpen} onClick={() => setMenuOpen(true)}>
            {I('M4 7h16M4 12h16M4 17h16')}
          </button>
          <Brand />
        </div>
        {!access || !p ? (
          <div className="skeleton" style={{ height: 220, marginTop: 24 }} />
        ) : (
          <div key={current} className="section-fade">
            {current === 'overview' && <Dashboard embedded businessId={id} onSignOut={onSignOut} />}
            {current === 'payments' && <Payments businessId={id} onSignedOut={onSignOut} />}
            {current === 'links' && <Links businessId={id} canCreate={p.viewFinance} onSignedOut={onSignOut} />}
            {current === 'pos' && <Pos businessId={id} canManage={p.manageBusiness} onSignedOut={onSignOut} />}
            {current === 'team' && <Team businessId={id} onSignedOut={onSignOut} />}
            {current === 'reports' && <Reports businessId={id} onSignedOut={onSignOut} />}
            {current === 'developers' && <Developers businessId={id} onSignedOut={onSignOut} />}
            {!current && <div className="card empty"><h3>Nothing to show for your role</h3><p>Ask the business owner to change your access.</p></div>}
          </div>
        )}
      </main>
    </div>
  );
}
