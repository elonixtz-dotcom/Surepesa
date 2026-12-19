import { Router } from 'express';

/**
 * SurePesa Diner guest pages (no account needed):
 *
 *   GET /diner/t/:qr      the table QR lands here: restaurant welcome, menu, basket, send order
 *   GET /diner/o/:token   the guest's order: status, server-timed countdown, then the bill
 *
 * Static pages that talk to /v1/diner; they share the hosted checkout's stylesheet so the guest
 * sees one consistent SurePesa look from menu to receipt. No inline script (helmet CSP applies).
 */
export const dinerPageRouter = Router();

const TOKEN = /^[0-9A-Z]{24}$/;

const page = (mode: 'table' | 'order', token: string) => `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="robots" content="noindex">
<meta name="theme-color" content="#1D140E">
<title>SurePesa Diner</title>
<link rel="stylesheet" href="/checkout/assets/checkout.css">
<link rel="stylesheet" href="/diner/assets/diner.css">
<script src="/diner/assets/diner.js" defer></script>
</head>
<body data-mode="${mode}" data-token="${token}">
<main class="shell">
  <header class="brand"><span class="mark">S</span><span>SurePesa <b>Diner</b></span><span class="pill sandbox">Test mode</span></header>
  <section class="hero" id="hero">
    <div class="merchant"><span id="merchant">Loading…</span><span class="pill ok hidden" id="verified">✓ Verified business</span></div>
    <div class="amount" id="amount">&nbsp;</div>
    <div class="desc" id="desc"></div>
  </section>
  <section class="card" id="panel" aria-live="polite">
    <div class="skeleton"></div><div class="skeleton short"></div>
  </section>
  <footer class="foot">Orders and payments are handled by SurePesa. Test mode: no real money moves.</footer>
</main>
<div class="basket hidden" id="basket"><button id="review" type="button"></button></div>
</body>
</html>`;

const CSS = `
.cats{display:flex;gap:8px;overflow-x:auto;margin:-4px -4px 14px;padding:4px;scrollbar-width:none}
.cats::-webkit-scrollbar{display:none}
.cat{flex:none;width:auto;margin:0;padding:8px 14px;border-radius:999px;font-size:14px;font-weight:800;background:var(--line);color:var(--ink)}
.cat[aria-pressed="true"]{background:var(--ink);color:#fff}
.cat-title{font-size:13px;font-weight:800;letter-spacing:.06em;text-transform:uppercase;color:var(--muted);margin:18px 0 6px}
.items{list-style:none;margin:0;padding:0}
.item{display:flex;gap:12px;align-items:center;padding:12px 0;border-bottom:1px solid var(--line)}
.item:last-child{border-bottom:0}
.item img{width:64px;height:64px;border-radius:14px;object-fit:cover;flex:none;background:var(--line)}
.item .txt{flex:1;min-width:0}
.item b{display:block;font-size:15.5px}
.item small{display:block;color:var(--ink2);font-size:13px;line-height:1.35}
.item .price{font-weight:800;margin-top:4px;font-variant-numeric:tabular-nums}
.step{display:flex;align-items:center;gap:6px;flex:none}
.step button{width:36px;height:36px;margin:0;padding:0;border-radius:12px;font-size:20px;line-height:1}
.step button.minus{background:var(--line);color:var(--ink)}
.step span{min-width:18px;text-align:center;font-weight:800;font-variant-numeric:tabular-nums}
.basket{position:fixed;left:0;right:0;bottom:0;padding:12px 18px calc(12px + env(safe-area-inset-bottom));background:linear-gradient(transparent,var(--ground) 30%)}
.basket button{max-width:404px;display:block;margin:0 auto;box-shadow:0 10px 30px -12px rgba(217,72,15,.7)}
textarea{width:100%;min-height:72px;border:1.5px solid var(--border);border-radius:14px;padding:12px 14px;font:inherit;font-size:15px;color:var(--ink);resize:vertical}
textarea:focus{outline:0;border-color:var(--accent);box-shadow:0 0 0 4px #FDEBE0}
.track{list-style:none;margin:4px 0 18px;padding:0;display:grid;grid-template-columns:repeat(4,1fr);gap:6px}
.track li{text-align:center;font-size:12px;font-weight:700;color:var(--muted)}
.track li:before{content:"";display:block;height:6px;border-radius:6px;background:var(--line);margin-bottom:6px}
.track li.done{color:var(--ink)}.track li.done:before{background:var(--accent)}
.track li.now:before{background:linear-gradient(90deg,var(--accent),var(--accent2));animation:sh 1.2s infinite;background-size:200% 100%}
.clock{font-size:44px;font-weight:850;letter-spacing:-1px;text-align:center;font-variant-numeric:tabular-nums;margin:4px 0}
.clock.over{color:var(--warn)}
.notice{margin:0 0 14px;padding:12px 14px;border-radius:12px;background:var(--warnSoft);color:var(--warn);font-size:14px}
.notice a{color:inherit;font-weight:800}
.total{display:flex;justify-content:space-between;font-size:17px;font-weight:850;padding-top:12px}
a.btnlink{display:block;text-align:center;margin-top:14px;color:var(--accent);font-weight:800;text-decoration:none}
@media (prefers-reduced-motion:reduce){.track li.now:before{animation:none}}
`;

const JS = `(() => {
  'use strict';
  const body = document.body;
  const token = body.dataset.token;
  const mode = body.dataset.mode;
  const $ = (id) => document.getElementById(id);
  const panel = $('panel');
  const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const fmt = (n) => Number(n).toLocaleString('en-US', { maximumFractionDigits: 2 });
  const money = (amount, currency) => esc(currency || 'TZS') + ' ' + fmt(amount);
  const failBox = (msg) => '<div class="err" role="alert">' + esc(msg) + '</div>';
  const store = {
    get(k) { try { return localStorage.getItem(k); } catch { return null; } },
    set(k, v) { try { localStorage.setItem(k, v); } catch { /* private mode */ } },
  };

  async function api(path, init) {
    const res = await fetch('/v1/diner' + path, { ...init, headers: { 'content-type': 'application/json', accept: 'application/json' } });
    const data = await res.json().catch(() => ({}));
    if (!res.ok) throw new Error((data.error && data.error.message) || 'Something went wrong. Please try again.');
    return data;
  }

  // ───── table: menu → basket → send ─────
  async function startTable() {
    let data;
    try { data = await api('/tables/' + encodeURIComponent(token)); }
    catch (err) { $('merchant').textContent = 'SurePesa Diner'; panel.innerHTML = failBox(err.message); return; }
    $('merchant').textContent = data.restaurant.name;
    $('verified').classList.toggle('hidden', !data.restaurant.verified);
    $('amount').textContent = 'Karibu!';
    $('desc').textContent = data.table.label + ' · order from your phone, pay after you are served';

    const menu = data.menu;
    const qty = new Map();
    const cats = [...new Set(menu.map((m) => m.category))];
    let active = cats[0];
    const previous = store.get('diner:' + token);

    function total() { return menu.reduce((s, m) => s + (qty.get(m.id) || 0) * Number(m.price), 0); }
    function count() { let c = 0; qty.forEach((q) => { c += q; }); return c; }

    function basket() {
      const c = count();
      $('basket').classList.toggle('hidden', c === 0);
      $('review').textContent = 'Review order · ' + c + (c === 1 ? ' item' : ' items') + ' · ' + money(total(), 'TZS');
    }

    function renderMenu() {
      if (!menu.length) { panel.innerHTML = '<div class="state"><h2>The menu is being prepared</h2><p class="sub">Please ask a member of staff.</p></div>'; return; }
      const list = menu.filter((m) => m.category === active);
      panel.innerHTML =
        (previous ? '<p class="notice">You already sent an order from this table. <a href="/diner/o/' + encodeURIComponent(previous) + '">See its status</a></p>' : '') +
        '<div class="cats" role="group" aria-label="Menu sections">' + cats.map((c) => '<button class="cat" type="button" data-cat="' + esc(c) + '" aria-pressed="' + (c === active) + '">' + esc(c) + '</button>').join('') + '</div>' +
        '<ul class="items">' + list.map((m) => {
          const q = qty.get(m.id) || 0;
          return '<li class="item">' + (m.imageUrl ? '<img alt="" loading="lazy" src="' + esc(m.imageUrl) + '">' : '') +
            '<div class="txt"><b>' + esc(m.name) + '</b>' + (m.description ? '<small>' + esc(m.description) + '</small>' : '') + '<div class="price">' + money(m.price, m.currency) + '</div></div>' +
            '<div class="step">' + (q ? '<button class="minus" type="button" data-dec="' + m.id + '" aria-label="One less ' + esc(m.name) + '">−</button><span>' + q + '</span>' : '') +
            '<button type="button" data-inc="' + m.id + '" aria-label="Add ' + esc(m.name) + '">+</button></div></li>';
        }).join('') + '</ul>';
      basket();
    }

    panel.addEventListener('click', (e) => {
      const t = e.target.closest('button');
      if (!t) return;
      if (t.dataset.cat) { active = t.dataset.cat; renderMenu(); return; }
      if (t.dataset.inc) { qty.set(t.dataset.inc, Math.min(20, (qty.get(t.dataset.inc) || 0) + 1)); renderMenu(); return; }
      if (t.dataset.dec) { const q = (qty.get(t.dataset.dec) || 0) - 1; if (q > 0) qty.set(t.dataset.dec, q); else qty.delete(t.dataset.dec); renderMenu(); }
    });

    function renderReview(error) {
      $('basket').classList.add('hidden');
      const lines = menu.filter((m) => qty.get(m.id));
      panel.innerHTML = '<h2>Your order</h2><p class="sub">' + esc(data.table.label) + ' · you pay after the waiter serves you.</p>' +
        '<ul class="rows">' + lines.map((m) => '<li><span>' + qty.get(m.id) + ' × ' + esc(m.name) + '</span><span>' + money(qty.get(m.id) * Number(m.price), m.currency) + '</span></li>').join('') + '</ul>' +
        '<div class="total"><span>Total</span><span>' + money(total(), 'TZS') + '</span></div>' +
        '<label for="note" style="margin-top:16px">Anything the kitchen should know? (optional)</label><textarea id="note" maxlength="280" placeholder="e.g. no chilli, extra ndimu">' + esc(store.get('diner-note:' + token) || '') + '</textarea>' +
        (error ? failBox(error) : '') +
        '<button id="send" type="button">Send order to the restaurant</button><button id="back" class="ghost" type="button">Back to the menu</button>';
      $('back').addEventListener('click', renderMenu);
      $('send').addEventListener('click', async (e) => {
        const btn = e.currentTarget; btn.disabled = true; btn.textContent = 'Sending…';
        try {
          const note = $('note').value.trim();
          const order = await api('/tables/' + encodeURIComponent(token) + '/orders', { method: 'POST', body: JSON.stringify({ items: lines.map((m) => ({ menuItemId: m.id, quantity: qty.get(m.id) })), ...(note ? { note } : {}) }) });
          store.set('diner:' + token, order.guestToken);
          location.assign('/diner/o/' + encodeURIComponent(order.guestToken));
        } catch (err) { renderReview(err.message); }
      });
    }
    $('review').addEventListener('click', () => renderReview());
    renderMenu();
  }

  // ───── order: status → countdown → bill → receipt ─────
  let timer = null, tick = null, skew = 0;
  const STEPS = [['PLACED', 'Sent'], ['CONFIRMED', 'Confirmed'], ['SERVED', 'Served'], ['PAID', 'Paid']];

  function track(status) {
    const at = STEPS.findIndex((s) => s[0] === status);
    return '<ol class="track">' + STEPS.map((s, i) => '<li class="' + (i < at || status === 'PAID' ? 'done' : i === at ? 'done now' : '') + '">' + s[1] + '</li>').join('') + '</ol>';
  }
  function lines(o) {
    return '<ul class="rows">' + o.items.map((l) => '<li><span>' + l.quantity + ' × ' + esc(l.name) + '</span><span>' + money(l.lineTotal, o.currency) + '</span></li>').join('') + '</ul>' +
      '<div class="total"><span>Total</span><span>' + money(o.total, o.currency) + '</span></div>';
  }
  function countdown(o) {
    clearInterval(tick);
    const el = $('clock');
    if (!el || !o.readyBy) return;
    const end = new Date(o.readyBy).getTime();
    const draw = () => {
      const left = Math.round((end - (Date.now() + skew)) / 1000);
      const s = Math.abs(left);
      el.textContent = (left < 0 ? '+' : '') + Math.floor(s / 60) + ':' + String(s % 60).padStart(2, '0');
      el.classList.toggle('over', left < 0);
      $('clockhint').textContent = left < 0 ? 'Taking a little longer than estimated. Your waiter will bring it.' : 'Estimated time until your meal is served';
    };
    draw(); tick = setInterval(draw, 1000);
  }

  function renderOrder(o, error) {
    $('merchant').textContent = o.restaurant.name;
    $('amount').textContent = money(o.total, o.currency);
    $('desc').textContent = o.table.label + ' · order ' + o.reference;
    skew = new Date(o.serverNow).getTime() - Date.now();
    clearTimeout(timer);
    let html = track(o.status);
    switch (o.status) {
      case 'PLACED':
        html += '<div class="state"><div class="badge wait"><div class="spinner"></div></div><h2>Order sent</h2><p class="sub">Waiting for the restaurant to confirm it. This page updates by itself.</p></div>';
        break;
      case 'CONFIRMED':
        html += '<div class="state"><h2>The kitchen has your order</h2><div class="clock" id="clock">--:--</div><p class="sub" id="clockhint"></p></div>';
        break;
      case 'SERVED':
        html += '<div class="state"><div class="badge ok">✓</div><h2>Enjoy your meal</h2><p class="sub">Pay whenever you are ready. You will pay exactly the total below.</p></div>' +
          (error ? failBox(error) : '') + '<button id="pay" type="button">Pay bill · ' + money(o.total, o.currency) + '</button>';
        break;
      case 'PAID':
        html += '<div class="state"><div class="badge ok">✓</div><h2>Bill paid</h2><p class="sub">Asante! Show this screen to your waiter if asked.</p></div>' +
          '<ul class="rows"><li><span>Order</span><span>' + esc(o.reference) + '</span></li>' + (o.bill ? '<li><span>Payment</span><span>' + esc(o.bill.reference) + '</span></li>' : '') +
          '<li><span>Paid</span><span>' + new Date(o.paidAt).toLocaleString() + '</span></li></ul>';
        break;
      default:
        html += '<div class="state"><div class="badge bad">!</div><h2>Order cancelled</h2><p class="sub">' + esc(o.cancelReason || 'The restaurant cancelled this order.') + ' Nothing was charged.</p></div>';
    }
    html += '<h2 style="margin-top:18px">Your order</h2>' + lines(o) + (o.note ? '<p class="hint">Note: ' + esc(o.note) + '</p>' : '');
    panel.innerHTML = html;
    if (o.status === 'CONFIRMED') countdown(o);
    if (o.status === 'SERVED') $('pay').addEventListener('click', (e) => payBill(o, e.currentTarget));
    if (o.status !== 'PAID' && o.status !== 'CANCELLED') timer = setTimeout(refresh, 5000);
  }

  async function payBill(o, btn) {
    btn.disabled = true; btn.textContent = 'Opening the bill…'; paying = true;
    try {
      const r = await api('/orders/' + encodeURIComponent(token) + '/bill', { method: 'POST', body: '{}' });
      if (r.bill.status === 'SUCCEEDED') { refresh(); return; }
      location.assign('/checkout/' + encodeURIComponent(r.bill.checkoutToken) + '?back=' + encodeURIComponent('/diner/o/' + token));
    } catch (err) { paying = false; renderOrder(o, err.message); }
  }

  let shown = '', paying = false;
  async function refresh() {
    try {
      const o = await api('/orders/' + encodeURIComponent(token));
      // Redraw only when something changed, so a tap never lands on a button being replaced.
      const key = o.status + '|' + (o.bill ? o.bill.status : '');
      if ((key === shown && o.status === 'SERVED') || paying) { timer = setTimeout(refresh, 5000); return; }
      shown = key;
      renderOrder(o);
    }
    catch (err) { panel.innerHTML = failBox(err.message); timer = setTimeout(refresh, 8000); }
  }

  if (mode === 'table') startTable(); else refresh();
})();`;

dinerPageRouter.get('/assets/diner.css', (_req, res) => {
  res.type('text/css').set('Cache-Control', 'public, max-age=300').send(CSS);
});

dinerPageRouter.get('/assets/diner.js', (_req, res) => {
  res.type('application/javascript').set('Cache-Control', 'public, max-age=300').send(JS);
});

const send = (mode: 'table' | 'order') => (req: import('express').Request, res: import('express').Response) => {
  const token = String(req.params.token);
  if (!TOKEN.test(token)) {
    res.status(404).type('text/plain').send('Not found');
    return;
  }
  res.set({ 'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer' }).type('html').send(page(mode, token));
};

dinerPageRouter.get('/t/:token', send('table'));
dinerPageRouter.get('/o/:token', send('order'));
