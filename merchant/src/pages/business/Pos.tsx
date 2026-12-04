import { FormEvent, useCallback, useEffect, useState } from 'react';
import { QRCodeSVG } from 'qrcode.react';
import { business, Outlet, PaymentIntent, PosDevice } from '../../lib/business';
import { CopyButton, Empty, Failed, Loading, Modal, SectionHead, Status, tzs, useAction, useLoad } from '../../components/ui';

const KIND_LABEL: Record<PosDevice['kind'], string> = { TERMINAL: 'Terminal', SMARTPHONE: 'Smartphone POS', PRINTED_QR: 'Printed QR' };

/** Outlets and POS devices, and the till screen: ring up a sale and let the customer scan. */
export function Pos({ businessId, canManage, onSignedOut }: { businessId: string; canManage: boolean; onSignedOut: () => void }) {
  const load = useCallback(() => business.outlets(businessId), [businessId]);
  const { data, error, reload } = useLoad(load, onSignedOut);
  const [charging, setCharging] = useState<PosDevice | null>(null);
  const [addingOutlet, setAddingOutlet] = useState(false);
  const [addingDevice, setAddingDevice] = useState<Outlet | null>(null);
  const act = useAction();

  return (
    <>
      <SectionHead
        title="Outlets & POS"
        sub="Each counter and device gets its own sales, so you always know which till took the money."
        action={canManage && <button className="btn primary" onClick={() => setAddingOutlet(true)}>New outlet</button>}
      />
      {error ? (
        <Failed error={error} onRetry={reload} />
      ) : !data ? (
        <Loading />
      ) : !data.length ? (
        <div className="card enter"><Empty title="No outlets yet">Add your first shop or counter, then the devices that take payments there.</Empty></div>
      ) : (
        data.map((o, i) => (
          <div key={o.id} className="card enter outlet" style={{ ['--i' as string]: i }}>
            <div className="card-head">
              <div>
                <h2>{o.name}</h2>
                <span className="muted small">{[o.region, o.address].filter(Boolean).join(' · ') || 'No address'}</span>
              </div>
              {canManage && <button className="btn sm" onClick={() => setAddingDevice(o)}>Add device</button>}
            </div>
            {o.devices.length ? (
              <ul className="device-list">
                {o.devices.map((d) => (
                  <li key={d.id} className={d.status !== 'ACTIVE' ? 'dim' : ''}>
                    <span className={`device-icon ${d.kind.toLowerCase()}`} aria-hidden />
                    <div className="device-name">
                      <b>{d.label}</b>
                      <span className="muted small">{KIND_LABEL[d.kind]}</span>
                    </div>
                    <Status value={d.status} />
                    <div className="row-actions">
                      {d.status === 'ACTIVE' && d.kind !== 'PRINTED_QR' && (
                        <button className="btn primary sm" onClick={() => setCharging(d)}>Charge</button>
                      )}
                      {canManage && d.status !== 'RETIRED' && (
                        <button
                          className="btn ghost sm"
                          disabled={act.busy}
                          onClick={() => void act.run(() => business.setDeviceStatus(businessId, d.id, d.status === 'ACTIVE' ? 'SUSPENDED' : 'ACTIVE')).then(reload)}
                        >
                          {d.status === 'ACTIVE' ? 'Suspend' : 'Resume'}
                        </button>
                      )}
                    </div>
                  </li>
                ))}
              </ul>
            ) : (
              <p className="muted">No devices at this outlet yet.</p>
            )}
          </div>
        ))
      )}
      {act.error && <p className="error" role="alert">{act.error}</p>}
      <Charge device={charging} businessId={businessId} onClose={() => setCharging(null)} />
      <NewOutlet open={addingOutlet} businessId={businessId} onClose={() => { setAddingOutlet(false); reload(); }} />
      <NewDevice outlet={addingDevice} businessId={businessId} onClose={() => { setAddingDevice(null); reload(); }} />
    </>
  );
}

/** The till: amount → QR and checkout link, then it watches the payment until it lands. */
function Charge({ device, businessId, onClose }: { device: PosDevice | null; businessId: string; onClose: () => void }) {
  const [amount, setAmount] = useState('');
  const [description, setDescription] = useState('');
  const [intent, setIntent] = useState<PaymentIntent | null>(null);
  const { busy, error, setError, run } = useAction();

  useEffect(() => {
    if (!intent || intent.status === 'SUCCEEDED' || intent.status === 'FAILED' || intent.status === 'EXPIRED' || intent.status === 'CANCELLED') return;
    const t = setTimeout(() => {
      business.intent(businessId, intent.id).then((i) => setIntent({ ...i, qrPayload: intent.qrPayload })).catch(() => undefined);
    }, 3000);
    return () => clearTimeout(t);
  }, [intent, businessId]);

  const close = () => {
    setAmount('');
    setDescription('');
    setIntent(null);
    setError(null);
    onClose();
  };

  async function submit(e: FormEvent) {
    e.preventDefault();
    if (!/^\d+$/.test(amount) || Number(amount) < 100) return setError('Enter an amount of at least TZS 100');
    const i = await run(() => business.posCharge(businessId, { deviceId: device!.id, amount, description: description.trim() || undefined }));
    if (i) setIntent(i);
  }

  const paid = intent?.status === 'SUCCEEDED';
  return (
    <Modal open={!!device} title={intent ? (paid ? 'Paid' : 'Waiting for the customer') : `Charge on ${device?.label ?? ''}`} onClose={close}>
      {!intent ? (
        <form onSubmit={submit} noValidate>
          <div className="field">
            <label htmlFor="pos-amount">Amount</label>
            <div className="input-wrap big">
              <span>TZS</span>
              <input id="pos-amount" inputMode="numeric" autoFocus placeholder="0" value={amount ? Number(amount).toLocaleString('en-US') : ''} onChange={(e) => setAmount(e.target.value.replace(/\D/g, '').slice(0, 9))} />
            </div>
          </div>
          <div className="field">
            <label htmlFor="pos-desc">Note (optional)</label>
            <input id="pos-desc" className="text-input" maxLength={140} placeholder="2 chips mayai, 1 soda" value={description} onChange={(e) => setDescription(e.target.value)} />
          </div>
          {error && <p className="error" role="alert">{error}</p>}
          <div className="dialog-actions">
            <button type="button" className="btn ghost" onClick={close}>Cancel</button>
            <button type="submit" className="btn primary" disabled={busy || !amount}>{busy ? 'Preparing…' : `Charge ${amount ? tzs(amount) : ''}`}</button>
          </div>
        </form>
      ) : (
        <div className="qr-result">
          {paid ? (
            <div className="paid-mark" aria-hidden>✓</div>
          ) : (
            <div className="qr-frame">
              <QRCodeSVG value={intent.qrPayload ?? intent.checkoutUrl} size={184} level="M" marginSize={0} bgColor="#ffffff" fgColor="#1d140e" title="Scan to pay" />
            </div>
          )}
          <div className="qr-amount num">{tzs(intent.amount, intent.currency)}</div>
          <p className="muted" style={{ margin: 0 }}>
            {paid ? `Received · ${intent.reference}` : <>Scan with any TANQR app, or open the link. <span className="live-dot" /> Watching for payment…</>}
          </p>
          {!paid && <div className="payload small">{intent.checkoutUrl}</div>}
          <div className="dialog-actions" style={{ width: '100%' }}>
            {!paid && <CopyButton text={intent.checkoutUrl} label="Copy link" />}
            <button type="button" className="btn primary" onClick={close}>{paid ? 'Next sale' : 'Close'}</button>
          </div>
        </div>
      )}
    </Modal>
  );
}

function NewOutlet({ open, businessId, onClose }: { open: boolean; businessId: string; onClose: () => void }) {
  const [name, setName] = useState('');
  const [region, setRegion] = useState('');
  const [address, setAddress] = useState('');
  const { busy, error, setError, run } = useAction();
  const close = () => {
    setName('');
    setRegion('');
    setAddress('');
    setError(null);
    onClose();
  };
  async function submit(e: FormEvent) {
    e.preventDefault();
    if (name.trim().length < 2) return setError('Enter the outlet name');
    if (await run(() => business.addOutlet(businessId, { name: name.trim(), region: region.trim() || undefined, address: address.trim() || undefined }))) close();
  }
  return (
    <Modal open={open} title="New outlet" onClose={close}>
      <form onSubmit={submit} noValidate>
        <div className="field"><label htmlFor="o-name">Name</label><input id="o-name" className="text-input" autoFocus maxLength={80} placeholder="Kariakoo counter" value={name} onChange={(e) => setName(e.target.value)} /></div>
        <div className="grid-2">
          <div className="field"><label htmlFor="o-region">Region</label><input id="o-region" className="text-input" maxLength={60} placeholder="Dar es Salaam" value={region} onChange={(e) => setRegion(e.target.value)} /></div>
          <div className="field"><label htmlFor="o-addr">Street</label><input id="o-addr" className="text-input" maxLength={160} value={address} onChange={(e) => setAddress(e.target.value)} /></div>
        </div>
        {error && <p className="error" role="alert">{error}</p>}
        <div className="dialog-actions">
          <button type="button" className="btn ghost" onClick={close}>Cancel</button>
          <button type="submit" className="btn primary" disabled={busy}>{busy ? 'Saving…' : 'Add outlet'}</button>
        </div>
      </form>
    </Modal>
  );
}

function NewDevice({ outlet, businessId, onClose }: { outlet: Outlet | null; businessId: string; onClose: () => void }) {
  const [label, setLabel] = useState('');
  const [kind, setKind] = useState<PosDevice['kind']>('SMARTPHONE');
  const { busy, error, setError, run } = useAction();
  const close = () => {
    setLabel('');
    setError(null);
    onClose();
  };
  async function submit(e: FormEvent) {
    e.preventDefault();
    if (label.trim().length < 2) return setError('Name the device, for example "Till 1"');
    if (await run(() => business.addDevice(businessId, { outletId: outlet!.id, kind, label: label.trim() }))) close();
  }
  return (
    <Modal open={!!outlet} title={`Add a device to ${outlet?.name ?? ''}`} onClose={close}>
      <form onSubmit={submit} noValidate>
        <div className="segmented" role="radiogroup" aria-label="Device type">
          {(Object.keys(KIND_LABEL) as PosDevice['kind'][]).map((k) => (
            <button type="button" key={k} className={kind === k ? 'on' : ''} onClick={() => setKind(k)}>{KIND_LABEL[k]}</button>
          ))}
        </div>
        <div className="field"><label htmlFor="d-label">Name</label><input id="d-label" className="text-input" autoFocus maxLength={60} placeholder="Till 1" value={label} onChange={(e) => setLabel(e.target.value)} /></div>
        {error && <p className="error" role="alert">{error}</p>}
        <div className="dialog-actions">
          <button type="button" className="btn ghost" onClick={close}>Cancel</button>
          <button type="submit" className="btn primary" disabled={busy}>{busy ? 'Adding…' : 'Add device'}</button>
        </div>
      </form>
    </Modal>
  );
}
