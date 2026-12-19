import { Router } from 'express';

/**
 * Hosted checkout pages for external payers (no SurePesa account needed):
 *
 *   GET /checkout/:token       a payment intent (from the API, dashboard or POS)
 *   GET /checkout/l/:token     a reusable payment link (fixed or payer-entered amount)
 *
 * The page is static; it talks to the public JSON API under /v1/checkout. Assets are served
 * from this module (no inline script), so helmet's default CSP (script-src 'self') applies.
 */
export const hostedCheckoutRouter = Router();

const TOKEN = /^[A-Za-z0-9_-]{8,64}$/;

const page = (mode: 'intent' | 'link', token: string) => `<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<meta name="robots" content="noindex">
<meta name="theme-color" content="#1D140E">
<title>SurePesa Checkout</title>
<link rel="stylesheet" href="/checkout/assets/checkout.css">
<script src="/checkout/assets/checkout.js" defer></script>
</head>
<body data-mode="${mode}" data-token="${token}">
<main class="shell">
  <header class="brand"><span class="mark">S</span><span>SurePesa <b>Checkout</b></span><span class="pill sandbox">Sandbox</span></header>
  <section class="hero" id="hero">
    <div class="merchant"><span id="merchant">Loading…</span><span class="pill ok hidden" id="verified">✓ Verified business</span></div>
    <div class="amount" id="amount">&nbsp;</div>
    <div class="desc" id="desc"></div>
    <div class="meta" id="meta"></div>
  </section>
  <section class="card" id="panel" aria-live="polite">
    <div class="skeleton"></div><div class="skeleton short"></div>
  </section>
  <footer class="foot">
    Payments are processed by SurePesa. This is a test environment: no real money moves.
  </footer>
</main>
</body>
</html>`;

const CSS = `
:root{--ink:#1D140E;--ink2:#5A4A3F;--muted:#7A6A5E;--ground:#FBF7F3;--line:#F3EBE4;--border:#E6D8CD;--accent:#D9480F;--accent2:#FFD9C2;--ok:#127A4B;--okSoft:#E3F4EA;--bad:#B42318;--badSoft:#FDECEA;--warn:#9A5B00;--warnSoft:#FDF1DC}
*{box-sizing:border-box}html,body{margin:0}
body{font:15px/1.5 ui-sans-serif,system-ui,-apple-system,"Segoe UI",Roboto,sans-serif;color:var(--ink);background:var(--ground);min-height:100vh;-webkit-font-smoothing:antialiased}
.shell{max-width:440px;margin:0 auto;padding:20px 18px calc(28px + env(safe-area-inset-bottom))}
.brand{display:flex;align-items:center;gap:8px;font-size:14px;color:var(--ink2);margin-bottom:16px}
.brand b{color:var(--ink)}
.mark{width:28px;height:28px;border-radius:9px;background:var(--ink);color:var(--accent2);display:grid;place-items:center;font-weight:900}
.pill{display:inline-flex;align-items:center;gap:4px;padding:3px 10px;border-radius:999px;font-size:12px;font-weight:800}
.pill.sandbox{margin-left:auto;background:var(--warnSoft);color:var(--warn)}
.pill.ok{background:rgba(227,244,234,.14);color:#9FE3BD}
.hidden{display:none!important}
.hero{position:relative;overflow:hidden;border-radius:24px;padding:22px 22px 26px;background:radial-gradient(120% 90% at 100% 0%,#5a2a12 0%,var(--ink) 55%);color:#fff;box-shadow:0 18px 50px -20px rgba(217,72,15,.55)}
.hero:after{content:"";position:absolute;right:-60px;top:-60px;width:200px;height:200px;border-radius:50%;background:radial-gradient(circle,rgba(217,72,15,.55),transparent 70%);animation:breathe 3.6s ease-in-out infinite}
@keyframes breathe{50%{transform:scale(1.15);opacity:.7}}
@media (prefers-reduced-motion:reduce){.hero:after,.spinner{animation:none}}
.merchant{position:relative;z-index:1;display:flex;flex-wrap:wrap;align-items:center;gap:8px;font-weight:700;color:#FFE6D6}
.amount{position:relative;z-index:1;font-size:40px;font-weight:850;letter-spacing:-1.2px;margin-top:10px;font-variant-numeric:tabular-nums}
.amount small{font-size:18px;font-weight:700;opacity:.75;margin-right:6px}
.desc{position:relative;z-index:1;color:#FFE6D6;margin-top:2px}
.meta{position:relative;z-index:1;font-size:12px;color:rgba(255,230,214,.7);margin-top:12px}
.card{background:#fff;border-radius:20px;margin-top:-14px;position:relative;padding:22px;box-shadow:0 1px 0 var(--line),0 10px 30px -18px rgba(29,20,14,.25)}
h2{font-size:18px;margin:0 0 4px;letter-spacing:-.2px}
p.sub{margin:0 0 16px;color:var(--ink2);font-size:14px}
label{display:block;font-size:13px;font-weight:700;color:var(--ink2);margin:0 0 6px}
.field{display:flex;align-items:center;border:1.5px solid var(--border);border-radius:14px;background:#fff;transition:border-color .15s,box-shadow .15s}
.field:focus-within{border-color:var(--accent);box-shadow:0 0 0 4px #FDEBE0}
.field span{padding:0 4px 0 14px;color:var(--muted);font-weight:700}
input{flex:1;min-width:0;border:0;outline:0;background:transparent;font:inherit;font-size:17px;padding:14px 14px 14px 6px;color:var(--ink);font-variant-numeric:tabular-nums}
.hint{font-size:12.5px;color:var(--muted);margin-top:6px}
button{width:100%;margin-top:18px;border:0;border-radius:14px;padding:15px 18px;font:inherit;font-weight:800;font-size:16px;color:#fff;background:var(--accent);cursor:pointer;transition:transform .12s,filter .15s}
button:hover{filter:brightness(1.05)}button:active{transform:scale(.98)}
button[disabled]{opacity:.55;cursor:default;transform:none}
button.ghost{background:var(--line);color:var(--ink)}
.err{margin-top:12px;padding:12px 14px;border-radius:12px;background:var(--badSoft);color:var(--bad);font-size:14px}
.state{text-align:center;padding:10px 4px 4px}
.badge{width:72px;height:72px;border-radius:50%;display:grid;place-items:center;margin:4px auto 14px;font-size:34px;font-weight:900}
.badge.ok{background:var(--ok);color:#fff;animation:pop .5s cubic-bezier(.34,1.56,.64,1)}
.badge.bad{background:var(--badSoft);color:var(--bad)}
.badge.wait{background:#FDEBE0}
@keyframes pop{from{transform:scale(.6);opacity:0}}
.spinner{width:34px;height:34px;border-radius:50%;border:3.5px solid var(--accent2);border-top-color:var(--accent);animation:spin .9s linear infinite}
@keyframes spin{to{transform:rotate(360deg)}}
.rows{margin:16px 0 0;padding:0;list-style:none;text-align:left;border-top:1px solid var(--line)}
.rows li{display:flex;justify-content:space-between;gap:12px;padding:10px 0;border-bottom:1px solid var(--line);font-size:14px}
.rows li span:first-child{color:var(--ink2)}.rows li span:last-child{font-weight:700;text-align:right}
.app{margin-top:16px;padding:12px 14px;border-radius:12px;background:var(--ground);font-size:13px;color:var(--ink2)}
.skeleton{height:18px;border-radius:8px;background:linear-gradient(90deg,var(--line),#fff,var(--line));background-size:200% 100%;animation:sh 1.2s infinite;margin:8px 0}
.skeleton.short{width:60%}@keyframes sh{to{background-position:-200% 0}}
.backlink{display:block;margin-top:16px;color:var(--accent);font-weight:800;text-decoration:none}
.foot{text-align:center;font-size:12px;color:var(--muted);margin-top:18px}
`;

const JS = `(() => {
  'use strict';
  const body = document.body;
  let token = body.dataset.token;
  const mode = body.dataset.mode;
  const $ = (id) => document.getElementById(id);
  const panel = $('panel');
  let pollTimer = null;
  // A Diner bill returns the guest to their order once paid; only that same-site path is allowed.
  const back = (() => { const b = new URLSearchParams(location.search).get('back') || ''; return /^\\/diner\\/o\\/[0-9A-Z]{24}$/.test(b) ? b : ''; })();
  const backLink = () => back ? '<a class="backlink" href="' + back + '">Back to your order</a>' : '';

  const esc = (s) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
  const money = (amount, currency) => {
    const n = Number(amount);
    return '<small>' + esc(currency) + '</small>' + (Number.isFinite(n) ? n.toLocaleString('en-US', { maximumFractionDigits: 2 }) : esc(amount));
  };

  async function api(path, init) {
    const res = await fetch('/v1/checkout' + path, {
      ...init,
      headers: { 'content-type': 'application/json', accept: 'application/json' },
    });
    const data = await res.json().catch(() => ({}));
    if (!res.ok) throw new Error((data.error && data.error.message) || 'Something went wrong. Please try again.');
    return data;
  }

  function hero(s) {
    $('merchant').textContent = s.merchant.name;
    $('verified').classList.toggle('hidden', !s.merchant.verified);
    $('amount').innerHTML = s.amount == null ? '<small>' + esc(s.currency) + '</small>Any amount' : money(s.amount, s.currency);
    $('desc').textContent = s.description || s.title || '';
    $('meta').textContent = s.reference ? 'Reference ' + s.reference : '';
  }

  function failBox(msg) { return '<div class="err" role="alert">' + esc(msg) + '</div>'; }

  function payForm(s, error) {
    panel.innerHTML =
      '<h2>Pay with mobile money</h2><p class="sub">You will get a prompt on your phone to approve the payment.</p>' +
      '<form id="pay" novalidate><label for="phone">Mobile money number</label>' +
      '<div class="field"><span>+255</span><input id="phone" inputmode="numeric" autocomplete="tel-national" placeholder="7XX XXX XXX" maxlength="11" required></div>' +
      '<div class="hint">M-Pesa, Airtel Money, Mixx by Yas or HaloPesa (simulated). Numbers ending 0000 decline.</div>' +
      (error ? failBox(error) : '') +
      '<button id="go" type="submit">Pay ' + esc(s.currency) + ' ' + Number(s.amount).toLocaleString('en-US') + '</button></form>' +
      '<div class="app">Have SurePesa? Pay from your wallet in the app with merchant code <b>' + esc(s.merchant.merchantCode || '') + '</b>.</div>';
    const input = $('phone');
    input.addEventListener('input', () => { input.value = input.value.replace(/\\D/g, '').replace(/^0/, '').slice(0, 9); });
    $('pay').addEventListener('submit', async (e) => {
      e.preventDefault();
      const digits = input.value.replace(/\\D/g, '');
      if (!/^[67]\\d{8}$/.test(digits)) return payForm(s, 'Enter a Tanzanian mobile number, for example 712 345 678.');
      const btn = $('go'); btn.disabled = true; btn.textContent = 'Sending prompt…';
      try { render(await api('/' + encodeURIComponent(token) + '/mobile-money', { method: 'POST', body: JSON.stringify({ phone: '+255' + digits }) })); }
      catch (err) { payForm(s, err.message); }
    });
    input.focus();
  }

  function receipt(s) {
    return '<ul class="rows"><li><span>Paid to</span><span>' + esc(s.merchant.name) + '</span></li>' +
      '<li><span>Amount</span><span>' + esc(s.currency) + ' ' + Number(s.amount).toLocaleString('en-US') + '</span></li>' +
      '<li><span>Reference</span><span>' + esc(s.reference) + '</span></li>' +
      (s.payer ? '<li><span>From</span><span>' + esc(s.payer) + '</span></li>' : '') + '</ul>';
  }

  function render(s) {
    hero(s);
    clearTimeout(pollTimer);
    switch (s.status) {
      case 'CREATED': return payForm(s);
      case 'PENDING':
        panel.innerHTML = '<div class="state"><div class="badge wait"><div class="spinner"></div></div><h2>Approve on your phone</h2>' +
          '<p class="sub">Enter your mobile money PIN when the prompt appears. This page updates by itself.</p></div>';
        pollTimer = setTimeout(refresh, 3000);
        return;
      case 'SUCCEEDED':
        panel.innerHTML = '<div class="state"><div class="badge ok">✓</div><h2>Payment complete</h2><p class="sub">You can close this page. Keep the reference for your records.</p>' + receipt(s) + backLink() + '</div>';
        return;
      case 'FAILED':
        panel.innerHTML = '<div class="state"><div class="badge bad">!</div><h2>Payment not completed</h2><p class="sub">No money was taken. Ask the merchant for a new payment request to try again.</p></div>';
        return;
      default:
        panel.innerHTML = '<div class="state"><div class="badge bad">⌛</div><h2>' + (s.status === 'CANCELLED' ? 'Request cancelled' : 'This request has expired') + '</h2>' +
          '<p class="sub">Ask ' + esc(s.merchant.name) + ' for a new payment request.</p></div>';
    }
  }

  async function refresh() {
    try { render(await api('/' + encodeURIComponent(token))); }
    catch (err) { panel.innerHTML = failBox(err.message); }
  }

  async function startLink() {
    let link;
    try { link = await api('/links/' + encodeURIComponent(token)); }
    catch (err) { $('merchant').textContent = 'Payment link'; panel.innerHTML = failBox(err.message); return; }
    hero({ ...link, reference: null });
    if (!link.isActive) { panel.innerHTML = '<div class="state"><div class="badge bad">⌛</div><h2>This link is no longer active</h2><p class="sub">Ask ' + esc(link.merchant.name) + ' for a new link.</p></div>'; return; }
    const open = async (amount, btn) => {
      if (btn) { btn.disabled = true; btn.textContent = 'Preparing…'; }
      try {
        const s = await api('/links/' + encodeURIComponent(token), { method: 'POST', body: JSON.stringify(amount ? { amount } : {}) });
        token = s.checkoutToken;
        history.replaceState(null, '', '/checkout/' + encodeURIComponent(token));
        render(s);
      } catch (err) { panel.insertAdjacentHTML('beforeend', failBox(err.message)); if (btn) { btn.disabled = false; btn.textContent = 'Continue'; } }
    };
    if (link.amount != null) {
      panel.innerHTML = '<h2>Ready to pay</h2><p class="sub">' + esc(link.merchant.name) + ' set this amount. Next, you pay with mobile money.</p><button id="cont">Continue</button>';
      $('cont').addEventListener('click', (e) => open(undefined, e.currentTarget));
      return;
    }
    panel.innerHTML = '<h2>How much would you like to pay?</h2><p class="sub">Next, you pay with mobile money.</p>' +
      '<form id="amt"><label for="a">Amount</label><div class="field"><span>' + esc(link.currency) + '</span><input id="a" inputmode="decimal" placeholder="0" required></div>' +
      '<button id="cont" type="submit">Continue</button></form>';
    $('amt').addEventListener('submit', (e) => {
      e.preventDefault();
      const v = $('a').value.replace(/[,\\s]/g, '');
      if (!/^\\d+(\\.\\d{1,2})?$/.test(v) || Number(v) <= 0) { $('a').focus(); return; }
      open(v, $('cont'));
    });
  }

  if (mode === 'link') startLink(); else refresh();
})();`;

hostedCheckoutRouter.get('/assets/checkout.css', (_req, res) => {
  res.type('text/css').set('Cache-Control', 'public, max-age=300').send(CSS);
});

hostedCheckoutRouter.get('/assets/checkout.js', (_req, res) => {
  res.type('application/javascript').set('Cache-Control', 'public, max-age=300').send(JS);
});

const send = (mode: 'intent' | 'link') => (req: import('express').Request, res: import('express').Response) => {
  const token = String(req.params.token);
  if (!TOKEN.test(token)) {
    res.status(404).type('text/plain').send('Not found');
    return;
  }
  res.set({ 'Cache-Control': 'no-store', 'Referrer-Policy': 'no-referrer' }).type('html').send(page(mode, token));
};

hostedCheckoutRouter.get('/l/:token', send('link'));
hostedCheckoutRouter.get('/:token', send('intent'));
