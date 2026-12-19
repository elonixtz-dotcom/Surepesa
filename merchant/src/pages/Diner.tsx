import { useCallback, useEffect, useMemo, useState } from 'react';
import type { FormEvent } from 'react';
import { QRCodeSVG } from 'qrcode.react';
import {
  addDinerSampleMenu, createDinerMenuItem, createDinerTable, dinerOrderAction, loadDinerMenu, loadDinerOrders, loadDinerTables,
  setDinerTableActive, updateDinerMenuItem,
} from '../lib/api';
import type { DinerMenuItem, DinerOrder, DinerTable } from '../lib/api';

/**
 * SurePesa Diner restaurant workspace: one shared order from table QR to paid bill.
 *   Orders  new orders → confirm with an estimate → mark served → paid (via the gateway)
 *   Menu    the published menu guests see; sold-out switches for the floor
 *   Tables  one QR per table, printed and placed on the table
 */
type Tab = 'orders' | 'menu' | 'tables';

const tzs = (v: string) => `TZS ${Number(v).toLocaleString('en-US')}`;
const time = (v: string) => new Date(v).toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' });
const STATUS: Record<DinerOrder['status'], { label: string; cls: string }> = {
  PLACED: { label: 'New', cls: 'pill warn' },
  CONFIRMED: { label: 'In the kitchen', cls: 'pill' },
  SERVED: { label: 'Served · awaiting payment', cls: 'pill warn' },
  PAID: { label: 'Paid', cls: 'pill good' },
  CANCELLED: { label: 'Cancelled', cls: 'pill bad' },
};
const ESTIMATES = [10, 15, 20, 30, 45];

export function DinerPage({ businessId, businessName }: { businessId: string; businessName: string }) {
  const [tab, setTab] = useState<Tab>('orders');
  return <>
    <div className="page-heading"><div><h2>Restaurant orders</h2><p>Guests scan the QR on their table, order from the menu and pay through SurePesa after they are served.</p></div></div>
    <div className="segmented diner-tabs" role="tablist" aria-label="Diner">
      {(['orders', 'menu', 'tables'] as Tab[]).map(t => <button key={t} role="tab" aria-selected={tab === t} className={tab === t ? 'on' : ''} onClick={() => setTab(t)}>{t === 'orders' ? 'Orders' : t === 'menu' ? 'Menu' : 'Tables & QR'}</button>)}
    </div>
    {tab === 'orders' && <OrdersTab businessId={businessId} onSetup={setTab}/>}
    {tab === 'menu' && <MenuTab businessId={businessId}/>}
    {tab === 'tables' && <TablesTab businessId={businessId} businessName={businessName}/>}
  </>;
}

function ErrorNote({ value }: { value: string }) { return value ? <div className="workspace-error" role="alert">{value}</div> : null; }

// ─────────────────────── orders ───────────────────────

function OrdersTab({ businessId, onSetup }: { businessId: string; onSetup: (t: Tab) => void }) {
  const [orders, setOrders] = useState<DinerOrder[] | null>(null);
  const [skew, setSkew] = useState(0);
  const [error, setError] = useState('');
  const [busy, setBusy] = useState('');
  const [now, setNow] = useState(Date.now());
  const [setup, setSetup] = useState<{ menu: number; tables: number } | null>(null);

  const refresh = useCallback(() => loadDinerOrders(businessId).then(r => {
    setOrders(r.items);
    setSkew(new Date(r.serverNow).getTime() - Date.now());
    setError('');
  }).catch(e => setError(e.message)), [businessId]);

  useEffect(() => {
    refresh();
    Promise.all([loadDinerMenu(businessId), loadDinerTables(businessId)]).then(([m, t]) => setSetup({ menu: m.length, tables: t.length })).catch(() => undefined);
    const poll = setInterval(refresh, 5000);
    const tick = setInterval(() => setNow(Date.now()), 1000);
    return () => { clearInterval(poll); clearInterval(tick); };
  }, [businessId, refresh]);

  async function act(order: DinerOrder, action: 'confirm' | 'serve' | 'cancel', body: Record<string, unknown> = {}) {
    setBusy(order.id + action);
    try { await dinerOrderAction(businessId, order.id, action, body); await refresh(); }
    catch (e) { setError(e instanceof Error ? e.message : 'Could not update the order'); }
    finally { setBusy(''); }
  }

  const groups = useMemo(() => {
    const list = orders ?? [];
    return [
      { title: 'New orders', hint: 'Confirm with a service estimate. The guest sees the countdown.', items: list.filter(o => o.status === 'PLACED') },
      { title: 'In the kitchen', hint: 'Mark served only after the meal reaches the table.', items: list.filter(o => o.status === 'CONFIRMED') },
      { title: 'Served, awaiting payment', hint: 'The guest pays from their phone. This updates by itself.', items: list.filter(o => o.status === 'SERVED') },
      { title: 'Closed today', hint: '', items: list.filter(o => o.status === 'PAID' || o.status === 'CANCELLED') },
    ];
  }, [orders]);

  if (!orders) return error ? <ErrorNote value={error}/> : <p>Loading orders…</p>;
  const needsSetup = setup && (setup.menu === 0 || setup.tables === 0);
  const paidToday = (orders ?? []).filter(o => o.status === 'PAID').reduce((s, o) => s + Number(o.total), 0);

  return <>
    <ErrorNote value={error}/>
    {needsSetup && <div className="notice-inline" role="status">
      {setup!.menu === 0 ? 'Add your menu first. ' : ''}{setup!.tables === 0 ? 'Then create a table to get its QR code. ' : ''}
      <button className="btn sm" onClick={() => onSetup(setup!.menu === 0 ? 'menu' : 'tables')}>{setup!.menu === 0 ? 'Set up the menu' : 'Create a table'}</button>
    </div>}
    <div className="workspace-grid four diner-stats">
      <section className="workspace-card"><small>New</small><strong>{groups[0]!.items.length}</strong></section>
      <section className="workspace-card"><small>In the kitchen</small><strong>{groups[1]!.items.length}</strong></section>
      <section className="workspace-card"><small>Awaiting payment</small><strong>{groups[2]!.items.length}</strong></section>
      <section className="workspace-card"><small>Paid today</small><strong>{tzs(String(paidToday))}</strong></section>
    </div>
    {groups.map(g => g.items.length > 0 && <section className="diner-group" key={g.title}>
      <div className="diner-group-head"><h3>{g.title} <span className="muted">· {g.items.length}</span></h3>{g.hint && <small>{g.hint}</small>}</div>
      <div className="diner-orders">{g.items.map(o => <OrderCard key={o.id} order={o} now={now + skew} busy={busy} onAct={act}/>)}</div>
    </section>)}
    {orders.length === 0 && !needsSetup && <div className="workspace-empty"><span>◇</span><b>No orders in the last 24 hours</b><p>New table orders appear here within a few seconds.</p></div>}
  </>;
}

function OrderCard({ order, now, busy, onAct }: { order: DinerOrder; now: number; busy: string; onAct: (o: DinerOrder, a: 'confirm' | 'serve' | 'cancel', b?: Record<string, unknown>) => void }) {
  const [estimate, setEstimate] = useState(15);
  const left = order.readyBy ? Math.round((new Date(order.readyBy).getTime() - now) / 1000) : null;
  const clock = left === null ? '' : `${left < 0 ? '+' : ''}${Math.floor(Math.abs(left) / 60)}:${String(Math.abs(left) % 60).padStart(2, '0')}`;
  const s = STATUS[order.status];
  return <article className={`workspace-card diner-order ${order.status.toLowerCase()}`}>
    <header><div><b className="diner-table">{order.table.label}</b><small>{order.reference} · {time(order.placedAt)}</small></div><span className={s.cls}>{s.label}</span></header>
    <ul>{order.items.map(l => <li key={l.menuItemId}><span><b>{l.quantity}×</b> {l.name}</span><span>{tzs(l.lineTotal)}</span></li>)}</ul>
    {order.note && <p className="diner-note">“{order.note}”</p>}
    <div className="diner-total"><span>Total</span><b>{tzs(order.total)}</b></div>
    {order.status === 'CONFIRMED' && <div className={`diner-clock ${left !== null && left < 0 ? 'over' : ''}`} aria-label="Time to estimated service">{clock}<small>{left !== null && left < 0 ? 'past estimate' : 'until estimate'}</small></div>}
    {order.status === 'PLACED' && <div className="diner-actions">
      <label className="diner-estimate">Ready in
        <select value={estimate} onChange={e => setEstimate(Number(e.target.value))}>{ESTIMATES.map(m => <option key={m} value={m}>{m} min</option>)}</select>
      </label>
      <button className="btn primary sm" disabled={!!busy} onClick={() => onAct(order, 'confirm', { estimateMinutes: estimate })}>Confirm order</button>
      <button className="btn ghost sm" disabled={!!busy} onClick={() => { const reason = window.prompt('Why are you cancelling this order? The guest will see this.', 'Item not available'); if (reason && reason.trim().length >= 2) onAct(order, 'cancel', { reason: reason.trim() }); }}>Cancel</button>
    </div>}
    {order.status === 'CONFIRMED' && <div className="diner-actions">
      <button className="btn primary sm" disabled={!!busy} onClick={() => onAct(order, 'serve')}>Mark served</button>
    </div>}
    {order.status === 'PAID' && order.bill && <small className="muted">Payment {order.bill.reference} · {order.paidAt ? time(order.paidAt) : ''}</small>}
    {order.status === 'CANCELLED' && <small className="muted">{order.cancelReason}</small>}
  </article>;
}

// ─────────────────────── menu ───────────────────────

function MenuTab({ businessId }: { businessId: string }) {
  const [items, setItems] = useState<DinerMenuItem[] | null>(null);
  const [error, setError] = useState('');
  const [show, setShow] = useState(false);
  const [form, setForm] = useState({ name: '', category: '', price: '', description: '' });

  const refresh = useCallback(() => loadDinerMenu(businessId).then(setItems).catch(e => setError(e.message)), [businessId]);
  useEffect(() => { refresh(); }, [refresh]);

  async function create(e: FormEvent) {
    e.preventDefault();
    try {
      await createDinerMenuItem(businessId, { name: form.name, category: form.category, price: form.price, ...(form.description ? { description: form.description } : {}) });
      setShow(false); setForm({ name: '', category: form.category, price: '', description: '' }); refresh();
    } catch (err) { setError(err instanceof Error ? err.message : 'Could not add the item'); }
  }
  async function toggle(item: DinerMenuItem) {
    try { await updateDinerMenuItem(businessId, item.id, { isAvailable: !item.isAvailable }); refresh(); }
    catch (err) { setError(err instanceof Error ? err.message : 'Could not update the item'); }
  }

  if (!items) return error ? <ErrorNote value={error}/> : <p>Loading menu…</p>;
  const categories = [...new Set(items.map(i => i.category))];
  return <>
    <ErrorNote value={error}/>
    <div className="diner-toolbar"><span className="muted">{items.length} items · guests only see available items</span><button className="btn primary sm" onClick={() => setShow(true)}>＋ Add item</button></div>
    {items.length === 0 ? <div className="workspace-empty"><span>◇</span><b>No menu yet</b><p>Add your dishes, or start from a ready-made Tanzanian sample menu and edit it later.</p>
      <button className="btn" onClick={() => addDinerSampleMenu(businessId).then(setItems).catch(e => setError(e.message))}>Use the sample menu</button></div>
      : categories.map(c => <section className="workspace-card diner-menu-section" key={c}><h3>{c}</h3>
        <ul>{items.filter(i => i.category === c).map(i => <li key={i.id} className={i.isAvailable ? '' : 'sold-out'}>
          <span><b>{i.name}</b>{i.description && <small>{i.description}</small>}</span>
          <span className="diner-price">{tzs(i.price)}</span>
          <label className="diner-switch"><input type="checkbox" checked={i.isAvailable} onChange={() => toggle(i)}/>{i.isAvailable ? 'Available' : 'Sold out'}</label>
        </li>)}</ul></section>)}
    {show && <div className="workspace-modal-backdrop"><form className="workspace-modal" onSubmit={create}><button type="button" className="modal-x" onClick={() => setShow(false)}>×</button><h2>Add menu item</h2>
      <label>Name<input required minLength={2} maxLength={80} value={form.name} onChange={e => setForm({ ...form, name: e.target.value })}/></label>
      <label>Section<input required minLength={2} maxLength={40} list="diner-cats" placeholder="e.g. Mains" value={form.category} onChange={e => setForm({ ...form, category: e.target.value })}/><datalist id="diner-cats">{categories.map(c => <option key={c} value={c}/>)}</datalist></label>
      <label>Price (TZS)<input required inputMode="numeric" pattern="\d{1,9}" value={form.price} onChange={e => setForm({ ...form, price: e.target.value.replace(/\D/g, '') })}/></label>
      <label>Description (optional)<input maxLength={200} value={form.description} onChange={e => setForm({ ...form, description: e.target.value })}/></label>
      <button className="btn primary">Add to menu</button></form></div>}
  </>;
}

// ─────────────────────── tables ───────────────────────

function TablesTab({ businessId, businessName }: { businessId: string; businessName: string }) {
  const [items, setItems] = useState<DinerTable[] | null>(null);
  const [error, setError] = useState('');
  const [label, setLabel] = useState('');
  const refresh = useCallback(() => loadDinerTables(businessId).then(setItems).catch(e => setError(e.message)), [businessId]);
  useEffect(() => { refresh(); }, [refresh]);

  async function create(e: FormEvent) {
    e.preventDefault();
    try { await createDinerTable(businessId, label.trim()); setLabel(''); refresh(); }
    catch (err) { setError(err instanceof Error ? err.message : 'Could not create the table'); }
  }

  if (!items) return error ? <ErrorNote value={error}/> : <p>Loading tables…</p>;
  return <>
    <ErrorNote value={error}/>
    <form className="diner-toolbar" onSubmit={create}>
      <input aria-label="Table name" required maxLength={40} placeholder={`e.g. Table ${items.length + 1}`} value={label} onChange={e => setLabel(e.target.value)}/>
      <button className="btn primary sm">＋ Create table</button>
      {items.length > 0 && <button type="button" className="btn sm" onClick={() => window.print()}>Print QR codes</button>}
    </form>
    {items.length === 0 ? <div className="workspace-empty"><span>◇</span><b>No tables yet</b><p>Each table gets its own QR code, so orders arrive with the right table number.</p></div>
      : <div className="diner-qr-grid">{items.map(t => <section key={t.id} className={`workspace-card diner-qr ${t.isActive ? '' : 'inactive'}`}>
        <small className="diner-qr-brand">{businessName}</small>
        <QRCodeSVG value={t.url} size={156} level="M" marginSize={2}/>
        <b>{t.label}</b><small>Scan to see the menu and order</small>
        <div className="diner-qr-actions no-print">
          <a className="text-action" href={t.url} target="_blank" rel="noreferrer">Open as guest</a>
          <button className="text-action" onClick={() => setDinerTableActive(businessId, t.id, !t.isActive).then(refresh).catch(e => setError(e.message))}>{t.isActive ? 'Disable' : 'Enable'}</button>
        </div>
      </section>)}</div>}
  </>;
}
