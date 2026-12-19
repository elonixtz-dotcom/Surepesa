import { useCallback, useEffect, useLayoutEffect, useRef, useState } from 'react';
import type { FormEvent, ReactNode } from 'react';
import { QRCodeSVG } from 'qrcode.react';
import { Brand } from '../components/Brand';
import { LiveStatus } from '../components/LiveStatus';
import { PaymentProviderMark, PaymentSourceBadge, providerCatalog, resolvePaymentProvider } from '../components/PaymentProviderMark';
import { useLiveResource } from '../lib/useLiveResource';
import { Dashboard } from './Dashboard';
import { BusinessVerification } from './BusinessVerification';
import { DinerPage } from './Diner';
import {
  ApiError,
  createMerchantApiKey, createMerchantPaymentLink, createOutlet, createPosDevice, createPosCharge, createPosPairing, revokePosPairing, MerchantPosPairing,
  createPaymentIntent, createPaymentRequest, createMerchantWebhook, deactivatePaymentLink, disableMerchantWebhook, inviteTeamMember, loadStaticMerchantQr, loadMerchantBusinessAccess, downloadMerchantTransactionsCsv, loadPaymentIntent, loadMerchantActivity, loadMerchantReconciliation,
  loadMerchantApiKeys, loadMerchantSettlements, loadMerchantPaymentSources, loadMerchantWebhooks, loadOutlets,
  loadPaymentIntents, loadPaymentLinks, loadTeam, loadSession, MerchantApiKey, MerchantIntent,
  MerchantOutlet, MerchantPaymentLink, MerchantPosDevice, MerchantTeamMember,
  MerchantWebhook, MerchantBusinessAccess, revokeMerchantApiKey, setPosDeviceStatus, cancelPaymentIntent, removeTeamMember, MerchantPosCharge, MerchantReconciliation,
} from '../lib/api';

type Page = 'home' | 'diner' | 'payments' | 'activity' | 'reconciliation' | 'qr' | 'links' | 'outlets' | 'pos' | 'team' | 'reports' | 'developers' | 'invoices' | 'methods' | 'settings';
const nav: { id: Page; label: string; icon: string; group: string; enterprise?: boolean }[] = [
  { id: 'home', label: 'Overview', icon: '⌂', group: 'WORKSPACE' },
  { id: 'payments', label: 'Payments', icon: '↔', group: 'WORKSPACE' },
  { id: 'activity', label: 'Daily activity', icon: '◷', group: 'WORKSPACE' },
  { id: 'qr', label: 'QR payments', icon: '▦', group: 'ACCEPT PAYMENTS' },
  { id: 'links', label: 'Payment links', icon: '↗', group: 'ACCEPT PAYMENTS' },
  { id: 'diner', label: 'Restaurant orders', icon: '◎', group: 'ACCEPT PAYMENTS' },
  { id: 'invoices', label: 'Invoices', icon: '▤', group: 'ACCEPT PAYMENTS' },
  { id: 'outlets', label: 'Outlets', icon: '⌖', group: 'BUSINESS OPERATIONS', enterprise: true },
  { id: 'pos', label: 'POS devices', icon: '▣', group: 'BUSINESS OPERATIONS', enterprise: true },
  { id: 'team', label: 'Team & access', icon: '♙', group: 'BUSINESS OPERATIONS', enterprise: true },
  { id: 'reports', label: 'Reports', icon: '▥', group: 'INSIGHTS' },
  { id: 'reconciliation', label: 'Reconciliation', icon: '≋', group: 'INSIGHTS' },
  { id: 'methods', label: 'Payment methods', icon: '◈', group: 'SETTINGS' },
  { id: 'developers', label: 'Developers', icon: '</>', group: 'SETTINGS', enterprise: true },
  { id: 'settings', label: 'Business settings', icon: '⚙', group: 'SETTINGS' },
];
const money = (v: string | null | undefined) => v == null ? 'Variable amount' : `TZS ${Number(v).toLocaleString('en-US')}`;
const date = (v: string) => new Date(v).toLocaleString('en-GB', { dateStyle: 'medium', timeStyle: 'short' });
const channelLabel = (channel: string) => ({ POS: 'POS', API: 'API', DASHBOARD: 'Dashboard', PAYMENT_LINK: 'Payment link', DINER: 'Restaurant', DIRECT: 'Direct' } as Record<string, string>)[channel] ?? channel;
const statusClass = (v: string) => ['SUCCEEDED','ACTIVE'].includes(v) ? 'pill good' : ['FAILED','RETIRED','SUSPENDED','EXPIRED','CANCELLED'].includes(v) ? 'pill bad' : 'pill warn';

export function MerchantWorkspace({ onSignOut }: { onSignOut: () => void }) {
  const [page, setPage] = useState<Page>('home');
  const [mode, setMode] = useState<'standard' | 'enterprise'>('standard');
  const [businessId, setBusinessId] = useState('');
  const [businesses, setBusinesses] = useState<{id:string;tradingName:string;merchantCode:string;role?:string}[]>([]);
  const [businessName, setBusinessName] = useState('Your business');
  const [merchantCode, setMerchantCode] = useState('');
  const [access, setAccess] = useState<MerchantBusinessAccess | null>(null);
  const [owner, setOwner] = useState('Merchant');
  const [error, setError] = useState('');
  const [sessionLoading, setSessionLoading] = useState(true);
  const [sessionRetry, setSessionRetry] = useState(0);
  const [accessLoading, setAccessLoading] = useState(false);
  const [accessRetry, setAccessRetry] = useState(0);
  const [mobileNav, setMobileNav] = useState(false);
  const [showUpgrade, setShowUpgrade] = useState(false);

  useEffect(() => {
    let active = true;
    setSessionLoading(true);
    setError('');
    setBusinessId('');
    setBusinesses([]);
    setAccess(null);
    setAccessLoading(false);
    loadSession()
      .then(session => {
        if (!active) return;
        setOwner(session.name || 'Merchant');
        setBusinesses(session.businesses);
        const first = session.businesses[0];
        if (!first) {
          setError('No business workspace is available for this account.');
          return;
        }
        setAccessLoading(true);
        setBusinessId(first.id);
      })
      .catch(e => {
        if (active) setError(e instanceof Error ? e.message : 'Could not load business workspace');
      })
      .finally(() => {
        if (active) setSessionLoading(false);
      });
    return () => { active = false; };
  }, [sessionRetry]);

  useEffect(() => {
    if (!businessId) {
      setAccess(null);
      setAccessLoading(false);
      return;
    }
    let active = true;
    setAccess(null);
    setAccessLoading(true);
    setBusinessName('Your business');
    setMerchantCode('');
    setError('');
    loadMerchantBusinessAccess(businessId)
      .then(result => {
        if (!active) return;
        if (result.business.id !== businessId) {
          throw new Error('The selected business workspace could not be verified.');
        }
        setAccess(result);
        setBusinessName(result.business.tradingName);
        setMerchantCode(result.business.merchantCode);
      })
      .catch(e => {
        if (active) {
          setAccess(null);
          setError(e instanceof Error ? e.message : 'Could not load business permissions');
        }
      })
      .finally(() => {
        if (active) setAccessLoading(false);
      });
    return () => { active = false; };
  }, [businessId, accessRetry]);

  const canManage = access?.permissions.manageBusiness ?? false;
  const canFinance = access?.permissions.viewFinance ?? false;
  const canIntegrate = access?.permissions.manageIntegrations ?? false;
  const visibleNav = nav.filter(n => {
    if (!access) return false;
    if (mode === 'standard' && n.enterprise) return false;
    if (n.id === 'activity' && !access.permissions.acceptPayments) return false;
    if (n.id === 'reconciliation' && !access.permissions.viewFinance) return false;
    if (n.id === 'team' || n.id === 'outlets' || n.id === 'pos') return canManage;
    if (n.id === 'reports' || n.id === 'reconciliation') return canFinance;
    if (n.id === 'developers') return canIntegrate;
    if (n.id === 'settings' || n.id === 'methods') return canManage;
    if (n.id === 'payments' || n.id === 'qr' || n.id === 'links' || n.id === 'diner' || n.id === 'activity') return access.permissions.acceptPayments;
    return true;
  });
  const groups = [...new Set(visibleNav.map(n => n.group))];

  // Sliding highlight behind the active navigation item (moved with transform only).
  const navRef = useRef<HTMLElement>(null);
  const [indicator, setIndicator] = useState<{ y: number; h: number; instant: boolean } | null>(null);
  const navKey = visibleNav.map(n => n.id).join(',');
  useLayoutEffect(() => {
    const nav = navRef.current;
    if (!nav) return;
    const measure = () => {
      const active = nav.querySelector<HTMLElement>('button.active');
      setIndicator(prev => active ? { y: active.offsetTop, h: active.offsetHeight, instant: prev === null } : null);
    };
    measure();
    const ro = new ResizeObserver(measure);
    ro.observe(nav);
    return () => ro.disconnect();
  }, [page, navKey]);

  return <div className="merchant-workspace">
    <aside className={`merchant-sidebar ${mobileNav ? 'open' : ''}`}>
      <div className="merchant-brand"><Brand /><button className="sidebar-close" onClick={() => setMobileNav(false)}>×</button></div>
      <div className="workspace-switch">
        <span className="eyebrow">BUSINESS WORKSPACE</span>
        <div className="workspace-switch-row">
          <span className="switch-thumb" aria-hidden="true" style={{ transform: mode === 'enterprise' ? 'translateX(calc(100% + 4px))' : 'none' }} />
          <button className={mode === 'standard' ? 'selected' : ''} onClick={() => { setMode('standard'); setPage('home'); }}>Standard</button>
          <button className={mode === 'enterprise' ? 'selected' : ''} onClick={() => { setShowUpgrade(true); }}>Enterprise</button>
        </div>
        <small>{mode === 'standard' ? 'Essential tools for your business' : 'Advanced business operations'}</small>
      </div>
      <nav className="merchant-nav" ref={navRef}>
        {indicator && <span className={`nav-indicator${indicator.instant ? ' instant' : ''}`} aria-hidden="true" style={{ transform: `translateY(${indicator.y}px)`, height: indicator.h }} />}
        {groups.map(group => <div className="nav-group" key={group}>
          <div className="nav-label">{group}</div>
          {visibleNav.filter(n => n.group === group).map(n => <button key={n.id} className={page === n.id ? 'active' : ''} onClick={() => { setPage(n.id); setMobileNav(false); }}>
            <span className="nav-icon">{n.icon}</span>{n.label}
          </button>)}
        </div>)}
      </nav>
      {mode === 'standard' && access?.role === 'OWNER' && <div className="upgrade-card">
        <span className="upgrade-mark">✦</span><b>Growing business?</b>
        <p>Unlock outlets, team controls, POS management and advanced insights.</p>
        <button onClick={() => setShowUpgrade(true)}>Explore Enterprise <span>→</span></button>
      </div>}
      <div className="sidebar-bottom"><div className="merchant-user"><span className="user-avatar">{owner.split(' ').map(x=>x[0]).slice(0,2).join('').toUpperCase()}</span><span><b>{owner}</b><small>{businessName}</small></span></div><button className="signout-link" onClick={onSignOut}>Sign out</button></div>
    </aside>
    <main className="merchant-main">
      <header className="merchant-topbar"><button className="mobile-menu" onClick={() => setMobileNav(v=>!v)}>☰</button><div><span className="top-eyebrow">{mode === 'standard' ? 'STANDARD WORKSPACE' : 'ENTERPRISE WORKSPACE'}</span><h1 key={page}>{nav.find(n=>n.id===page)?.label ?? 'Overview'}</h1></div><div className="top-actions">{businesses.length > 1 && <select className="business-switcher" aria-label="Select business" value={businessId} onChange={e=>{setAccess(null);setAccessLoading(true);setBusinessName('Your business');setMerchantCode('');setError('');setBusinessId(e.target.value);setPage('home');}}>{businesses.map(b=><option key={b.id} value={b.id}>{b.tradingName}</option>)}</select>}<span className="environment-chip">TEST ENVIRONMENT</span><span className="top-user">{owner}</span></div></header>
      {sessionLoading || (businessId && accessLoading) || (!businessId && !error) ? (
        <div className="workspace-content"><div className="workspace-loading"><div className="skeleton"/><div className="skeleton"/></div></div>
      ) : error ? (
        <div className="workspace-content"><div className="workspace-error" role="alert">{error} <button className="btn sm" onClick={() => businessId ? setAccessRetry(v => v + 1) : setSessionRetry(v => v + 1)}>Try again</button></div></div>
      ) : (
        <div className="workspace-content page-swap" key={`${businessId}:${page}`}>
          {access?.business.isActive === false && <div className="notice-inline" role="status">New business payment acceptance is paused by SUREPESA. <button className="btn sm" onClick={()=>setAccessRetry(v=>v+1)}>Refresh status</button></div>}
          {page === 'home' && (access?.role === 'OWNER'
            ? <Dashboard onSignOut={onSignOut} businessId={businessId} onOpenVerification={()=>setPage('settings')} onOpenReports={canFinance ? ()=>setPage('reports') : undefined} onOpenMethods={canManage ? ()=>setPage('methods') : undefined}/>
            : access && <StaffHome businessId={businessId} access={access} onOpenDeveloperTools={() => { setMode('enterprise'); setPage('developers'); }}/>) }
          {page === 'payments' && <PaymentsPage businessId={businessId}/>}
          {page === 'activity' && <ActivityPage businessId={businessId} access={access!}/>}
          {page === 'reconciliation' && <ReconciliationPage businessId={businessId}/>}
          {page === 'qr' && <QrPage businessName={businessName} merchantCode={merchantCode}/>}
          {page === 'links' && <LinksPage businessId={businessId}/>}
          {page === 'diner' && <DinerPage businessId={businessId} businessName={businessName}/>}
          {page === 'outlets' && <OutletsPage businessId={businessId}/>}
          {page === 'pos' && <PosPage businessId={businessId} business={access!.business} onOpenVerification={()=>setPage('settings')}/>}
          {page === 'team' && <TeamPage businessId={businessId}/>}
          {page === 'reports' && canFinance && <ReportsPage businessId={businessId}/>}
          {page === 'developers' && <DevelopersPage businessId={businessId}/>}
          {page === 'invoices' && <Unavailable title="Invoices" detail="Invoice creation and payment reconciliation need a dedicated invoice API. We have not represented this as operational yet."/>}
          {page === 'methods' && canManage && <PaymentMethodsPage onOpenQr={()=>setPage('qr')}/>}
          {page === 'settings' && canManage && <div className="business-settings-stack"><BusinessVerification key={businessId} businessId={businessId}/><PayoutPreview onOpen={()=>setPage('methods')}/></div>}
        </div>
      )}
    </main>
    {mobileNav && <button aria-label="Close navigation" className="nav-scrim" onClick={() => setMobileNav(false)}/>}
    {showUpgrade && <div className="workspace-modal-backdrop" onMouseDown={e=>e.target===e.currentTarget&&setShowUpgrade(false)}><section className="workspace-modal"><button className="modal-x" onClick={()=>setShowUpgrade(false)}>×</button><span className="eyebrow">SUREPESA ENTERPRISE</span><h2>Ready for your next stage?</h2><p>Enterprise brings multi-outlet operations, staff access, POS fleet management and deeper reporting into one workspace.</p><div className="upgrade-list"><span>✓ Multiple outlets and POS devices</span><span>✓ Team roles and outlet assignments</span><span>✓ Advanced business reporting</span><span>✓ Developer API and webhooks</span><span>✓ Bulk payments, when enabled and approved</span></div><div className="notice-inline">Subscription pricing and upgrade approvals are not configured yet. No charge will be made from this preview.</div><div className="modal-actions"><button className="btn" onClick={()=>setShowUpgrade(false)}>Not now</button><button className="btn primary" onClick={()=>{setMode('enterprise');setPage('home');setShowUpgrade(false);}}>Preview Enterprise workspace</button></div></section></div>}
  </div>;
}

function StaffHome({ businessId, access, onOpenDeveloperTools }: {
  businessId: string;
  access: MerchantBusinessAccess;
  onOpenDeveloperTools: () => void;
}) {
  const canAcceptPayments = access.permissions.acceptPayments;
  const canViewFinance = access.permissions.viewFinance;
  const canManageIntegrations = access.permissions.manageIntegrations;
  const loadStaff = useCallback(async () => {
    const [items, report, integrationData] = await Promise.all([
      canAcceptPayments ? loadPaymentIntents(businessId) : Promise.resolve([]),
      canViewFinance ? loadMerchantSettlements(businessId) : Promise.resolve(null),
      canManageIntegrations ? Promise.all([loadMerchantApiKeys(businessId), loadMerchantWebhooks(businessId)]) : Promise.resolve(null),
    ]);
    return { items, report, integrations: integrationData ? {
      totalKeys: integrationData[0].items.length,
      activeKeys: integrationData[0].items.filter(key => !key.revokedAt).length,
      totalWebhooks: integrationData[1].items.length,
      activeWebhooks: integrationData[1].items.filter(webhook => webhook.isActive).length,
    } : null };
  }, [businessId, canAcceptPayments, canViewFinance, canManageIntegrations]);
  const { data, error, busy, refreshing, updatedAt } = useLiveResource(
    `staff:${businessId}:${access.role}:${access.outletId}`, loadStaff,
  );
  const items = data?.items ?? [];
  const report = data?.report;
  const integrations = data?.integrations;

  const title = access.role === 'CASHIER'
    ? 'Your payment desk'
    : access.role === 'FINANCE'
      ? 'Finance overview'
      : access.role === 'DEVELOPER'
        ? 'Developer workspace'
        : 'Business overview';

  return <div className="staff-home">
    <PageHeading title={title} description={`Signed in with ${access.role.toLowerCase()} access. Available actions follow your assigned permissions.`}/>
    <LiveStatus updatedAt={updatedAt} refreshing={refreshing} error={!!error}/>
    {error && <ErrorNote value={error.message}/>}
    {busy && <p className="muted">Loading your permitted business information…</p>}
    <div className="report-summary">
      {canAcceptPayments && <section className="workspace-card"><small>Payment requests visible to you</small><strong>{busy ? '…' : items.length}</strong></section>}
      {canViewFinance && <section className="workspace-card"><small>Business wallet balance</small><strong>{report ? money(report.walletBalance) : busy ? 'Loading…' : 'Unavailable'}</strong></section>}
      {canManageIntegrations && integrations && <section className="workspace-card"><small>Active sandbox API keys</small><strong>{integrations.activeKeys} / {integrations.totalKeys}</strong></section>}
      {canManageIntegrations && integrations && <section className="workspace-card"><small>Active webhooks</small><strong>{integrations.activeWebhooks} / {integrations.totalWebhooks}</strong></section>}
      {access.outletId && <section className="workspace-card"><small>Outlet access</small><strong className="staff-role">Assigned outlet</strong></section>}
    </div>
    {canAcceptPayments && <CashierPosDesk businessId={businessId} access={access} />}
    {canAcceptPayments && <section className="workspace-card">
      <h3>Recent payment requests</h3>
      {busy ? <p className="muted">Loading payment requests…</p> : items.length
        ? <div className="table-scroll"><table><thead><tr><th>Reference</th><th>Description</th><th>Amount</th><th>Status</th><th>Created</th></tr></thead><tbody>{items.slice(0,12).map(i=><tr key={i.id}><td className="mono">{i.reference}</td><td>{i.description||'—'}{i.purpose === 'BILL' && <small className="bill-payment-note">Bill payment · {i.destination || 'Biller'}</small>}</td><td>{money(i.amount)}</td><td><span className={statusClass(i.status)}>{i.status}</span></td><td>{date(i.createdAt)}</td></tr>)}</tbody></table></div>
        : <Empty title="No recent payment requests" detail="Payment requests you are allowed to view will appear here."/>}
    </section>}
    {canManageIntegrations && <section className="workspace-card">
      <h3>Developer access</h3>
      <p>Manage sandbox API keys and signed payment webhooks for this business. Full credentials remain hidden unless you create a new key or endpoint.</p>
      <button className="btn primary" onClick={onOpenDeveloperTools}>Open developer tools</button>
    </section>}
  </div>;
}

function PageHeading({ title, description, action }: { title: string; description: string; action?: ReactNode }) {
  return <div className="page-heading"><div><h2>{title}</h2><p>{description}</p></div>{action}</div>;
}
function ErrorNote({ value }: { value: string }) { return value ? <div className="workspace-error">{value}</div> : null; }
function Empty({ title, detail }: { title: string; detail: string }) { return <div className="workspace-empty"><span>◇</span><b>{title}</b><p>{detail}</p></div>; }

function ReconciliationPage({ businessId }: { businessId: string }) {
  const [day, setDay] = useState(() => new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Dar_es_Salaam' }).format(new Date()));
  const [data, setData] = useState<MerchantReconciliation | null>(null);
  const [busy, setBusy] = useState(true);
  const [error, setError] = useState('');
  const refresh = useCallback(() => {
    setBusy(true);
    setError('');
    loadMerchantReconciliation(businessId, day)
      .then(setData)
      .catch(e => setError(e instanceof Error ? e.message : 'Could not load reconciliation'))
      .finally(() => setBusy(false));
  }, [businessId, day]);
  useEffect(() => { refresh(); }, [refresh]);
  return <div className="merchant-reconciliation">
    <PageHeading title="Daily reconciliation" description="Review the internal business ledger for a selected business day." action={<button className="btn" onClick={refresh} disabled={busy}>Refresh</button>}/>
    <div className="notice-inline reconciliation-notice"><b>Simulation / internal ledger only.</b> Totals reflect actual wallet postings during the selected Tanzanian day; the table shows up to 500 related transactions. This is not a bank statement match or NBC settlement confirmation. External settlement reconciliation will be connected only after the bank and compliance arrangements are approved.</div>
    <section className="workspace-card reconciliation-filter"><label>Business day<input className="text-input" type="date" value={day} onChange={e=>setDay(e.target.value)}/></label></section>
    {error && <ErrorNote value={error}/>}
    {busy ? <p className="muted">Loading ledger reconciliation…</p> : data && <>
      <div className="activity-counts">
        {[{label:'Transactions',value:data.summary.total},{label:'Successful',value:data.summary.successful},{label:'Pending',value:data.summary.pending},{label:'Needs review',value:data.summary.needsReview}].map(item=><section className="workspace-card" key={item.label}><small>{item.label}</small><strong>{item.value}</strong></section>)}
      </div>
      <div className="report-summary">
        <section className="workspace-card"><small>Gross received</small><strong>{money(data.summary.gross)}</strong></section>
        <section className="workspace-card"><small>Refunds</small><strong>{money(data.summary.refunds)}</strong></section>
        <section className="workspace-card"><small>Net ledger movement</small><strong>{money(data.summary.net)}</strong></section>
        <section className="workspace-card"><small>Current business wallet balance</small><strong>{money(data.summary.walletBalance)}</strong></section>
      </div>
      <section className="workspace-card">
        <div className="table-title"><b>Ledger transactions</b><span className="muted">{data.items.length} of {data.summary.total} records</span></div>
        {data.items.length ? <div className="table-scroll"><table><thead><tr><th>Time</th><th>Reference</th><th>Type</th><th>Direction</th><th>Amount</th><th>Status</th><th>Provider ref</th><th>Refunds</th><th>Remaining refundable</th><th>Related reversal</th><th>Review</th></tr></thead><tbody>
          {data.items.map(item=><tr key={item.id}><td>{date(item.createdAt)}</td><td className="mono">{item.reference}</td><td>{item.type}</td><td>{item.direction}</td><td>{money(item.amount)}</td><td><span className={statusClass(item.status)}>{item.status}</span></td><td className="mono">{item.providerReference || '—'}</td><td>{item.refunds.length ? item.refunds.map(refund => <div key={refund.id}><span className="mono">{refund.reference}</span><small className="table-sub">{money(refund.amount)}</small></div>) : '—'}</td><td>{item.refundable ? money(item.remainingRefundable) : '—'}</td><td>{[item.reversedBy, item.reverses].filter((reversal): reversal is { id: string; reference: string } => reversal != null).map(reversal => <div key={reversal.id} className="mono">{reversal.reference}</div>)}{!item.reversedBy && !item.reverses && '—'}</td><td>{item.requiresReview ? <span className="pill warn">{item.railStatus === 'AMBIGUOUS' ? 'Ambiguous' : item.failureCode || 'Review'}</span> : <span className="pill good">Clear</span>}</td></tr>)}
        </tbody></table></div> : <Empty title="No ledger transactions" detail="No business-wallet transactions were recorded for this day."/>}
      </section>
    </>}
  </div>;
}

function ActivityPage({ businessId, access }: { businessId: string; access: MerchantBusinessAccess }) {
  const [day, setDay] = useState(() => new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Dar_es_Salaam' }).format(new Date()));
  const [status, setStatus] = useState<'' | MerchantIntent['status']>('');
  const [channel, setChannel] = useState<'' | 'API' | 'DASHBOARD' | 'PAYMENT_LINK' | 'POS'>('');
  const [selected, setSelected] = useState<string | null>(null);
  const loadActivity = useCallback(() => loadMerchantActivity(businessId, {
    day, status: status || undefined, channel: channel || undefined, limit: 100,
  }), [businessId, day, status, channel]);
  const { data, busy, error, refreshing, updatedAt, refresh } = useLiveResource(
    `activity:${businessId}:${access.role}:${access.outletId}:${day}:${status}:${channel}`, loadActivity,
  );

  const summary = data?.summary;
  return <div className="merchant-activity">
    <PageHeading title="Daily activity" description={access.role === 'CASHIER'
      ? 'Payment requests and confirmations for your assigned outlet. Financial totals are not shown here.'
      : 'Payment request activity across the business. Revenue and settlement reports remain in Finance.'}
      action={<button className="btn" onClick={refresh} disabled={busy}>Refresh</button>}/>
    <section className="workspace-card activity-filters">
      <label>Business day<input className="text-input" type="date" value={day} onChange={e=>setDay(e.target.value)}/></label>
      <label>Status<select className="text-input" value={status} onChange={e=>setStatus(e.target.value as typeof status)}><option value="">All statuses</option>{['CREATED','PENDING','SUCCEEDED','FAILED','EXPIRED','CANCELLED'].map(v=><option key={v} value={v}>{v}</option>)}</select></label>
      <label>Channel<select className="text-input" value={channel} onChange={e=>setChannel(e.target.value as typeof channel)}><option value="">All channels</option><option value="POS">POS</option><option value="DASHBOARD">Dashboard</option><option value="PAYMENT_LINK">Payment link</option><option value="API">API</option></select></label>
    </section>
    {error && <ErrorNote value={error.message}/>}
    <div className="activity-counts">
      {summary && [{label:'Requests',value:summary.total},{label:'Awaiting payment',value:summary.created+summary.pending},{label:'Paid',value:summary.succeeded},{label:'Unsuccessful',value:summary.failed+summary.expired+summary.cancelled}].map(item=><section className="workspace-card" key={item.label}><small>{item.label}</small><strong>{item.value}</strong></section>)}
    </div>
    <section className="workspace-card">
      <div className="table-title"><div><b>Payment activity</b><small className="table-sub">{summary ? `${data?.items.length ?? 0} shown · ${summary.total} total` : ''}</small></div><LiveStatus updatedAt={updatedAt} refreshing={refreshing} error={!!error}/></div>
      {busy ? <p className="muted">Loading activity…</p> : data?.items.length ? <div className="table-scroll"><table><thead><tr><th>Time</th><th>Reference</th><th>Outlet / device</th><th>Channel</th><th>Payment source</th><th>Amount</th><th>Status</th><th>Receipt</th></tr></thead><tbody>
        {data.items.map(item=><tr key={item.id}>
          <td>{date(item.createdAt)}</td>
          <td className="mono">{item.reference}<small className="table-sub">{item.description || 'Payment request'}</small>{item.purpose === 'BILL' && <small className="bill-payment-note">Bill payment · {item.destination || 'Biller'}</small>}</td>
          <td>{item.outletName || 'Business'}<small className="table-sub">{item.deviceLabel || channelLabel(item.channel)}</small></td>
          <td>{channelLabel(item.channel)}</td>
          <td className="payment-source-cell"><PaymentSourceBadge source={item.paymentSource}/></td>
          <td>{money(item.amount)}</td>
          <td><span className={statusClass(item.status)}>{item.status}</span></td>
          <td><button className="text-action" onClick={()=>setSelected(item.id)}>View receipt</button></td>
        </tr>)}
      </tbody></table></div> : <Empty title="No payment activity" detail="There are no payment requests matching this date and filter."/>}
    </section>
    {selected && <PaymentReceiptDrawer businessId={businessId} intentId={selected} onClose={()=>setSelected(null)}/>}
  </div>;
}

function PaymentReceiptDrawer({ businessId, intentId, onClose }: { businessId: string; intentId: string; onClose: () => void }) {
  const loadReceipt = useCallback(() => loadPaymentIntent(businessId, intentId), [businessId, intentId]);
  const { data: receipt, busy, error, refreshing, updatedAt } = useLiveResource(`receipt:${businessId}:${intentId}`, loadReceipt);
  return <div className="workspace-modal-backdrop" onMouseDown={e=>e.target===e.currentTarget&&onClose()}>
    <section className="workspace-modal receipt-drawer" role="dialog" aria-modal="true" aria-labelledby="receipt-title">
      <button className="modal-x" onClick={onClose} aria-label="Close receipt">×</button>
      <span className="eyebrow">SUREPESA PAYMENT RECORD</span><h2 id="receipt-title">Payment receipt</h2>
      <LiveStatus updatedAt={updatedAt} refreshing={refreshing} error={!!error}/>
      {busy ? <p className="muted">Loading payment details…</p> : error ? <ErrorNote value={error.message}/> : receipt && <>
        <div className="receipt-total"><small>Requested amount</small><strong>{money(receipt.amount)}</strong><span className={statusClass(receipt.status)}>{receipt.status}</span></div>
        <dl className="receipt-fields">
          <div><dt>Payment reference</dt><dd className="mono">{receipt.reference}</dd></div>
          <div><dt>Transaction ID</dt><dd className="mono">{receipt.transactionId || 'Not settled'}</dd></div>
          <div><dt>Channel</dt><dd>{channelLabel(receipt.channel)}</dd></div>
          <div><dt>Payment source</dt><dd className="receipt-payment-source"><PaymentSourceBadge source={receipt.paymentSource}/></dd></div>
          {receipt.purpose === 'BILL' && <><div><dt>Payment type</dt><dd>Bill payment</dd></div><div><dt>Destination</dt><dd>{receipt.destination || 'Biller'}</dd></div>{receipt.billReference && <div><dt>Bill reference</dt><dd className="mono">{receipt.billReference}</dd></div>}</>}
          <div><dt>Created</dt><dd>{date(receipt.createdAt)}</dd></div>
          <div><dt>Expires</dt><dd>{date(receipt.expiresAt)}</dd></div>
          {receipt.succeededAt && <div><dt>Confirmed</dt><dd>{date(receipt.succeededAt)}</dd></div>}
          {receipt.description && <div><dt>Description</dt><dd>{receipt.description}</dd></div>}
        </dl>
        <h3>Payment attempts</h3>
        {receipt.attempts.length ? <div className="receipt-attempts">{receipt.attempts.map((attempt,i)=><div key={i}><b>{({ WALLET: 'SurePesa wallet', MOBILE_MONEY: 'Mobile money', POS_SIMULATED: 'POS test payment' } as Record<string, string>)[attempt.method] ?? 'Payment attempt'}</b><span className={statusClass(attempt.status)}>{attempt.status}</span><small>{attempt.payerPhone || 'Payer not identified'} · {date(attempt.createdAt)}</small>{attempt.failureReason && <small>{attempt.failureReason}</small>}</div>)}</div> : <p className="muted">No payer attempt has been recorded.</p>}
        <p className="notice-inline">Sandbox payment record. This receipt does not replace external bank settlement confirmation.</p>
      </>}
      <div className="modal-actions"><button className="btn" onClick={onClose}>Close</button></div>
    </section>
  </div>;
}

function CashierPosDesk({ businessId, access }: { businessId: string; access: MerchantBusinessAccess }) {
  const [deviceId, setDeviceId] = useState('');
  const [amount, setAmount] = useState('');
  const [description, setDescription] = useState('');
  const [charge, setCharge] = useState<MerchantPosCharge | null>(null);
  const [submitting, setSubmitting] = useState(false);
  const submittingRef = useRef(false);
  const [error, setError] = useState('');
  const loadDeskDevices = useCallback(() => loadOutlets(businessId), [businessId]);
  const { data: deskOutlets, busy, error: deviceError, refresh: refreshDevices } = useLiveResource(
    `desk-devices:${businessId}:${access.outletId}`, loadDeskDevices,
  );
  const devices = (deskOutlets ?? []).flatMap(outlet => outlet.devices
    .filter(device => device.status === 'ACTIVE' && (!access.outletId || outlet.id === access.outletId)));
  useEffect(() => {
    const allowed = (deskOutlets ?? []).flatMap(outlet => outlet.devices
      .filter(device => device.status === 'ACTIVE' && (!access.outletId || outlet.id === access.outletId)));
    setDeviceId(current => allowed.some(device => device.id === current) ? current : allowed[0]?.id ?? '');
  }, [deskOutlets, access.outletId]);
  const loadCharge = useCallback(() => charge ? loadPaymentIntent(businessId, charge.id) : Promise.resolve(null), [businessId, charge]);
  const { data: checkedStatus, error: statusError, refreshing: checking, refresh: checkStatus } = useLiveResource(
    `desk-payment:${businessId}:${charge?.id ?? 'none'}`, loadCharge, 4000, !!charge,
  );
  const status = checkedStatus ?? charge;
  const displayError = error || deviceError?.message || statusError?.message || '';

  async function createCharge(e: FormEvent) {
    e.preventDefault();
    if (submittingRef.current) return;
    if (!deviceId || !/^\d+$/.test(amount) || Number(amount) < 100) {
      setError('Select an active POS device and enter an amount of at least TZS 100.');
      return;
    }
    submittingRef.current = true;
    setSubmitting(true);
    setError('');
    setCharge(null);
    try {
      const result = await createPosCharge(businessId, { deviceId, amount, description: description.trim() || undefined });
      setCharge(result);
      setAmount('');
      setDescription('');
    } catch (e) {
      setError(e instanceof Error ? e.message : 'Could not create the POS charge');
    } finally {
      submittingRef.current = false;
      setSubmitting(false);
    }
  }

  return <section className="workspace-card cashier-pos">
    <div className="card-title-row"><div><span className="eyebrow">CHECKOUT</span><h3>POS payment desk</h3></div><button className="btn sm" onClick={refreshDevices} disabled={busy}>Refresh devices</button></div>
    <p>Create a payment request for the customer to scan. The cashier can only use active devices assigned to this business or outlet.</p>
    {displayError && <ErrorNote value={displayError}/>}
    {busy ? <p className="muted">Loading assigned POS devices…</p> : devices.length ? <form className="cashier-pos-form" onSubmit={createCharge}>
      <label>POS device<select className="text-input" required value={deviceId} onChange={e=>setDeviceId(e.target.value)}>{devices.map(device=><option key={device.id} value={device.id}>{device.label} · {device.serial}</option>)}</select></label>
      <label>Amount (TZS)<input className="text-input" required min="100" step="1" inputMode="numeric" type="number" value={amount} onChange={e=>setAmount(e.target.value)}/></label>
      <label>Description (optional)<input className="text-input" maxLength={140} value={description} onChange={e=>setDescription(e.target.value)} placeholder="Sale description"/></label>
      <button className="btn primary" disabled={submitting || !deviceId || !amount}>{submitting ? 'Creating request…' : 'Create POS payment'}</button>
    </form> : <Empty title="No active POS device assigned" detail="Ask the business owner to register and activate a terminal or smartphone POS device for your outlet."/>}
    {charge && <div className="cashier-charge-result">
      <div className="qr-frame"><QRCodeSVG value={charge.qrPayload} size={196} level="M" title={`POS payment ${charge.reference}`}/></div>
      <div><span className="eyebrow">PAYMENT REQUEST</span><h3>{money(charge.amount)}</h3><p className="mono">{charge.reference}</p><span className={statusClass(status?.status ?? charge.status)}>{status?.status ?? charge.status}</span></div>
      <p className="muted">{status?.status === 'SUCCEEDED' ? 'The server has confirmed this payment.' : 'Ask the customer to scan this TANQR. Status refreshes automatically while the request is pending. Do not treat a pending request as paid.'}</p>
      {status?.status !== 'SUCCEEDED' && <button className="btn" onClick={checkStatus} disabled={checking}>{checking ? 'Checking…' : 'Check payment status'}</button>}
      {status?.status === 'SUCCEEDED' && <div className="cashier-receipt" role="status">
        <span className="pill good">Payment confirmed</span>
        <strong>Receipt summary</strong>
        <span>Reference: <b className="mono">{status.reference}</b></span>
        <span>Amount received: <b>{money(status.amount)}</b></span>
        <span>Confirmed: <b>{status.succeededAt ? date(status.succeededAt) : 'Confirmed by payment service'}</b></span>
      </div>}
      {status && ['FAILED','EXPIRED','CANCELLED'].includes(status.status) && <span className="pill bad">This request was not paid. Create a new request if needed.</span>}
    </div>}
  </section>;
}

function PaymentsPage({ businessId }: { businessId: string }) {
  const loadPayments = useCallback(() => loadPaymentIntents(businessId), [businessId]);
  const { data, busy, error, refreshing, updatedAt, refresh } = useLiveResource(`payments:${businessId}`, loadPayments);
  const items = data ?? [];
  const [actionError, setActionError] = useState('');
  const [show, setShow] = useState(false);
  const [saving, setSaving] = useState(false);
  const [amount, setAmount] = useState('');
  const [description, setDescription] = useState('');
  async function create(e: FormEvent) {
    e.preventDefault();
    if (saving) return;
    setSaving(true);
    setActionError('');
    try {
      await createPaymentIntent(businessId, { amount, description });
      setShow(false);
      setAmount('');
      setDescription('');
      refresh();
    } catch (e) {
      setActionError(e instanceof Error ? e.message : 'Could not create payment request');
    } finally { setSaving(false); }
  }
  return <>
    <PageHeading title="Payments" description="Payment requests and collection activity for this business." action={<button className="btn primary" onClick={()=>setShow(true)}>＋ Request payment</button>}/>
    <ErrorNote value={actionError || error?.message || ''}/>
    <section className="workspace-card">
      <div className="table-title"><b>Payment requests</b><div className="live-actions"><LiveStatus updatedAt={updatedAt} refreshing={refreshing} error={!!error}/><button className="btn sm" onClick={refresh} disabled={refreshing}>Refresh</button></div></div>
      {busy ? <p className="muted">Loading payment requests…</p> : items.length ? <div className="table-scroll"><table><thead><tr><th>Reference</th><th>Description</th><th>Amount</th><th>Channel</th><th>Payment source</th><th>Status</th><th>Created</th><th/></tr></thead><tbody>
        {items.map(i=><tr key={i.id}>
          <td className="mono">{i.reference}</td>
          <td>{i.description || '—'}{i.purpose === 'BILL' && <small className="bill-payment-note">Bill payment · {i.destination || 'Biller'}</small>}</td>
          <td>{money(i.amount)}</td><td>{channelLabel(i.channel)}</td><td className="payment-source-cell"><PaymentSourceBadge source={i.paymentSource}/></td><td><span className={statusClass(i.status)}>{i.status}</span></td><td>{date(i.createdAt)}</td>
          <td>{i.status === 'CREATED' ? <button className="text-action" onClick={()=>cancelPaymentIntent(businessId,i.id).then(refresh).catch(e=>setActionError(e instanceof Error ? e.message : 'Could not cancel payment'))}>Cancel</button> : null}</td>
        </tr>)}
      </tbody></table></div> : <Empty title="No payment requests yet" detail="Create a request or make a test payment from a connected POS terminal."/>}
    </section>
    {show && <div className="workspace-modal-backdrop"><form className="workspace-modal" onSubmit={create} role="dialog" aria-modal="true" aria-labelledby="new-payment-title">
      <button type="button" className="modal-x" onClick={()=>setShow(false)} aria-label="Close payment request">×</button><h2 id="new-payment-title">Create payment request</h2>
      <label>Amount (TZS)<input required min="100" type="number" value={amount} onChange={e=>setAmount(e.target.value)}/></label>
      <label>Description<input value={description} maxLength={140} onChange={e=>setDescription(e.target.value)}/></label>
      {actionError && <ErrorNote value={actionError}/>}
      <button className="btn primary" disabled={saving}>{saving ? 'Creating…' : 'Create request'}</button>
    </form></div>}
  </>;
}

function QrPage({ businessName, merchantCode }: { businessName: string; merchantCode: string }) {
  const [qr,setQr]=useState<{type:'STATIC';merchantCode:string;payload:string}|null>(null);
  const [request,setRequest]=useState<Awaited<ReturnType<typeof createPaymentRequest>>|null>(null);
  const [amount,setAmount]=useState('');
  const [busy,setBusy]=useState(false);
  const [error,setError]=useState('');
  useEffect(()=>{if(!merchantCode)return;loadStaticMerchantQr(merchantCode).then(setQr).catch(e=>setError(e instanceof Error?e.message:'Could not load static QR'));},[merchantCode]);
  async function createDynamic(e:FormEvent){
    e.preventDefault();setBusy(true);setError('');
    try{const result=await createPaymentRequest(merchantCode,amount);setRequest(result);}
    catch(e){setError(e instanceof Error?e.message:'Could not create payment QR');}
    finally{setBusy(false);}
  }
  return <><PageHeading title="QR payments" description="Use a reusable merchant-presented QR or create a fixed-amount payment QR for a customer."/>
    <ErrorNote value={error}/>
    <div className="workspace-grid two">
      <section className="workspace-card"><span className="feature-icon">▦</span><h3>Static merchant QR</h3><p>Display this reusable code at your counter. A customer scans it in a supported payment app and enters the amount.</p>
        {qr?<div className="qr-placeholder"><div className="qr-frame"><QRCodeSVG value={qr.payload} size={184} level="M" title={`Static merchant QR for ${qr.merchantCode}`}/></div><b>{businessName}</b><small>Merchant payment ID {qr.merchantCode}</small><small>Identifies this business in SUREPESA payment requests.</small><button className="btn sm" onClick={()=>navigator.clipboard.writeText(qr.payload)}>Copy QR payload</button></div>:<div className="qr-placeholder"><b>{businessName}</b><small>{error||'Static QR is available when the merchant API is connected.'}</small></div>}
        <span className={qr?'pill good':'pill warn'}>{qr?'Static TANQR loaded':'Static QR unavailable'}</span>
      </section>
      <section className="workspace-card"><span className="feature-icon">◩</span><h3>Dynamic payment QR</h3><p>Enter an amount to generate a single-use payment request. The request expires after 15 minutes.</p>
        <form className="qr-create-form" onSubmit={createDynamic}>
          <label>Amount (TZS)<input className="text-input" type="number" min="100" step="1" required value={amount} onChange={e=>setAmount(e.target.value)} placeholder="e.g. 25000"/></label>
          <button className="btn primary" disabled={busy||!merchantCode}>{busy?'Generating…':'Generate payment QR'}</button>
        </form>
        {request&&<div className="qr-placeholder"><div className="qr-frame"><QRCodeSVG value={request.payload} size={184} level="M" title="Single-use dynamic payment QR"/></div><b>{money(request.amount)}</b><small>Expires {date(request.expiresAt)}</small><span className="pill good">Payment request created</span><button className="btn sm" onClick={()=>navigator.clipboard.writeText(request.payload)}>Copy QR payload</button></div>}
      </section>
    </div>
  </>;
}

function LinksPage({ businessId }: { businessId: string }) {
  const [items,setItems]=useState<MerchantPaymentLink[]>([]),[busy,setBusy]=useState(true),[error,setError]=useState(''),[show,setShow]=useState(false),[title,setTitle]=useState(''),[amount,setAmount]=useState('');
  const refresh=useCallback(()=>{setBusy(true);loadPaymentLinks(businessId).then(setItems).catch(e=>setError(e.message)).finally(()=>setBusy(false));},[businessId]);
  useEffect(()=>{refresh();},[refresh]);
  async function create(e:FormEvent){e.preventDefault();try{await createMerchantPaymentLink(businessId,{title,amount:amount||undefined});setShow(false);setTitle('');setAmount('');refresh();}catch(e){setError(e instanceof Error?e.message:'Could not create link');}}
  return <><PageHeading title="Payment links" description="Create reusable checkout links for customers and share them through your preferred channels." action={<button className="btn primary" onClick={()=>setShow(true)}>＋ Create link</button>}/><ErrorNote value={error}/><section className="workspace-card">{busy?<p>Loading links…</p>:items.length?<div className="table-scroll"><table><thead><tr><th>Title</th><th>Amount</th><th>Usage</th><th>Status</th><th>Created</th><th/></tr></thead><tbody>{items.map(l=><tr key={l.id}><td><b>{l.title}</b><small className="table-sub">{l.url}</small></td><td>{money(l.amount)}</td><td>{l.singleUse?'Single use':'Reusable'}</td><td><span className={statusClass(l.isActive?'ACTIVE':'SUSPENDED')}>{l.isActive?'ACTIVE':'INACTIVE'}</span></td><td>{date(l.createdAt)}</td><td>{l.isActive?<button className="text-action" onClick={()=>deactivatePaymentLink(businessId,l.id).then(refresh).catch(e=>setError(e.message))}>Deactivate</button>:null}</td></tr>)}</tbody></table></div>:<Empty title="No payment links" detail="Create a link for a fixed amount or let customers enter the amount at checkout."/>}</section>
  {show&&<div className="workspace-modal-backdrop"><form className="workspace-modal" onSubmit={create}><button type="button" className="modal-x" onClick={()=>setShow(false)}>×</button><h2>Create payment link</h2><label>Link title<input required minLength={2} value={title} onChange={e=>setTitle(e.target.value)}/></label><label>Fixed amount (optional)<input type="number" min="100" value={amount} onChange={e=>setAmount(e.target.value)}/></label><button className="btn primary">Create link</button></form></div>}</>;
}

function OutletsPage({ businessId }: { businessId: string }) {
  const [items,setItems]=useState<MerchantOutlet[]>([]),[busy,setBusy]=useState(true),[error,setError]=useState(''),[show,setShow]=useState(false),[name,setName]=useState(''),[region,setRegion]=useState(''),[address,setAddress]=useState('');
  const refresh=useCallback(()=>{setBusy(true);loadOutlets(businessId).then(setItems).catch(e=>setError(e.message)).finally(()=>setBusy(false));},[businessId]);
  useEffect(()=>{refresh();},[refresh]);
  async function create(e:FormEvent){e.preventDefault();try{await createOutlet(businessId,{name,region:region||undefined,address:address||undefined});setShow(false);setName('');setRegion('');setAddress('');refresh();}catch(e){setError(e instanceof Error?e.message:'Could not create outlet');}}
  return <><PageHeading title="Outlets" description="Manage the physical locations that belong to this business." action={<button className="btn primary" onClick={()=>setShow(true)}>＋ Add outlet</button>}/><ErrorNote value={error}/>{busy?<p>Loading outlets…</p>:items.length?<div className="workspace-grid two">{items.map(o=><section className="workspace-card" key={o.id}><div className="card-title-row"><h3>{o.name}</h3><span className={statusClass(o.isActive?'ACTIVE':'SUSPENDED')}>{o.isActive?'ACTIVE':'INACTIVE'}</span></div><p>{[o.address,o.region].filter(Boolean).join(' · ')||'No address provided'}</p><small>{o.devices?.length??0} registered devices</small></section>)}</div>:<Empty title="No outlets registered" detail="Add your first payment location before registering a POS device, even if your business has only one shop or office."/>}
  {show&&<div className="workspace-modal-backdrop"><form className="workspace-modal" onSubmit={create}><button type="button" className="modal-x" onClick={()=>setShow(false)}>×</button><h2>Add business outlet</h2><label>Outlet name<input required minLength={2} value={name} onChange={e=>setName(e.target.value)}/></label><label>Region<input value={region} onChange={e=>setRegion(e.target.value)}/></label><label>Address<input value={address} onChange={e=>setAddress(e.target.value)}/></label><button className="btn primary">Save outlet</button></form></div>}</>;
}

function PosPage({ businessId, business, onOpenVerification }: {
  businessId: string;
  business: MerchantBusinessAccess['business'];
  onOpenVerification: () => void;
}) {
  const loadDevices = useCallback(async () => {
    const [outlets, access] = await Promise.all([loadOutlets(businessId), loadMerchantBusinessAccess(businessId)]);
    return { outlets, business: access.business };
  }, [businessId]);
  const { data, busy, error, refreshing, updatedAt, refresh } = useLiveResource(`devices:${businessId}`, loadDevices);
  const outlets = data?.outlets ?? [];
  const verificationStatus = (data?.business ?? business).kycStatus;
  const verificationLabel = ({ APPROVED: 'Approved', PENDING: 'Awaiting review', REJECTED: 'Rejected', NOT_STARTED: 'Not submitted' } as Record<string, string>)[verificationStatus ?? ''] ?? 'Check status';
  const verificationGuidance = verificationStatus === 'APPROVED'
    ? 'POS recognizes this business approval. Connect an active device below; the terminal does not need another document submission.'
    : verificationStatus === 'PENDING'
      ? 'Your business documents are awaiting Admin review. POS uses that same decision when business approval is required.'
      : verificationStatus === 'REJECTED'
        ? 'Review the Admin feedback and resubmit your business documents. POS uses the same business approval.'
        : 'Submit or check your business documents for Admin review. Their approval is shared with POS whenever verification is required.';
  const devices = outlets.flatMap(outlet => outlet.devices.map(device => ({ ...device, outletName: outlet.name })));
  const [actionError, setActionError] = useState('');
  const [action, setAction] = useState('');
  const actionRef = useRef(false);
  const [show, setShow] = useState(false);
  const [outletId, setOutletId] = useState('');
  const [kind, setKind] = useState<MerchantPosDevice['kind']>('TERMINAL');
  const [label, setLabel] = useState('');
  const [pairing, setPairing] = useState<{ result: MerchantPosPairing; previousPairing: string | null } | null>(null);
  const [disconnect, setDisconnect] = useState<MerchantPosDevice | null>(null);

  useEffect(() => {
    if (data && !data.outlets.some(outlet => outlet.id === outletId && outlet.isActive)) {
      setOutletId(data.outlets.find(outlet => outlet.isActive)?.id ?? '');
    }
  }, [data, outletId]);

  async function perform(id: string, operation: () => Promise<void>) {
    if (actionRef.current) return;
    actionRef.current = true;
    setAction(id);
    setActionError('');
    try { await operation(); refresh(); }
    catch (e) {
      if (e instanceof ApiError && e.code === 'BUSINESS_VERIFICATION_REQUIRED') {
        setActionError('This business is not currently approved for POS payments. Open Business verification to check the review or submit your business documents, then retry Connect after approval.');
        setPairing(null);
        refresh();
      } else {
        setActionError(e instanceof Error ? e.message : 'Could not update this device');
      }
    }
    finally { actionRef.current = false; setAction(''); }
  }
  async function create(e: FormEvent) {
    e.preventDefault();
    await perform('create', async () => {
      await createPosDevice(businessId, { outletId, kind, label });
      setShow(false);
      setLabel('');
    });
  }
  async function pair(device: MerchantPosDevice) {
    await perform(device.id, async () => {
      const result = await createPosPairing(businessId, device.id);
      setPairing({ result, previousPairing: device.pairedAt ?? null });
    });
  }
  const pairingDevice = pairing ? devices.find(device => device.id === pairing.result.deviceId) : null;
  const paired = !!(pairingDevice?.pairedAt && pairingDevice.pairedAt !== pairing?.previousPairing);

  return <>
    <PageHeading title="POS devices" description="Connect each checkout terminal to its outlet. Test payments appear automatically in Payments and Daily activity." action={<button className="btn primary" disabled={!outletId || !!action} onClick={()=>{setActionError('');setShow(true);}}>＋ Register device</button>}/>
    <ErrorNote value={actionError || error?.message || ''}/>
    <div className="pos-connection-guide"><span className="pos-connection-icon" aria-hidden="true">▣</span><div><b>One connection, shared payment records</b><p>Register a device, generate its pairing code, then choose <strong>Connect merchant</strong> on the POS. Confirmed sales update your business balance; bill payments remain separate from sales.</p><div className="pos-verification-status"><span className={verificationStatus === 'APPROVED' ? 'pill good' : verificationStatus === 'REJECTED' ? 'pill bad' : 'pill warn'}>Business verification · {verificationLabel}</span><button className="btn sm" onClick={onOpenVerification}>Business verification</button></div><p>{verificationGuidance}</p></div></div>
    <section className="workspace-card">
      <div className="table-title"><b>Your devices</b><div className="live-actions"><LiveStatus updatedAt={updatedAt} refreshing={refreshing} error={!!error}/><button className="btn sm" onClick={refresh} disabled={refreshing}>Refresh</button></div></div>
      {busy ? <p className="muted">Loading devices…</p> : devices.length ? <div className="table-scroll"><table><thead><tr><th>Device</th><th>Outlet</th><th>Pairing</th><th>Last seen</th><th>Status</th><th>Actions</th></tr></thead><tbody>
        {devices.map(device=><tr key={device.id}>
          <td><b>{device.label}</b><small className="table-sub">{device.kind === 'PRINTED_QR' ? 'Printed QR' : device.kind === 'SMARTPHONE' ? 'Smartphone POS' : 'POS terminal'} · {device.serial}</small></td>
          <td>{device.outletName}</td>
          <td>{device.kind === 'PRINTED_QR' ? <span className="muted">Pairing not required</span> : <><span className={device.pairedAt ? 'pill good' : 'pill'}>{device.pairedAt ? 'Paired' : 'Not paired'}</span>{device.cashierName && <small className="table-sub">{device.cashierName}</small>}</>}</td>
          <td>{device.lastSeenAt ? date(device.lastSeenAt) : '—'}</td>
          <td><span className={statusClass(device.status)}>{device.status}</span></td>
          <td><div className="device-actions">
            {device.kind !== 'PRINTED_QR' && device.status === 'ACTIVE' && <button className="btn sm" disabled={!!action} onClick={()=>pair(device)}>{action === device.id ? 'Working…' : device.pairedAt ? 'Reconnect' : 'Connect'}</button>}
            {device.status === 'ACTIVE' ? <button className="text-action" disabled={!!action} onClick={()=>perform(device.id, async()=>{await setPosDeviceStatus(businessId, device.id, 'SUSPENDED');})}>Suspend</button> : device.status === 'SUSPENDED' ? <button className="text-action" disabled={!!action} onClick={()=>perform(device.id, async()=>{await setPosDeviceStatus(businessId, device.id, 'ACTIVE');})}>Activate</button> : null}
            {device.pairedAt && <button className="text-action danger-text" disabled={!!action} onClick={()=>{setActionError('');setDisconnect(device);}}>Disconnect</button>}
          </div></td>
        </tr>)}
      </tbody></table></div> : <Empty title="No POS devices registered" detail="Create an outlet first, then register its terminals or smartphone POS devices."/>}
    </section>
    {show && <div className="workspace-modal-backdrop"><form className="workspace-modal" onSubmit={create} role="dialog" aria-modal="true" aria-labelledby="register-pos-title">
      <button type="button" className="modal-x" onClick={()=>setShow(false)} aria-label="Close device registration">×</button><h2 id="register-pos-title">Register POS device</h2>
      <label>Device name<input required minLength={2} maxLength={60} value={label} onChange={e=>setLabel(e.target.value)}/></label>
      <label>Outlet<select required value={outletId} onChange={e=>setOutletId(e.target.value)}>{outlets.filter(outlet=>outlet.isActive).map(outlet=><option key={outlet.id} value={outlet.id}>{outlet.name}</option>)}</select></label>
      <label>Device type<select value={kind} onChange={e=>setKind(e.target.value as MerchantPosDevice['kind'])}><option value="TERMINAL">Physical POS terminal</option><option value="SMARTPHONE">Smartphone POS</option><option value="PRINTED_QR">Printed QR identifier</option></select></label>
      {actionError && <ErrorNote value={actionError}/>}
      <button className="btn primary" disabled={!!action}>{action === 'create' ? 'Registering…' : 'Register device'}</button>
    </form></div>}
    {pairing && <PosPairingDialog pairing={pairing.result} connected={paired} reconnecting={!!pairing.previousPairing} error={actionError} busy={!!action} onClose={()=>setPairing(null)} onRenew={()=>{if(pairingDevice)void pair(pairingDevice);}}/>}
    {disconnect && <div className="workspace-modal-backdrop"><section className="workspace-modal" role="dialog" aria-modal="true" aria-labelledby="disconnect-pos-title">
      <h2 id="disconnect-pos-title">Disconnect {disconnect.label}?</h2><p>The terminal will lose access to this business. Its payment history stays available. A new pairing code will be required to connect it again.</p>
      {actionError && <ErrorNote value={actionError}/>}
      <div className="modal-actions"><button className="btn" onClick={()=>setDisconnect(null)}>Keep connected</button><button className="btn primary" disabled={!!action} onClick={()=>perform(disconnect.id, async()=>{await revokePosPairing(businessId, disconnect.id);setDisconnect(null);})}>{action ? 'Disconnecting…' : 'Disconnect terminal'}</button></div>
    </section></div>}
  </>;
}

function PosPairingDialog({ pairing, connected, reconnecting, error, busy, onClose, onRenew }: {
  pairing: MerchantPosPairing; connected: boolean; reconnecting: boolean; error: string; busy: boolean; onClose: () => void; onRenew: () => void;
}) {
  const [now, setNow] = useState(Date.now());
  const [copied, setCopied] = useState(false);
  const [copyError, setCopyError] = useState('');
  const dialog = useRef<HTMLElement>(null);
  const closeRef = useRef(onClose);
  closeRef.current = onClose;
  useEffect(() => {
    const previousFocus = document.activeElement;
    dialog.current?.querySelector<HTMLButtonElement>('button')?.focus();
    const keyboard = (event: KeyboardEvent) => {
      if (event.key === 'Escape') closeRef.current();
      if (event.key !== 'Tab') return;
      const focusable = Array.from(dialog.current?.querySelectorAll<HTMLElement>('button:not(:disabled), [tabindex="0"]') ?? []);
      const first = focusable[0], last = focusable.at(-1);
      if (event.shiftKey && document.activeElement === first) { event.preventDefault(); last?.focus(); }
      if (!event.shiftKey && document.activeElement === last) { event.preventDefault(); first?.focus(); }
    };
    document.addEventListener('keydown', keyboard);
    return () => {
      document.removeEventListener('keydown', keyboard);
      if (previousFocus instanceof HTMLElement && previousFocus.isConnected) previousFocus.focus();
    };
  }, []);
  useEffect(() => {
    setNow(Date.now());
    setCopied(false);
    setCopyError('');
    if (connected) return;
    const timer = window.setInterval(()=>setNow(Date.now()), 1000);
    return () => window.clearInterval(timer);
  }, [pairing.code, connected]);
  const seconds = Math.max(0, Math.ceil((Date.parse(pairing.expiresAt) - now) / 1000));
  async function copy() {
    try { await navigator.clipboard.writeText(pairing.code); setCopied(true); setCopyError(''); }
    catch { setCopyError('Select the code and copy it manually.'); }
  }
  return <div className="workspace-modal-backdrop" onMouseDown={event=>{if(event.target === event.currentTarget)onClose();}}>
    <section ref={dialog} className="workspace-modal pairing-dialog" role="dialog" aria-modal="true" aria-labelledby="pairing-title">
      <button className="modal-x" onClick={onClose} aria-label="Close pairing code">×</button>
      <span className="eyebrow">CONNECT YOUR POS</span>
      <h2 id="pairing-title">{connected ? 'Terminal connected' : 'Pair ' + pairing.deviceLabel}</h2>
      <p>{pairing.outletName} · {pairing.cashierName}</p>
      {connected ? <div className="pairing-success" role="status"><b>✓ Ready for test payments</b><p>This terminal is linked to your business. Its payment status will appear in Payments and Daily activity automatically.</p></div> : <>
        {seconds > 0 ? <>
          <div className="pairing-code" aria-label="One-time pairing code"><code tabIndex={0}>{pairing.code.match(/.{1,4}/g)?.join(' ')}</code><button className="btn sm" onClick={copy}>{copied ? 'Copied' : 'Copy code'}</button></div>
          <p className="pairing-expiry">One-time code · expires in {Math.floor(seconds / 60)}:{String(seconds % 60).padStart(2,'0')}</p>
          <ol className="pairing-steps"><li>Open SurePesa POS and choose <strong>Connect merchant</strong>.</li><li>Enter this pairing code and set a six-digit terminal PIN.</li><li>Choose <strong>Connect terminal</strong>. This page confirms the connection automatically.</li></ol>
          {reconnecting && <p className="notice-inline">Connecting with this code replaces the existing terminal connection.</p>}
        </> : <div className="notice-inline" role="status">This pairing code has expired. Generate a new code to connect the terminal.</div>}
        {copyError && <p role="status">{copyError}</p>}
        {error && <ErrorNote value={error}/>}
      </>}
      <div className="modal-actions"><button className="btn" onClick={onClose}>{connected ? 'Done' : 'Close'}</button>{!connected && seconds === 0 && <button className="btn primary" onClick={onRenew} disabled={busy}>{busy ? 'Generating…' : 'New pairing code'}</button>}</div>
    </section>
  </div>;
}

function TeamPage({ businessId }: { businessId: string }) {
  const [items,setItems]=useState<MerchantTeamMember[]>([]),[outlets,setOutlets]=useState<MerchantOutlet[]>([]),[busy,setBusy]=useState(true),[error,setError]=useState(''),[show,setShow]=useState(false),[phone,setPhone]=useState(''),[role,setRole]=useState<'FINANCE'|'CASHIER'|'DEVELOPER'>('CASHIER'),[outletId,setOutletId]=useState('');
  const refresh=useCallback(()=>{setBusy(true);Promise.all([loadTeam(businessId),loadOutlets(businessId)]).then(([m,o])=>{setItems(m);setOutlets(o);}).catch(e=>setError(e.message)).finally(()=>setBusy(false));},[businessId]);
  useEffect(()=>{refresh();},[refresh]);
  async function add(e:FormEvent){e.preventDefault();try{await inviteTeamMember(businessId,{phoneNumber:phone.startsWith('+')?phone:`+255${phone.replace(/^0/,'')}`,role,outletId:role==='CASHIER'?outletId||undefined:undefined});setShow(false);setPhone('');refresh();}catch(e){setError(e instanceof Error?e.message:'Could not add team member');}}
  return <><PageHeading title="Team & access" description="Give employees individual access and assign only the permissions they need." action={<button className="btn primary" onClick={()=>setShow(true)}>＋ Add team member</button>}/><ErrorNote value={error}/><section className="workspace-card"><div className="table-scroll"><table><thead><tr><th>Member</th><th>Phone</th><th>Role</th><th>Assigned outlet</th><th/></tr></thead><tbody>{items.map(m=><tr key={m.userId}><td><b>{m.name||'Team member'}</b></td><td>{m.phone||'—'}</td><td><span className="pill">{m.role}</span></td><td>{m.outlet?.name||'All business'}</td><td>{m.role!=='OWNER'?<button className="text-action danger-text" onClick={()=>removeTeamMember(businessId,m.userId).then(refresh).catch(e=>setError(e.message))}>Remove</button>:null}</td></tr>)}</tbody></table></div>{busy?<p>Loading team…</p>:!items.length?<Empty title="No team members yet" detail="Add a manager, cashier, finance officer or developer with an individual account."/>:null}</section>
  {show&&<div className="workspace-modal-backdrop"><form className="workspace-modal" onSubmit={add}><button type="button" className="modal-x" onClick={()=>setShow(false)}>×</button><h2>Add team member</h2><label>Mobile number<input required placeholder="+255712345678" value={phone} onChange={e=>setPhone(e.target.value)}/></label><label>Role<select value={role} onChange={e=>setRole(e.target.value as typeof role)}><option value="CASHIER">Cashier</option><option value="FINANCE">Finance officer</option><option value="DEVELOPER">Developer</option></select></label>{role==='CASHIER'&&<label>Outlet (optional)<select value={outletId} onChange={e=>setOutletId(e.target.value)}><option value="">All outlets / not assigned</option>{outlets.map(o=><option key={o.id} value={o.id}>{o.name}</option>)}</select></label>}<button className="btn primary">Add member</button></form></div>}</>;
}

const sourceGroups = [
  { method: 'MOBILE_MONEY', title: 'Mobile money' },
  { method: 'CARD', title: 'Card networks' },
  { method: 'BANK', title: 'Banks' },
  { method: 'WALLET', title: 'Wallet payments' },
  { method: 'UNKNOWN', title: 'Source not recorded' },
] as const;

function defaultReportPeriod() {
  const to = new Intl.DateTimeFormat('en-CA', { timeZone: 'Africa/Dar_es_Salaam' }).format(new Date());
  const start = new Date(`${to}T12:00:00Z`);
  start.setUTCDate(start.getUTCDate() - 29);
  return { from: start.toISOString().slice(0, 10), to };
}

const reportDay = (value: string) => new Date(`${value}T12:00:00Z`).toLocaleDateString('en-GB', { timeZone: 'Africa/Dar_es_Salaam', day: 'numeric', month: 'short', year: 'numeric' });

function ReportsPage({ businessId }: { businessId: string }) {
  const [period, setPeriod] = useState(defaultReportPeriod);
  const [from, setFrom] = useState(period.from);
  const [to, setTo] = useState(period.to);
  const [actionError, setActionError] = useState('');
  const [exporting, setExporting] = useState(false);
  const loadReport = useCallback(() => loadMerchantPaymentSources(businessId, period), [businessId, period]);
  const { data: report, error, busy, refreshing, updatedAt, refresh } = useLiveResource(`payment-sources:${businessId}:${period.from}:${period.to}`, loadReport, 15000);

  function applyPeriod(event: FormEvent) {
    event.preventDefault();
    const days = (Date.parse(`${to}T00:00:00Z`) - Date.parse(`${from}T00:00:00Z`)) / 86_400_000 + 1;
    if (!Number.isFinite(days) || days < 1 || days > 366) {
      setActionError('Choose a valid date range of up to 366 days.');
      return;
    }
    setActionError('');
    if (from === period.from && to === period.to) refresh();
    else setPeriod({ from, to });
  }

  async function exportCsv() {
    if (exporting) return;
    setExporting(true);
    setActionError('');
    try { await downloadMerchantTransactionsCsv(businessId, { ...period, basis: 'posted' }); }
    catch (e) { setActionError(e instanceof Error ? e.message : 'Could not export CSV'); }
    finally { setExporting(false); }
  }

  return <div className="payment-source-reports">
    <PageHeading title="Reports" description="See confirmed payments, returns and net receipts by the customer's recorded payment source." action={<button className="btn" onClick={exportCsv} disabled={exporting}>{exporting ? 'Exporting…' : 'Export collection postings'}</button>}/>
    <form className="workspace-card source-report-filters" onSubmit={applyPeriod}>
      <label>From<input className="text-input" type="date" required value={from} max={to || undefined} onChange={event=>setFrom(event.target.value)}/></label>
      <label>To<input className="text-input" type="date" required value={to} min={from || undefined} onChange={event=>setTo(event.target.value)}/></label>
      <button className="btn primary" type="submit">Apply dates</button><span>Tanzania business days · EAT</span>
    </form>
    <ErrorNote value={actionError || error?.message || ''}/>
    {busy ? <section className="workspace-card"><p className="muted">Loading payment sources…</p></section> : report ? <>
      <div className="source-report-heading"><div><h3>{reportDay(report.period.from)} – {reportDay(report.period.to)}</h3><p>{report.summary.settledCount.toLocaleString('en-US')} confirmed payments · {report.currency}</p></div><div className="live-actions"><LiveStatus updatedAt={updatedAt} refreshing={refreshing} error={!!error}/><button className="btn sm" onClick={refresh} disabled={refreshing}>Refresh</button></div></div>
      <div className="notice-inline source-report-notice"><b>Test / internal ledger.</b> These figures are recorded SUREPESA wallet postings. A bank statement connection is not configured. Pending, failed and bill payments are excluded from merchant sales.</div>
      <div className="activity-counts source-report-totals">
        <section className="workspace-card"><small>Gross received</small><strong>{money(report.summary.gross)}</strong></section>
        <section className="workspace-card"><small>Refunds · {report.summary.refundCount}</small><strong>{money(report.summary.refunds)}</strong></section>
        <section className="workspace-card"><small>Reversal adjustments · {report.summary.reversalCount}</small><strong>{money(report.summary.reversals)}</strong></section>
        <section className="workspace-card"><small>Net receipts</small><strong>{money(report.summary.net)}</strong></section>
      </div>
      <p className="source-report-explanation">Net receipts are gross received less refunds and reversal adjustments. Each movement follows its own posting date; a refund can appear in a later period than the original payment. QR and payment links describe how a payment starts, while the cards below show the recorded funding source.</p>
      {sourceGroups.map(group => {
        const rows = report.sources.filter(row => row.source.method === group.method);
        const placeholders = providerCatalog.filter(provider => provider.method === group.method && !rows.some(row =>
          (provider.id === 'other-bank' && row.source.method === 'BANK' && !row.source.brandCode && !row.source.brandName)
          || (resolvePaymentProvider(row.source.brandCode) ?? resolvePaymentProvider(row.source.brandName))?.id === provider.id,
        ));
        if (!rows.length && !placeholders.length) return null;
        return <section className="source-report-group" key={group.method} aria-labelledby={`source-group-${group.method}`}>
          <div className="source-group-heading"><h3 id={`source-group-${group.method}`}>{group.title}</h3><span>{rows.length ? `${rows.length} recorded source${rows.length === 1 ? '' : 's'}` : 'No recorded activity in this period'}</span></div>
          <div className="provider-report-grid">
            {rows.map(row=><article className="workspace-card source-report-card" key={row.key}>
              <PaymentSourceBadge source={row.source}/>
              <div className="source-confirmed-count"><strong>{row.settledCount.toLocaleString('en-US')}</strong><span>confirmed payments</span></div>
              <dl className="source-money-grid"><div><dt>Gross received</dt><dd>{money(row.gross)}</dd></div><div><dt>Refunds · {row.refundCount}</dt><dd>{money(row.refunds)}</dd></div><div><dt>Reversals · {row.reversalCount}</dt><dd>{money(row.reversals)}</dd></div><div className="source-net"><dt>Net receipts</dt><dd>{money(row.net)}</dd></div></dl>
              <p className="source-entry-note">Channels: {row.channels.map(channelLabel).join(' · ') || 'Not recorded'}{row.entryMethods.length > 0 && <span>Entry: {row.entryMethods.map(entry => entry === 'QR' ? 'QR' : 'PushBill').join(' · ')}</span>}</p>
            </article>)}
            {placeholders.map(provider=><article className="workspace-card source-report-card source-report-placeholder" key={`placeholder-${provider.id}`}>
              <div className="source-placeholder-brand"><PaymentProviderMark provider={provider.id} method={provider.method}/><span className={provider.testAvailable ? 'pill warn' : 'pill'}>{provider.testAvailable ? 'Test only' : 'Not connected'}</span></div>
              <h4>{provider.name}</h4><p>No recorded payments in this period.</p>
              <div className="source-placeholder-zero"><span><strong>0</strong> recorded transactions</span><b>{money('0')}</b></div>
            </article>)}
          </div>
        </section>;
      })}
      <section className="workspace-card source-daily-card"><div className="table-title"><h3>Daily receipts</h3><span className="muted">Same selected period · EAT</span></div><div className="table-scroll daily-source-table"><table><thead><tr><th>Date</th><th>Confirmed payments</th><th>Gross received</th><th>Refunds</th><th>Reversals</th><th>Net receipts</th></tr></thead><tbody>{report.days.map(day=><tr key={day.day}><td>{reportDay(day.day)}</td><td>{day.settledCount}</td><td>{money(day.gross)}</td><td>{money(day.refunds)}</td><td>{money(day.reversals)}</td><td>{money(day.net)}</td></tr>)}</tbody></table></div></section>
      <div className="source-wallet-note"><span>Current business wallet balance</span><strong>{money(report.walletBalance)}</strong><small>This is the current balance, separate from the selected period's net receipts.</small></div>
    </> : <section className="workspace-card"><Empty title="Payment sources unavailable" detail="Refresh to load the recorded payment breakdown for this business."/><button className="btn" onClick={refresh}>Try again</button></section>}
  </div>;
}

function PaymentMethodsPage({ onOpenQr }: { onOpenQr: () => void }) {
  return <div className="customer-payment-methods">
    <PageHeading title="Customer payment methods" description="Ways customers can pay your business. These are separate from the account you would use to withdraw business funds."/>
    <div className="notice-inline source-report-notice"><b>Test environment.</b> Test options are available in the POS simulator. Brand artwork does not indicate a live provider connection, and test payments do not contact these networks.</div>
    {sourceGroups.filter(group => ['MOBILE_MONEY', 'CARD', 'BANK'].includes(group.method)).map(group=><section className="source-report-group" key={group.method}>
      <div className="source-group-heading"><h3>{group.title}</h3></div>
      <div className="customer-provider-grid">{providerCatalog.filter(provider=>provider.method === group.method).map(provider=><article className="workspace-card customer-provider-card" key={provider.id}><PaymentProviderMark provider={provider.id} method={provider.method}/><h4>{provider.name}</h4><span className={provider.testAvailable ? 'pill warn' : 'pill'}>{provider.testAvailable ? 'Test option' : 'Not connected'}</span><p>{provider.testAvailable ? 'Simulated checkout only' : 'Provider connection is not configured'}</p></article>)}</div>
    </section>)}
    <section className="workspace-card qr-method-note"><div><h3>QR opens a payment request</h3><p>A QR code identifies the business or request. The customer's recorded wallet, mobile-money provider, card or bank remains the payment source.</p></div><button className="btn" onClick={onOpenQr}>Open QR payments</button></section>
    <PayoutPreview/>
  </div>;
}

function PayoutPreview({ onOpen }: { onOpen?: () => void }) {
  return <section className="workspace-card payout-preview" aria-labelledby="payout-preview-title">
    <div className="card-title-row"><h3 id="payout-preview-title">Payout account</h3><span className="pill">Not connected</span></div>
    <p>A payout account is where you withdraw your business funds, such as a business mobile-money account or bank account.</p>
    <div className="payout-destination-preview"><div><span aria-hidden="true">▯</span><b>Business mobile money</b><small>Not connected</small></div><div><span aria-hidden="true">▥</span><b>Business bank account</b><small>Not connected</small></div></div>
    <p className="muted">Business payout linking is not available yet and does not block dashboard setup. Customer payment methods and personal linked accounts do not configure a business payout destination.</p>
    {onOpen && <button className="btn sm" onClick={onOpen}>View payment methods & payout</button>}
  </section>;
}

function DevelopersPage({ businessId }: { businessId: string }) {
  const [keys,setKeys]=useState<MerchantApiKey[]>([]),[hooks,setHooks]=useState<MerchantWebhook[]>([]),[events,setEvents]=useState<string[]>([]),[error,setError]=useState(''),[showKey,setShowKey]=useState(false),[showHook,setShowHook]=useState(false),[name,setName]=useState(''),[scopes,setScopes]=useState<string[]>(['payment_intents:read','payment_intents:write']),[url,setUrl]=useState(''),[selected,setSelected]=useState<string[]>([]),[secret,setSecret]=useState('');
  const refresh=useCallback(()=>{Promise.all([loadMerchantApiKeys(businessId),loadMerchantWebhooks(businessId)]).then(([k,h])=>{setKeys(k.items);setHooks(h.items);setEvents(h.availableEvents);}).catch(e=>setError(e.message));},[businessId]);
  useEffect(()=>{refresh();},[refresh]);
  async function addKey(e:FormEvent){e.preventDefault();try{const result=await createMerchantApiKey(businessId,{name,scopes});setSecret(result.key);setShowKey(false);setName('');refresh();}catch(e){setError(e instanceof Error?e.message:'Could not create key');}}
  async function addHook(e:FormEvent){e.preventDefault();try{const result=await createMerchantWebhook(businessId,{url,events:selected});setSecret(result.secret);setShowHook(false);setUrl('');refresh();}catch(e){setError(e instanceof Error?e.message:'Could not create webhook');}}
  return <><PageHeading title="Developer tools" description="Manage sandbox API credentials and signed payment event webhooks."/><ErrorNote value={error}/>{secret&&<div className="secret-once"><b>Copy this secret now. It is shown only once.</b><code>{secret}</code><button className="btn sm" onClick={()=>navigator.clipboard.writeText(secret)}>Copy secret</button><button className="text-action" onClick={()=>setSecret('')}>Dismiss</button></div>}<div className="workspace-grid two"><section className="workspace-card"><div className="card-title-row"><h3>API keys</h3><button className="btn sm primary" onClick={()=>setShowKey(true)}>Create key</button></div>{keys.map(k=><div className="list-row" key={k.id}><span><b>{k.name}</b><small>{k.prefix} · {k.environment}</small></span><button className="text-action" disabled={!!k.revokedAt} onClick={()=>revokeMerchantApiKey(businessId,k.id).then(refresh).catch(e=>setError(e.message))}> {k.revokedAt?'Revoked':'Revoke'}</button></div>)}{!keys.length&&<Empty title="No API keys" detail="Create a restricted sandbox key for your online integration."/>}</section><section className="workspace-card"><div className="card-title-row"><h3>Webhooks</h3><button className="btn sm primary" onClick={()=>setShowHook(true)}>Add endpoint</button></div>{hooks.map(h=><div className="list-row" key={h.id}><span><b>{h.url}</b><small>{h.events.join(', ')}</small></span><button className="text-action" onClick={()=>disableMerchantWebhook(businessId,h.id).then(refresh).catch(e=>setError(e.message))}>Disable</button></div>)}{!hooks.length&&<Empty title="No webhooks" detail="Subscribe to payment events and receive signed callbacks."/>}</section></div>
  {showKey&&<div className="workspace-modal-backdrop"><form className="workspace-modal" onSubmit={addKey}><button type="button" className="modal-x" onClick={()=>setShowKey(false)}>×</button><h2>Create API key</h2><label>Key name<input required value={name} onChange={e=>setName(e.target.value)}/></label>{['payment_intents:read','payment_intents:write'].map(s=><label className="check-row" key={s}><input type="checkbox" checked={scopes.includes(s)} onChange={e=>setScopes(v=>e.target.checked?[...v,s]:v.filter(x=>x!==s))}/>{s}</label>)}<button className="btn primary" disabled={!scopes.length}>Create key</button></form></div>}
  {showHook&&<div className="workspace-modal-backdrop"><form className="workspace-modal" onSubmit={addHook}><button type="button" className="modal-x" onClick={()=>setShowHook(false)}>×</button><h2>Add webhook endpoint</h2><label>HTTPS endpoint URL<input required type="url" placeholder="https://example.com/webhooks/surepesa" value={url} onChange={e=>setUrl(e.target.value)}/></label>{events.map(ev=><label className="check-row" key={ev}><input type="checkbox" checked={selected.includes(ev)} onChange={e=>setSelected(v=>e.target.checked?[...v,ev]:v.filter(x=>x!==ev))}/>{ev}</label>)}<button className="btn primary" disabled={!selected.length}>Create webhook</button></form></div>}</>;
}

function Unavailable({ title, detail }: { title: string; detail: string }) {
  return <section className="workspace-card unavailable"><span className="feature-icon">✦</span><h2>{title}</h2><p>{detail}</p><span className="pill warn">Not enabled yet</span></section>;
}
