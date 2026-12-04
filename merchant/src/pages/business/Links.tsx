import { FormEvent, useCallback, useState } from 'react';
import { QRCodeSVG } from 'qrcode.react';
import { business } from '../../lib/business';
import { CopyButton, Empty, Failed, Loading, Modal, SectionHead, Status, tzs, useAction, useLoad, when } from '../../components/ui';

/** Reusable payment links: one link for a product, a fee or a tip jar, shared anywhere. */
export function Links({ businessId, canCreate, onSignedOut }: { businessId: string; canCreate: boolean; onSignedOut: () => void }) {
  const load = useCallback(() => business.links(businessId), [businessId]);
  const { data, error, reload } = useLoad(load, onSignedOut);
  const [creating, setCreating] = useState(false);
  const [qr, setQr] = useState<{ title: string; url: string } | null>(null);
  const act = useAction();

  return (
    <>
      <SectionHead
        title="Payment links"
        sub="One link you can share again and again: on Instagram, a poster, or your website."
        action={canCreate && <button className="btn primary" onClick={() => setCreating(true)}>New link</button>}
      />
      {error ? (
        <Failed error={error} onRetry={reload} />
      ) : !data ? (
        <Loading />
      ) : !data.length ? (
        <div className="card enter"><Empty title="No payment links yet">Create a link for a product, a monthly fee or a tip jar.</Empty></div>
      ) : (
        <div className="tile-grid">
          {data.map((l, i) => (
            <div key={l.id} className={`card tile enter${l.isActive ? '' : ' dim'}`} style={{ ['--i' as string]: i }}>
              <div className="tile-top">
                <Status value={l.isActive ? 'ACTIVE' : 'INACTIVE'} label={l.isActive ? (l.singleUse ? 'Single use' : 'Active') : 'Off'} />
                <span className="muted small">{when(l.createdAt)}</span>
              </div>
              <h3>{l.title}</h3>
              <div className="tile-amount num">{tzs(l.amount)}</div>
              <div className="payload small">{l.url}</div>
              <div className="tile-actions">
                <CopyButton text={l.url} label="Copy link" />
                <button className="btn ghost sm" onClick={() => setQr({ title: l.title, url: l.url })}>QR</button>
                {canCreate && l.isActive && (
                  <button className="btn ghost sm" disabled={act.busy} onClick={() => void act.run(() => business.deactivateLink(businessId, l.id)).then(reload)}>
                    Turn off
                  </button>
                )}
              </div>
            </div>
          ))}
        </div>
      )}
      {act.error && <p className="error" role="alert">{act.error}</p>}
      <NewLink open={creating} businessId={businessId} onClose={() => { setCreating(false); reload(); }} />
      <Modal open={!!qr} title={qr?.title ?? ''} onClose={() => setQr(null)}>
        {qr && (
          <div className="qr-result">
            <div className="qr-frame"><QRCodeSVG value={qr.url} size={184} level="M" marginSize={0} bgColor="#ffffff" fgColor="#1d140e" title={`Payment link QR for ${qr.title}`} /></div>
            <p className="muted" style={{ margin: 0 }}>Print it at your counter. Any phone camera opens the checkout.</p>
            <div className="dialog-actions" style={{ width: '100%' }}>
              <button className="btn primary" onClick={() => setQr(null)}>Done</button>
            </div>
          </div>
        )}
      </Modal>
    </>
  );
}

function NewLink({ open, businessId, onClose }: { open: boolean; businessId: string; onClose: () => void }) {
  const [title, setTitle] = useState('');
  const [amount, setAmount] = useState('');
  const [fixed, setFixed] = useState(true);
  const [singleUse, setSingleUse] = useState(false);
  const [url, setUrl] = useState<string | null>(null);
  const { busy, error, setError, run } = useAction();

  const close = () => {
    setTitle('');
    setAmount('');
    setUrl(null);
    setError(null);
    onClose();
  };

  async function submit(e: FormEvent) {
    e.preventDefault();
    if (title.trim().length < 2) return setError('Give the link a name customers will recognise');
    if (fixed && (!/^\d+$/.test(amount) || Number(amount) < 100)) return setError('Enter an amount of at least TZS 100');
    const link = await run(() => business.createLink(businessId, { title: title.trim(), amount: fixed ? amount : undefined, singleUse }));
    if (link) setUrl(link.url);
  }

  return (
    <Modal open={open} title={url ? 'Link ready' : 'New payment link'} onClose={close}>
      {!url ? (
        <form onSubmit={submit} noValidate>
          <div className="field">
            <label htmlFor="pl-title">Name</label>
            <input id="pl-title" className="text-input" autoFocus maxLength={120} placeholder="Weekly meal plan" value={title} onChange={(e) => setTitle(e.target.value)} />
          </div>
          <div className="segmented" role="radiogroup" aria-label="Amount">
            <button type="button" className={fixed ? 'on' : ''} onClick={() => setFixed(true)}>Fixed amount</button>
            <button type="button" className={!fixed ? 'on' : ''} onClick={() => setFixed(false)}>Customer chooses</button>
          </div>
          {fixed && (
            <div className="field">
              <label htmlFor="pl-amount">Amount</label>
              <div className="input-wrap">
                <span>TZS</span>
                <input id="pl-amount" inputMode="numeric" placeholder="0" value={amount ? Number(amount).toLocaleString('en-US') : ''} onChange={(e) => setAmount(e.target.value.replace(/\D/g, '').slice(0, 9))} />
              </div>
            </div>
          )}
          <label className="check">
            <input type="checkbox" checked={singleUse} onChange={(e) => setSingleUse(e.target.checked)} />
            <span>Works for one payment only</span>
          </label>
          {error && <p className="error" role="alert">{error}</p>}
          <div className="dialog-actions">
            <button type="button" className="btn ghost" onClick={close}>Cancel</button>
            <button type="submit" className="btn primary" disabled={busy}>{busy ? 'Creating…' : 'Create link'}</button>
          </div>
        </form>
      ) : (
        <div className="qr-result">
          <div className="payload">{url}</div>
          <div className="dialog-actions" style={{ width: '100%' }}>
            <CopyButton text={url} label="Copy link" />
            <button type="button" className="btn primary" onClick={close}>Done</button>
          </div>
        </div>
      )}
    </Modal>
  );
}
