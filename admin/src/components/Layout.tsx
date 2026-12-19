import { useEffect, useState } from 'react';
import { NavLink, Outlet, useLocation } from 'react-router-dom';
import { api, Page, Permission } from '../lib/api';
import { useAuth } from '../lib/auth';
import { initials } from '../lib/format';
import { CommandPalette } from './CommandPalette';
import { SurePesaMark } from './SurePesaMark';

interface NavItem {
  to: string;
  label: string;
  icon: string;
  permission: Permission;
  countKey?: 'approvals' | 'kyc' | 'myCases' | 'rails' | 'reactivations';
}

const CONTROL: NavItem[] = [
  { to: '/overview', label: 'Overview', icon: '◧', permission: 'overview:view' },
  { to: '/reports', label: 'Reports', icon: '▥', permission: 'reports:view' },
  { to: '/kyc', label: 'KYC review', icon: '◎', permission: 'kyc:review', countKey: 'kyc' },
  { to: '/kyc/reports', label: 'KYC reports', icon: '▤', permission: 'kyc:review' },
  { to: '/reactivations', label: 'Reactivations', icon: '↺', permission: 'customers:status', countKey: 'reactivations' },
  { to: '/system', label: 'System health', icon: '♡', permission: 'system:view' },
  { to: '/audit', label: 'Audit log', icon: '☰', permission: 'audit:view' },
];

const SERVICE: NavItem[] = [
  { to: '/desk', label: 'Service desk', icon: '☎', permission: 'cases:manage' },
  { to: '/customers', label: 'Customers', icon: '☺', permission: 'customers:view' },
  { to: '/merchants', label: 'Merchants', icon: '▦', permission: 'customers:view' },
  { to: '/diner', label: 'Restaurants', icon: '◫', permission: 'customers:view' },
  { to: '/cases', label: 'Cases', icon: '▤', permission: 'cases:view', countKey: 'myCases' },
];

const MONEY: NavItem[] = [
  { to: '/transactions', label: 'Transactions', icon: '⇄', permission: 'transactions:view' },
  { to: '/approvals', label: 'Approvals', icon: '✓', permission: 'approvals:request', countKey: 'approvals' },
  { to: '/rails', label: 'Unsettled rails', icon: '⧗', permission: 'rails:manage', countKey: 'rails' },
  { to: '/fees', label: 'Fees', icon: '%', permission: 'fees:view' },
];

export function Layout() {
  const { staff, can, signOut } = useAuth();
  const location = useLocation();
  const [counts, setCounts] = useState<Record<string, number>>({});

  const [palette, setPalette] = useState(false);
  const [refreshedAt, setRefreshedAt] = useState<Date | null>(null);

  // Ctrl/⌘ K opens the command palette from anywhere.
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'k') {
        e.preventDefault();
        setPalette((p) => !p);
      }
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, []);

  // The page header gets a hairline once content scrolls under it.
  useEffect(() => {
    const onScroll = () => document.body.classList.toggle('scrolled', window.scrollY > 4);
    onScroll();
    window.addEventListener('scroll', onScroll, { passive: true });
    return () => window.removeEventListener('scroll', onScroll);
  }, []);

  // Queue badges refresh on navigation and every 45 seconds while the tab is visible,
  // so new KYC cases, approvals and escalations show up without a reload.
  const [tick, setTick] = useState(0);
  useEffect(() => {
    const id = setInterval(() => {
      if (document.visibilityState === 'visible') setTick((t) => t + 1);
    }, 45_000);
    const onVisible = () => document.visibilityState === 'visible' && setTick((t) => t + 1);
    document.addEventListener('visibilitychange', onVisible);
    return () => {
      clearInterval(id);
      document.removeEventListener('visibilitychange', onVisible);
    };
  }, []);

  useEffect(() => {
    const load = async () => {
      const next: Record<string, number> = {};
      await Promise.all([
        can('approvals:decide') &&
          api<Page<unknown>>('/approvals?status=PENDING&pageSize=5').then((r) => (next.approvals = r.total)),
        can('kyc:review') && api<Page<unknown>>('/kyc?status=PENDING&pageSize=5').then((r) => (next.kyc = r.total)),
        can('customers:status') && api<Page<unknown>>('/reactivations?status=PENDING&pageSize=5').then((r) => (next.reactivations = r.total)),
        // Only escalated ones: those need a person; the rest are still being re-checked automatically.
        can('rails:manage') &&
          api<{ escalated: number }>('/rails/open?escalated=true&pageSize=5').then((r) => (next.rails = r.escalated)),
        can('cases:manage') && api<Page<unknown>>('/cases?mine=1&open=1&pageSize=5').then((r) => (next.myCases = r.total)),
      ]).catch(() => undefined);
      setCounts(next);
      setRefreshedAt(new Date());
    };
    void load();
  }, [location.pathname, can, tick]);

  const section = (title: string, items: NavItem[]) => {
    const visible = items.filter((i) => can(i.permission));
    if (!visible.length) return null;
    return (
      <>
        <div className="nav-section">{title}</div>
        {visible.map((i) => (
          <NavLink key={i.to} to={i.to} end={i.to === '/kyc'} className={({ isActive }) => `nav-link${isActive ? ' active' : ''}`}>
            <span aria-hidden="true" style={{ width: 18, textAlign: 'center' }}>{i.icon}</span>
            {i.label}
            {i.countKey && counts[i.countKey] ? <span className="count">{counts[i.countKey]}</span> : null}
          </NavLink>
        ))}
      </>
    );
  };

  return (
    <div className="shell">
      <aside className="sidebar">
        <div className="logo">
          <SurePesaMark className="logo-mark" />
          <div>
            <span className="logo-sure">Sure</span><span className="logo-pesa">Pesa</span>
            <small>Back Office</small>
          </div>
        </div>
        <button className="palette-trigger" onClick={() => setPalette(true)} aria-label="Open command palette">
          <span aria-hidden="true">⌕</span> Search… <kbd>Ctrl K</kbd>
        </button>
        {section('System control', CONTROL)}
        {section('Customer service', SERVICE)}
        {section('Payments', MONEY)}
        <div className="sidebar-footer">
          <div className="avatar">{initials(staff!.fullName)}</div>
          <div style={{ minWidth: 0, flex: 1 }}>
            <div style={{ fontWeight: 700, overflow: 'hidden', textOverflow: 'ellipsis', whiteSpace: 'nowrap' }}>{staff!.fullName}</div>
            <div className="muted" style={{ fontSize: 12, display: 'flex', alignItems: 'center', gap: 6 }} title={refreshedAt ? `Queues refreshed ${refreshedAt.toLocaleTimeString()}` : undefined}>
              <span className="live-dot" aria-hidden="true" /> {staff!.roleLabel} · live
            </div>
          </div>
          <button className="btn sm" onClick={signOut} title="Sign out" aria-label="Sign out">⏻</button>
        </div>
      </aside>
      <main className="main">
        <div className="page" key={location.pathname}>
          <Outlet />
        </div>
      </main>
      <CommandPalette targets={[...CONTROL, ...SERVICE, ...MONEY]} open={palette} onClose={() => setPalette(false)} />
    </div>
  );
}
