import { FormEvent, useCallback, useState } from 'react';
import { business, IntentStatus, PaymentIntent } from '../../lib/business';
import { CopyButton, Empty, Failed, Loading, Modal, SectionHead, Status, tzs, useAction, useLoad, when } from '../../components/ui';

const FILTERS: { key: IntentStatus | undefined; label: string }[] = [
  { key: undefined, label: 'All' },
  { key: 'PENDING', label: 'Pending' },
  { key: 'SUCCEEDED', label: 'Paid' },
  { key: 'CREATED', label: 'Unpaid' },
  { key: 'FAILED', label: 'Failed' },
];

/** Payment requests: one hosted checkout link per sale or invoice, for customers on any network. */
export function Payments({ businessId, onSignedOut }: { businessId: string; onSignedOut: () => void }) {
  const [filter, setFilter] = useState<IntentStatus | undefined>();
  const [creating, setCreating] = useState(false);
  const load = useCallback(() => business.intents(businessId, filter), [businessId, filter]);
  const { data, error, reload } = useLoad(load, onSignedOut);
  const cancel = useAction();

  return (
    <>
      <SectionHead
        title="Payment requests"
        sub="Send a checkout link by WhatsApp or SMS. The customer pays from any mobile money network."
        action={<button className="btn primary" onClick={() => setCreating(true)}>New request</button>}
      />
      <div className="segmented filter-pills enter" role="tablist" aria-label="Filter by status">
        {FILTERS.map((f) => (
          <button key={f.label} role="tab" aria-selected={filter === f.key} className={filter === f.key ? 'on' : ''} onClick={() => setFilter(f.key)}>
            {f.label}
          </button>
        ))}
      </div>
      {error ? (
        <Failed error={error} onRetry={reload} />
      ) : !data ? (
        <Loading />
      ) : !data.length ? (
        <div className="card enter"><Empty title="No payment requests here">Create one and share the link with your customer.</Empty></div>
      ) : (
        <div className="card table-card enter">
          <table className="table">
            <thead>
              <tr><th>Request</th><th>Amount</th><th>Status</th><th>Created</th><th aria-label="Actions" /></tr>
            </thead>
            <tbody>
              {data.map((i) => (
                <tr key={i.id}>
                  <td>
                    <b>{i.description || i.reference}</b>
                    <span className="sub mono">{i.reference}{i.merchantReference ? ` · ${i.merchantReference}` : ''} · {i.channel.toLowerCase()}</span>
                  </td>
                  <td className="num">{tzs(i.amount, i.currency)}</td>
                  <td><Status value={i.status} label={i.status === 'CREATED' ? 'Unpaid' : i.status === 'SUCCEEDED' ? 'Paid' : undefined} /></td>
                  <td className="muted">{when(i.createdAt)}</td>
                  <td className="row-actions">
                    {(i.status === 'CREATED' || i.status === 'PENDING') && <CopyButton text={i.checkoutUrl} label="Copy link" />}
                    {i.status === 'CREATED' && (
                      <button className="btn ghost sm" disabled={cancel.busy} onClick={() => void cancel.run(() => business.cancelIntent(businessId, i.id)).then(reload)}>
                        Cancel
                      </button>
                    )}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
          {cancel.error && <p className="error" role="alert">{cancel.error}</p>}
        </div>
      )}
      <NewRequest open={creating} businessId={businessId} onClose={() => { setCreating(false); reload(); }} />
    </>
  );
}

function NewRequest({ open, businessId, onClose }: { open: boolean; businessId: string; onClose: () => void }) {
  const [amount, setAmount] = useState('');
  const [description, setDescription] = useState('');
  const [reference, setReference] = useState('');
  const [hours, setHours] = useState(24);
  const [result, setResult] = useState<PaymentIntent | null>(null);
  const { busy, error, setError, run } = useAction();

  const close = () => {
    setAmount('');
    setDescription('');
    setReference('');
    setResult(null);
    setError(null);
    onClose();
  };

  async function submit(e: FormEvent) {
    e.preventDefault();
    if (!/^\d+$/.test(amount) || Number(amount) < 100) return setError('Enter an amount of at least TZS 100');
    const intent = await run(() =>
      business.createIntent(businessId, {
        amount,
        description: description.trim() || undefined,
        merchantReference: reference.trim() || undefined,
        expiresInMinutes: hours * 60,
      }),
    );
    if (intent) setResult(intent);
  }

  return (
    <Modal open={open} title={result ? 'Request ready' : 'New payment request'} onClose={close}>
      {!result ? (
        <form onSubmit={submit} noValidate>
          <div className="field">
            <label htmlFor="pr-amount">Amount</label>
            <div className="input-wrap">
              <span>TZS</span>
              <input id="pr-amount" inputMode="numeric" autoFocus placeholder="0" value={amount ? Number(amount).toLocaleString('en-US') : ''} onChange={(e) => setAmount(e.target.value.replace(/\D/g, '').slice(0, 9))} />
            </div>
          </div>
          <div className="field">
            <label htmlFor="pr-desc">What is it for?</label>
            <input id="pr-desc" className="text-input" maxLength={140} placeholder="Order #1042 · 2 lunch boxes" value={description} onChange={(e) => setDescription(e.target.value)} />
          </div>
          <div className="grid-2">
            <div className="field">
              <label htmlFor="pr-ref">Your reference (optional)</label>
              <input id="pr-ref" className="text-input" maxLength={64} placeholder="INV-1042" value={reference} onChange={(e) => setReference(e.target.value)} />
            </div>
            <div className="field">
              <label htmlFor="pr-exp">Valid for</label>
              <select id="pr-exp" className="text-input" value={hours} onChange={(e) => setHours(Number(e.target.value))}>
                {[1, 24, 72, 168].map((h) => <option key={h} value={h}>{h < 24 ? `${h} hour` : `${h / 24} day${h > 24 ? 's' : ''}`}</option>)}
              </select>
            </div>
          </div>
          {error && <p className="error" role="alert">{error}</p>}
          <div className="dialog-actions">
            <button type="button" className="btn ghost" onClick={close}>Cancel</button>
            <button type="submit" className="btn primary" disabled={busy || !amount}>{busy ? 'Creating…' : 'Create request'}</button>
          </div>
        </form>
      ) : (
        <div className="qr-result">
          <div className="qr-amount num">{tzs(result.amount, result.currency)}</div>
          <p className="muted" style={{ margin: 0 }}>{result.reference} · expires {when(result.expiresAt)}</p>
          <div className="payload">{result.checkoutUrl}</div>
          <div className="dialog-actions" style={{ width: '100%' }}>
            <CopyButton text={result.checkoutUrl} label="Copy link" />
            <a className="btn" href={result.checkoutUrl} target="_blank" rel="noreferrer">Open</a>
            <button type="button" className="btn primary" onClick={close}>Done</button>
          </div>
        </div>
      )}
    </Modal>
  );
}
