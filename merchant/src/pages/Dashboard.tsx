import { useCallback, useEffect, useState } from 'react';
import { ApiError, DEMO, loadOverview, loadMerchantPaymentSources, saveBusinessPhone } from '../lib/api';
import { useLiveResource } from '../lib/useLiveResource';
import { firstPaymentSuggestionSkipped, requiredSetupSteps, skipFirstPaymentSuggestion } from '../lib/setup-preferences';
import { LiveStatus } from '../components/LiveStatus';
import { PaymentProviderMark, PaymentSourceBadge } from '../components/PaymentProviderMark';
import type { FormEvent } from 'react';
import { greeting, initials, relativeTime, short, splitMoney, titleCase } from '../lib/format';
import type { MerchantOverview, Money, OnboardingStep, Receipt } from '../lib/types';
import { RequestPaymentDialog } from '../components/RequestPaymentDialog';
import { Brand } from '../components/Brand';
import { CountUp } from '../components/Motion';

export function Dashboard({ onSignOut, businessId, canAcceptPayments, onOpenVerification, onOpenReports, onOpenMethods }: {
  onSignOut: () => void;
  businessId?: string;
  canAcceptPayments: boolean;
  onOpenVerification?: () => void;
  onOpenReports?: () => void;
  onOpenMethods?: () => void;
}) {
  const [requesting, setRequesting] = useState(false);
  const [editingDetails, setEditingDetails] = useState(false);
  const [example, setExample] = useState(() => new URLSearchParams(window.location.search).get('demo') ?? '');
  const closePayment = useCallback(() => setRequesting(false), []);

  const loadDashboard = useCallback(() => loadOverview(businessId), [businessId]);
  const { data, error, refresh: load, refreshing, updatedAt } = useLiveResource(`overview:${businessId ?? 'default'}`, loadDashboard);
  useEffect(() => {
    if (error instanceof ApiError && error.status === 401) onSignOut();
  }, [error, onSignOut]);
  useEffect(() => { setEditingDetails(false); }, [businessId]);

  if (error && !data) {
    return (
      <div className="shell">
        <Topbar />
        <div className="card empty enter">
          <h3>We couldn't load your dashboard</h3>
          <p>{error.message}</p>
          <button className="btn" onClick={load}>Try again</button>
        </div>
      </div>
    );
  }
  if (!data) return <Loading />;

  const { business, onboarding, stats } = data;
  const canRequestPayment = canAcceptPayments && business.kycStatus === 'APPROVED';
  const firstName = titleCase(data.owner.name).split(' ')[0];
  const requiredSteps = requiredSetupSteps(onboarding.steps);
  const requiredDone = requiredSteps.filter(step => step.done).length;
  const setupDone = requiredDone === requiredSteps.length;
  const firstPaymentDone = onboarding.steps.find(step => step.key === 'first_payment')?.done ?? false;

  return (
    <>
      {DEMO && businessId === 'demo' && <label className="prism-example-picker">
        Sample data
        <select value={example} onChange={event => {
          const value = event.target.value;
          const url = new URL(window.location.href);
          if (value) url.searchParams.set('demo', value);
          else url.searchParams.delete('demo');
          window.history.replaceState(window.history.state, '', url);
          setExample(value);
          load();
        }}>
          <option value="">Standard merchant</option>
          <option value="busy">Busy merchant</option>
          <option value="new">New merchant</option>
        </select>
      </label>}
      <div className="shell">
        <Topbar data={data} onSignOut={onSignOut} />

        <section className="hero prism-dashboard-hero prism-atmosphere enter">
          <div>
            <h1>{greeting()}, {firstName || 'there'}</h1>
            <p>{business.tradingName} · {new Date().toLocaleDateString('en-GB', { weekday: 'long', day: 'numeric', month: 'long' })}</p>
          </div>
          <div className="spacer" />
          <div className="hero-actions">
            <MerchantIdChip code={business.merchantCode} />
            {canRequestPayment && <button className="btn prism-primary" onClick={() => setRequesting(true)}>
              Request payment
            </button>}
          </div>
        </section>

        <div className="dashboard-live-row"><LiveStatus updatedAt={updatedAt} refreshing={refreshing} error={!!error}/><button className="text-action" onClick={load} disabled={refreshing}>Refresh now</button></div>
        {error && <p className="notice-inline" role="status">{error.message}. Showing the last confirmed dashboard update.</p>}

        {!setupDone && <Setup steps={requiredSteps} done={requiredDone} total={requiredSteps.length} onOpenVerification={onOpenVerification} onOpenDetails={() => setEditingDetails(true)} />}
        {editingDetails && <BusinessPhoneForm key={business.id} businessId={business.id} onClose={() => setEditingDetails(false)} onSaved={() => { setEditingDetails(false); load(); }} />}
        {canRequestPayment && !firstPaymentDone && <FirstPaymentSuggestion key={business.id} businessId={business.id} onRequest={()=>setRequesting(true)}/>}

        <section className="grid stats" aria-label="Last 30 days">
          <Stat i={1} lead label="Available balance" money={business.balance} foot={data.openPaymentRequests ? `${data.openPaymentRequests} open payment request${data.openPaymentRequests > 1 ? 's' : ''}` : 'Business wallet · test environment'} />
          <Stat i={2} label="Received, last 30 days" money={stats.volume30d} foot={<Trend now={stats.volume30d} prev={stats.volumePrev30d} />} />
          <Stat i={3} label="Payments, last 30 days" value={stats.payments30d.toLocaleString('en-US')} foot={stats.payments30d > 0 ? 'Confirmed receipts in this period' : 'No payments yet'} />
          <Stat
            i={4}
            label="Success rate"
            value={stats.successRate30d === null ? '—' : `${(stats.successRate30d * 100).toFixed(stats.successRate30d === 1 ? 0 : 1)}%`}
            foot={stats.successRate30d === null ? 'Shows after your first payment' : 'Of payment attempts, 30 days'}
          />
        </section>

        {businessId && onOpenReports && <PaymentSourcesSummary key={example} businessId={businessId} onOpenReports={onOpenReports}/>}

        <section className="grid split">
          <div className="card enter" style={{ ['--i' as string]: 5 }}>
            <div className="card-head">
              <h2>Last 14 days</h2>
              <span className="muted">{short(sum(data.daily.map((d) => d.volume)))} received</span>
            </div>
            <VolumeChart daily={data.daily} />
          </div>
          <div className="card enter" style={{ ['--i' as string]: 6 }}>
            <div className="card-head">
              <h2>Recent payments</h2>
            </div>
            {data.recent.length ? (
              <ul className="payments">{data.recent.map((p, i) => <PaymentRow key={p.reference} p={p} i={i} />)}</ul>
            ) : (
              <div className="empty">
                <h3>No payments yet</h3>
                {canRequestPayment ? <>
                  <p>Create a payment request or use a connected POS terminal to try a test payment. Your merchant payment ID is <b>{business.merchantCode}</b>.</p>
                  <button className="btn primary" onClick={() => setRequesting(true)}>Create your first request</button>
                </> : <p>Payment activity will appear here when your business can accept payments.</p>}
              </div>
            )}
          </div>
        </section>
        {onOpenMethods && <div className="dashboard-service-links"><button className="text-action" onClick={onOpenMethods}>Payment methods & payout account →</button><span>Payout account: not connected</span></div>}
      </div>

      <RequestPaymentDialog open={requesting && canRequestPayment} merchantCode={business.merchantCode} onClose={closePayment} />
    </>
  );
}

function Topbar({ data, onSignOut }: { data?: MerchantOverview; onSignOut?: () => void }) {
  return (
    <header className="topbar">
      <Brand />
      <div className="spacer" />
      {data && (
        <div className="account">
          <div className="account-name">
            <b>{titleCase(data.owner.name) || 'Merchant'}</b>
            <span>{data.business.legalName}</span>
          </div>
          <div className="avatar" aria-hidden>{initials(data.owner.name)}</div>
          {onSignOut && <button className="btn ghost sm" onClick={onSignOut}>Sign out</button>}
        </div>
      )}
    </header>
  );
}

function MerchantIdChip({ code }: { code: string }) {
  const [copied, setCopied] = useState(false);
  const [copyError, setCopyError] = useState('');
  useEffect(() => {
    if (!copied) return;
    const timer = window.setTimeout(() => setCopied(false), 1400);
    return () => window.clearTimeout(timer);
  }, [copied]);
  return (
    <div className="merchant-payment-id"><div className="chip">
      <span>Merchant payment ID</span> <code>{code}</code>
      <button
        className="btn ghost sm"
        aria-label={`Copy merchant payment ID ${code}`}
        onClick={async () => {
          setCopied(false);
          setCopyError('');
          try {
            await navigator.clipboard.writeText(code);
            setCopied(true);
          } catch {
            setCopyError('Copy unavailable. Select the ID and copy it manually.');
          }
        }}
      >
        {copied ? 'Copied' : 'Copy'}
      </button>
    </div><small role={copyError ? 'status' : undefined}>{copyError || 'Used in SUREPESA payment requests and QR codes.'}</small></div>
  );
}

function Setup({ steps, done, total, onOpenVerification, onOpenDetails }: { steps: OnboardingStep[]; done: number; total: number; onOpenVerification?: () => void; onOpenDetails: () => void }) {
  const next = steps.find((s) => !s.done && s.state !== 'PENDING');
  const waitingForReview = steps.every(step => step.done || (step.key === 'verification' && step.state === 'PENDING'));
  return (
    <section className="card setup enter" style={{ ['--i' as string]: 1 }} aria-labelledby="setup-title">
      <div>
        <h2 id="setup-title">{waitingForReview ? 'Business verification in review' : 'Finish setting up'}</h2>
        <p>{waitingForReview ? 'Your documents have been submitted. View the review status while you explore your workspace.' : 'Complete your business details and verification. Your first payment is optional and does not hold up setup.'}</p>
        <div className="segments" style={{ ['--n' as string]: total }} aria-hidden>
          {steps.map(s => <i key={s.key} className={s.done ? 'on' : ''} />)}
        </div>
        <div className="setup-count">{done} of {total} done</div>
      </div>
      <ol className="steps">
        {steps.map((s, i) => {
          const state = s.done ? 'done' : s === next ? 'next' : '';
          return (
            <li key={s.key} className={`step ${state}`}>
              <span className="step-icon" aria-hidden>{s.done ? '✓' : i + 1}</span>
              <div style={{ minWidth: 0 }}>
                <div className="step-title">{s.label}</div>
                <div className="step-detail">{s.detail}</div>
              </div>
              {s.key === 'verification' && !s.done && onOpenVerification ? (
                <button className="btn sm primary" onClick={onOpenVerification}>{s.state === 'PENDING' ? 'View status' : s.state === 'REJECTED' ? 'Review & resubmit' : 'Upload'}</button>
              ) : s.state === 'PENDING' ? (
                <span className="pill warn">In review</span>
              ) : s.state === 'REJECTED' ? (
                <span className="pill bad">Needs changes</span>
              ) : (
                !s.done && s.key === 'details' && <button className="btn sm primary" type="button" onClick={onOpenDetails}>Add details</button>
              )}
            </li>
          );
        })}
      </ol>
    </section>
  );
}

function FirstPaymentSuggestion({ businessId, onRequest }: { businessId: string; onRequest: () => void }) {
  const [skipped, setSkipped] = useState(() => firstPaymentSuggestionSkipped(businessId));
  if (skipped) return null;
  return <section className="card first-payment-suggestion" aria-labelledby="first-payment-title">
    <div><span className="eyebrow">OPTIONAL</span><h3 id="first-payment-title">Try your first payment</h3><p>Create a test request when you are ready. You can continue using the dashboard without making a payment.</p></div>
    <div className="first-payment-actions"><button className="btn sm primary" onClick={onRequest}>Request payment</button><button className="btn sm ghost" onClick={()=>{skipFirstPaymentSuggestion(businessId);setSkipped(true);}}>Skip for now</button></div>
  </section>;
}

function PaymentSourcesSummary({ businessId, onOpenReports }: { businessId: string; onOpenReports: () => void }) {
  const loadSources = useCallback(() => loadMerchantPaymentSources(businessId), [businessId]);
  const { data, error, busy, refresh } = useLiveResource(`dashboard-payment-sources:${businessId}`, loadSources, 15000);
  const shown = data?.sources.slice(0, 3) ?? [];
  const moneyLabel = (amount: string) => `TZS ${Number(amount).toLocaleString('en-US')}`;
  return <section className="card dashboard-source-summary" aria-labelledby="dashboard-sources-title">
    <div className="card-head"><div><h2 id="dashboard-sources-title">Payment sources</h2><p>{data ? `${data.period.from} – ${data.period.to} · Gross received` : 'Last 30 days · Gross received'}</p></div><button className="text-action" onClick={onOpenReports}>View report →</button></div>
    {busy ? <p className="muted">Loading source summary…</p> : data ? shown.length ? <div className="dashboard-source-rows">{shown.map(row=><div className="dashboard-source-row" key={row.key}><PaymentSourceBadge source={row.source}/><span>{row.settledCount.toLocaleString('en-US')} confirmed</span><strong>{moneyLabel(row.gross)}</strong></div>)}</div> : <div className="dashboard-source-empty"><div className="source-preview-brands" aria-label="Provider artwork preview"><PaymentProviderMark provider="mpesa"/><PaymentProviderMark provider="visa"/><PaymentProviderMark provider="crdb"/></div><p>No confirmed payments in this period. Reports shows provider cards and the breakdown as payments arrive.</p><span className="pill warn">Test environment</span></div> : <p className="muted">Payment sources could not be loaded. <button className="text-action" onClick={refresh}>Try again</button></p>}
    {error && data && <p className="source-summary-error" role="status">Source updates are interrupted. Showing the last confirmed report. <button className="text-action" onClick={refresh}>Retry</button></p>}
    {data && shown.length > 0 && <p className="source-summary-foot">{data.summary.settledCount.toLocaleString('en-US')} confirmed payments across {data.sources.length} recorded source{data.sources.length === 1 ? '' : 's'}. Refunds and net receipts are in Reports.</p>}
  </section>;
}

/** Contact details can be completed without touching the already-reviewed KYB identifiers. */
function BusinessPhoneForm({ businessId, onClose, onSaved }: { businessId: string; onClose: () => void; onSaved: () => void }) {
  const [phone, setPhone] = useState('');
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const digits = phone.replace(/[\s()-]/g, '');
  const normalized = digits.startsWith('+255') ? digits : digits.startsWith('255') ? '+' + digits : '+255' + digits.replace(/^0/, '');
  const valid = /^\+255[67]\d{8}$/.test(normalized);

  async function submit(e: FormEvent) {
    e.preventDefault();
    if (busy || !valid) return;
    setBusy(true);
    setError('');
    try {
      await saveBusinessPhone(businessId, normalized);
      onSaved();
    } catch (err) {
      setError(err instanceof Error ? err.message : 'Could not save business details');
    } finally {
      setBusy(false);
    }
  }

  return <section className="card" aria-labelledby="business-details-heading" style={{ marginBottom: 20 }}>
    <form onSubmit={submit}>
      <h2 id="business-details-heading">Business contact details</h2>
      <p className="muted">Add your business phone number. Your approved legal details and verification will not change.</p>
      <div className="field">
        <label htmlFor="business-contact-phone">Business mobile number</label>
        <input id="business-contact-phone" className="text-input" type="tel" autoComplete="tel" autoFocus placeholder="0712 345 678" value={phone} disabled={busy} onChange={e => setPhone(e.target.value)} required />
        <span className={phone && !valid ? 'hint bad' : 'hint'}>Enter a Tanzanian mobile number, e.g. 0712 345 678 or +255712345678.</span>
      </div>
      {error && <p className="form-error" role="alert">{error}</p>}
      <div className="form-actions">
        <button type="button" className="btn" disabled={busy} onClick={onClose}>Cancel</button>
        <button type="submit" className="btn primary" disabled={busy || !valid}>{busy ? 'Saving…' : 'Save details'}</button>
      </div>
    </form>
  </section>;
}

function Stat({ i, label, money, value, foot, lead }: { i: number; label: string; money?: Money; value?: string; foot?: React.ReactNode; lead?: boolean }) {
  const m = money ? splitMoney(money) : null;
  return (
    <div className={`card stat enter${lead ? ' lead' : ''}`} style={{ ['--i' as string]: i + 1 }}>
      <span className="stat-label">{label}</span>
      <span className="stat-value num">
        {m ? (<><small>{m.currency}</small><CountUp value={m.amount} delay={i * 80} /></>) : value !== undefined ? <CountUp value={value} delay={i * 80} /> : null}
      </span>
      {foot && <span className="stat-foot">{foot}</span>}
    </div>
  );
}

function Trend({ now, prev }: { now: Money; prev: Money }) {
  const a = Number(now.value);
  const b = Number(prev.value);
  if (!a && !b) return <>Nothing received yet</>;
  if (!b) return <>Your first month</>;
  const pct = ((a - b) / b) * 100;
  const up = pct >= 0;
  return (
    <span className={`trend ${up ? 'up' : 'down'}`}>
      {up ? '↑' : '↓'} {Math.abs(pct).toFixed(1)}% <span className="muted">vs previous 30 days</span>
    </span>
  );
}

function VolumeChart({ daily }: { daily: MerchantOverview['daily'] }) {
  const max = Math.max(...daily.map((d) => Number(d.volume.value)), 1);
  const label = (day: string) => new Date(`${day}T12:00:00`).toLocaleDateString('en-GB', { day: 'numeric', month: 'short' });
  return (
    <>
      <div className="chart" role="img" aria-label={`Daily amounts received over the last 14 days, highest ${short(daily.reduce((a, d) => (Number(d.volume.value) > Number(a.value) ? d.volume : a), daily[0]!.volume))}`}>
        {daily.map((d, i) => {
          const v = Number(d.volume.value);
          return (
            <div className="bar-col" key={d.day} tabIndex={0}>
              <div
                className={`bar${i === daily.length - 1 ? ' today' : ''}${v === 0 ? ' zero' : ''}`}
                style={{ height: `${Math.max((v / max) * 100, 2)}%`, ['--i' as string]: i }}
              />
              <span className="tip num">{label(d.day)} · {short(d.volume)} · {d.count} payment{d.count === 1 ? '' : 's'}</span>
            </div>
          );
        })}
      </div>
      <div className="chart-axis"><span>{label(daily[0]!.day)}</span><span>Today</span></div>
    </>
  );
}

function PaymentRow({ p, i }: { p: Receipt; i: number }) {
  const failed = p.status === 'FAILED';
  const name = titleCase(p.counterparty?.name) || 'Customer';
  return (
    <li className={`payment${failed ? ' failed' : ''}`} style={{ ['--i' as string]: i }}>
      <div className="avatar" aria-hidden>{initials(p.counterparty?.name)}</div>
      <div style={{ minWidth: 0 }}>
        <div className="payment-name">{name}</div>
        <div className="payment-meta">{relativeTime(p.createdAt)} · {p.reference}</div>
        {p.paymentSource && <PaymentSourceBadge className="recent-payment-source" source={p.paymentSource}/>}
      </div>
      <div className="payment-amount">
        <div className="num">{short(p.amount)}</div>
        {failed ? (
          <span className="pill bad">Failed</span>
        ) : p.refunded ? (
          <span className="pill warn">{short(p.refunded)} refunded</span>
        ) : p.status === 'REVERSED' ? (
          <span className="pill">Reversed</span>
        ) : p.status !== 'SUCCESS' ? (
          <span className="pill warn">{p.status === 'CANCELLED' ? 'Cancelled' : 'Pending'}</span>
        ) : null}
      </div>
    </li>
  );
}

function Loading() {
  return (
    <div className="shell" aria-busy="true">
      <Topbar />
      <div className="grid stats" style={{ marginTop: 92 }}>
        {[0, 1, 2, 3].map((i) => <div key={i} className="skeleton" />)}
      </div>
      <div className="grid split"><div className="skeleton" style={{ height: 280 }} /><div className="skeleton" style={{ height: 280 }} /></div>
    </div>
  );
}

function sum(values: Money[]): Money {
  const total = values.reduce((s, m) => s + Number(m.value), 0);
  return { value: total.toFixed(2), formatted: `TZS ${total.toLocaleString('en-US', { minimumFractionDigits: 2, maximumFractionDigits: 2 })}` };
}
