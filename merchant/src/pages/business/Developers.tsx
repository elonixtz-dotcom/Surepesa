import { FormEvent, useCallback, useState } from 'react';
import { business, WebhookDelivery } from '../../lib/business';
import { Empty, Failed, Loading, Modal, OneTimeSecret, SectionHead, Status, useAction, useLoad, when } from '../../components/ui';

/** Sandbox API keys and webhook endpoints, with recent delivery attempts per endpoint. */
export function Developers({ businessId, onSignedOut }: { businessId: string; onSignedOut: () => void }) {
  const load = useCallback(() => Promise.all([business.apiKeys(businessId), business.webhooks(businessId)]), [businessId]);
  const { data, error, reload } = useLoad(load, onSignedOut);
  const [newKey, setNewKey] = useState(false);
  const [newHook, setNewHook] = useState(false);
  const [deliveriesFor, setDeliveriesFor] = useState<string | null>(null);
  const act = useAction();

  if (error) return <Failed error={error} onRetry={reload} />;
  if (!data) return <Loading />;
  const [keys, hooks] = data;

  return (
    <>
      <SectionHead title="Developers" sub="Accept payments from your own website or app. Everything here is sandbox: no real money moves." />
      <div className="card enter" style={{ ['--i' as string]: 1 }}>
        <div className="card-head">
          <h2>API keys</h2>
          <button className="btn sm" onClick={() => setNewKey(true)}>Create key</button>
        </div>
        {keys.items.length ? (
          <table className="table">
            <thead><tr><th>Name</th><th>Key</th><th>Scopes</th><th>Last used</th><th aria-label="Actions" /></tr></thead>
            <tbody>
              {keys.items.map((k) => (
                <tr key={k.id} className={k.revokedAt ? 'dim' : ''}>
                  <td><b>{k.name}</b><span className="sub">{k.environment.toLowerCase()}</span></td>
                  <td className="mono">{k.prefix}…</td>
                  <td className="small">{k.scopes.join(', ')}</td>
                  <td className="muted">{k.revokedAt ? <Status value="REVOKED" /> : when(k.lastUsedAt)}</td>
                  <td className="row-actions">
                    {!k.revokedAt && (
                      <button className="btn ghost sm" disabled={act.busy} onClick={() => void act.run(() => business.revokeApiKey(businessId, k.id)).then(reload)}>
                        Revoke
                      </button>
                    )}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        ) : (
          <Empty title="No API keys">Create a key to call the payment intents API from your server.</Empty>
        )}
      </div>

      <div className="card enter" style={{ ['--i' as string]: 2 }}>
        <div className="card-head">
          <h2>Webhooks</h2>
          <button className="btn sm" onClick={() => setNewHook(true)}>Add endpoint</button>
        </div>
        {hooks.items.length ? (
          <ul className="people">
            {hooks.items.map((h) => (
              <li key={h.id} className={h.isActive ? '' : 'dim'}>
                <div className="device-name">
                  <b className="mono">{h.url}</b>
                  <span className="muted small">{h.events.join(' · ')}</span>
                </div>
                <Status value={h.isActive ? 'ACTIVE' : 'INACTIVE'} label={h.isActive ? 'Active' : 'Disabled'} />
                <button className="btn ghost sm" onClick={() => setDeliveriesFor(h.id)}>Deliveries</button>
                {h.isActive && (
                  <button className="btn ghost sm" disabled={act.busy} onClick={() => void act.run(() => business.disableWebhook(businessId, h.id)).then(reload)}>
                    Disable
                  </button>
                )}
              </li>
            ))}
          </ul>
        ) : (
          <Empty title="No webhook endpoints">We sign every event so your server can check it came from SurePesa.</Empty>
        )}
      </div>
      {act.error && <p className="error" role="alert">{act.error}</p>}

      <NewKey open={newKey} businessId={businessId} scopes={keys.availableScopes} onClose={() => { setNewKey(false); reload(); }} />
      <NewHook open={newHook} businessId={businessId} events={hooks.availableEvents} onClose={() => { setNewHook(false); reload(); }} />
      <Deliveries businessId={businessId} endpointId={deliveriesFor} onClose={() => setDeliveriesFor(null)} />
    </>
  );
}

function Toggles({ options, value, onChange }: { options: string[]; value: string[]; onChange: (v: string[]) => void }) {
  return (
    <div className="toggles">
      {options.map((o) => (
        <label key={o} className="check">
          <input type="checkbox" checked={value.includes(o)} onChange={(e) => onChange(e.target.checked ? [...value, o] : value.filter((x) => x !== o))} />
          <span className="mono small">{o}</span>
        </label>
      ))}
    </div>
  );
}

function NewKey({ open, businessId, scopes, onClose }: { open: boolean; businessId: string; scopes: string[]; onClose: () => void }) {
  const [name, setName] = useState('');
  const [chosen, setChosen] = useState<string[]>(scopes);
  const [secret, setSecret] = useState<string | null>(null);
  const { busy, error, setError, run } = useAction();
  const close = () => {
    setName('');
    setSecret(null);
    setError(null);
    onClose();
  };
  async function submit(e: FormEvent) {
    e.preventDefault();
    if (name.trim().length < 2) return setError('Name the key after where it is used, for example "Website checkout"');
    if (!chosen.length) return setError('Choose at least one scope');
    const key = await run(() => business.createApiKey(businessId, { name: name.trim(), scopes: chosen }));
    if (key) setSecret(key.key);
  }
  return (
    <Modal open={open} title={secret ? 'Your new API key' : 'Create an API key'} onClose={close}>
      {secret ? (
        <>
          <OneTimeSecret label="Sandbox secret key." value={secret} />
          <div className="dialog-actions"><button className="btn primary" onClick={close}>I have saved it</button></div>
        </>
      ) : (
        <form onSubmit={submit} noValidate>
          <div className="field"><label htmlFor="k-name">Name</label><input id="k-name" className="text-input" autoFocus maxLength={60} placeholder="Website checkout" value={name} onChange={(e) => setName(e.target.value)} /></div>
          <Toggles options={scopes} value={chosen} onChange={setChosen} />
          {error && <p className="error" role="alert">{error}</p>}
          <div className="dialog-actions">
            <button type="button" className="btn ghost" onClick={close}>Cancel</button>
            <button type="submit" className="btn primary" disabled={busy}>{busy ? 'Creating…' : 'Create key'}</button>
          </div>
        </form>
      )}
    </Modal>
  );
}

function NewHook({ open, businessId, events, onClose }: { open: boolean; businessId: string; events: string[]; onClose: () => void }) {
  const [url, setUrl] = useState('');
  const [chosen, setChosen] = useState<string[]>(events.slice(0, 2));
  const [secret, setSecret] = useState<string | null>(null);
  const { busy, error, setError, run } = useAction();
  const close = () => {
    setUrl('');
    setSecret(null);
    setError(null);
    onClose();
  };
  async function submit(e: FormEvent) {
    e.preventDefault();
    if (!/^https:\/\/\S+$/.test(url.trim())) return setError('Use an https:// address your server listens on');
    if (!chosen.length) return setError('Choose at least one event');
    const hook = await run(() => business.createWebhook(businessId, { url: url.trim(), events: chosen }));
    if (hook) setSecret(hook.secret);
  }
  return (
    <Modal open={open} title={secret ? 'Endpoint added' : 'Add a webhook endpoint'} onClose={close}>
      {secret ? (
        <>
          <OneTimeSecret label="Signing secret." value={secret} />
          <div className="dialog-actions"><button className="btn primary" onClick={close}>I have saved it</button></div>
        </>
      ) : (
        <form onSubmit={submit} noValidate>
          <div className="field"><label htmlFor="w-url">Endpoint URL</label><input id="w-url" className="text-input mono" autoFocus maxLength={500} placeholder="https://example.com/hooks/surepesa" value={url} onChange={(e) => setUrl(e.target.value)} /></div>
          <Toggles options={events} value={chosen} onChange={setChosen} />
          {error && <p className="error" role="alert">{error}</p>}
          <div className="dialog-actions">
            <button type="button" className="btn ghost" onClick={close}>Cancel</button>
            <button type="submit" className="btn primary" disabled={busy}>{busy ? 'Adding…' : 'Add endpoint'}</button>
          </div>
        </form>
      )}
    </Modal>
  );
}

function Deliveries({ businessId, endpointId, onClose }: { businessId: string; endpointId: string | null; onClose: () => void }) {
  const [items, setItems] = useState<WebhookDelivery[] | null>(null);
  const [loadedFor, setLoadedFor] = useState<string | null>(null);
  if (endpointId && loadedFor !== endpointId) {
    setLoadedFor(endpointId);
    setItems(null);
    business.deliveries(businessId, endpointId).then(setItems).catch(() => setItems([]));
  }
  return (
    <Modal open={!!endpointId} title="Recent deliveries" onClose={() => { setLoadedFor(null); onClose(); }}>
      {!items ? (
        <div className="skeleton" style={{ height: 60 }} />
      ) : !items.length ? (
        <p className="muted">No events sent to this endpoint yet.</p>
      ) : (
        <ul className="deliveries">
          {items.map((d) => (
            <li key={d.eventId}>
              <Status value={d.status} />
              <div>
                <b className="mono small">{d.eventType}</b>
                <span className="muted small">
                  {d.attempts} attempt{d.attempts === 1 ? '' : 's'}
                  {d.lastStatusCode ? ` · HTTP ${d.lastStatusCode}` : ''}
                  {d.lastError ? ` · ${d.lastError}` : ''}
                  {d.deliveredAt ? ` · delivered ${when(d.deliveredAt)}` : d.nextAttemptAt ? ` · retry ${when(d.nextAttemptAt)}` : ''}
                </span>
              </div>
            </li>
          ))}
        </ul>
      )}
    </Modal>
  );
}
