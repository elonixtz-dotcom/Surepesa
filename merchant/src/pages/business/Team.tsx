import { FormEvent, useCallback, useState } from 'react';
import { business, MerchantRole } from '../../lib/business';
import { initials, titleCase } from '../../lib/format';
import { Failed, Loading, Modal, SectionHead, useAction, useLoad } from '../../components/ui';

const ROLES: { role: Exclude<MerchantRole, 'OWNER'>; title: string; text: string }[] = [
  { role: 'CASHIER', title: 'Cashier', text: 'Takes payments at one outlet. Sees only that outlet’s sales.' },
  { role: 'FINANCE', title: 'Finance', text: 'Sees every transaction, settlements and reports.' },
  { role: 'DEVELOPER', title: 'Developer', text: 'Manages sandbox API keys and webhooks. No access to money.' },
];

/** Team roles (owner only): who can take payments, see the books, or wire up the API. */
export function Team({ businessId, onSignedOut }: { businessId: string; onSignedOut: () => void }) {
  const loadTeam = useCallback(() => Promise.all([business.team(businessId), business.outlets(businessId)]), [businessId]);
  const { data, error, reload } = useLoad(loadTeam, onSignedOut);
  const [adding, setAdding] = useState(false);
  const act = useAction();

  return (
    <>
      <SectionHead
        title="Team"
        sub="Give each person only the access their job needs. Every action is recorded against their name."
        action={<button className="btn primary" onClick={() => setAdding(true)}>Add person</button>}
      />
      {error ? (
        <Failed error={error} onRetry={reload} />
      ) : !data ? (
        <Loading />
      ) : (
        <div className="card enter">
          <ul className="people">
            {data[0].map((m) => (
              <li key={m.userId}>
                <div className="avatar" aria-hidden>{initials(m.name)}</div>
                <div className="device-name">
                  <b>{titleCase(m.name) || m.phone || 'Invited member'}</b>
                  <span className="muted small">{m.phone}{m.outlet ? ` · ${m.outlet.name}` : ''}</span>
                </div>
                <span className={`role-tag ${m.role.toLowerCase()}`}>{titleCase(m.role)}</span>
                {m.role !== 'OWNER' && (
                  <button className="btn ghost sm" disabled={act.busy} onClick={() => void act.run(() => business.removeMember(businessId, m.userId)).then(reload)}>
                    Remove
                  </button>
                )}
              </li>
            ))}
          </ul>
          {act.error && <p className="error" role="alert">{act.error}</p>}
        </div>
      )}
      <AddMember open={adding} businessId={businessId} outlets={data?.[1] ?? []} onClose={() => { setAdding(false); reload(); }} />
    </>
  );
}

function AddMember({ open, businessId, outlets, onClose }: { open: boolean; businessId: string; outlets: { id: string; name: string }[]; onClose: () => void }) {
  const [phone, setPhone] = useState('');
  const [role, setRole] = useState<Exclude<MerchantRole, 'OWNER'>>('CASHIER');
  const [outletId, setOutletId] = useState('');
  const { busy, error, setError, run } = useAction();
  const close = () => {
    setPhone('');
    setError(null);
    onClose();
  };
  async function submit(e: FormEvent) {
    e.preventDefault();
    const digits = phone.replace(/\D/g, '').replace(/^0/, '').replace(/^255/, '');
    if (!/^[67]\d{8}$/.test(digits)) return setError('Enter their SurePesa phone number, for example 0712 345 678');
    if (role === 'CASHIER' && !outletId) return setError('Choose the outlet this cashier works at');
    const ok = await run(() => business.addMember(businessId, { phoneNumber: `+255${digits}`, role, outletId: role === 'CASHIER' ? outletId : undefined }));
    if (ok !== undefined) close();
  }
  return (
    <Modal open={open} title="Add a team member" onClose={close}>
      <form onSubmit={submit} noValidate>
        <div className="field">
          <label htmlFor="t-phone">Phone number</label>
          <div className="input-wrap"><span>+255</span><input id="t-phone" inputMode="tel" autoFocus placeholder="712 345 678" value={phone} onChange={(e) => setPhone(e.target.value)} /></div>
          <span className="hint">They need a SurePesa account with this number.</span>
        </div>
        <div className="role-picker" role="radiogroup" aria-label="Role">
          {ROLES.map((r) => (
            <button type="button" role="radio" aria-checked={role === r.role} key={r.role} className={role === r.role ? 'on' : ''} onClick={() => setRole(r.role)}>
              <b>{r.title}</b>
              <span>{r.text}</span>
            </button>
          ))}
        </div>
        {role === 'CASHIER' && (
          <div className="field">
            <label htmlFor="t-outlet">Outlet</label>
            <select id="t-outlet" className="text-input" value={outletId} onChange={(e) => setOutletId(e.target.value)}>
              <option value="">Choose…</option>
              {outlets.map((o) => <option key={o.id} value={o.id}>{o.name}</option>)}
            </select>
          </div>
        )}
        {error && <p className="error" role="alert">{error}</p>}
        <div className="dialog-actions">
          <button type="button" className="btn ghost" onClick={close}>Cancel</button>
          <button type="submit" className="btn primary" disabled={busy}>{busy ? 'Adding…' : 'Add person'}</button>
        </div>
      </form>
    </Modal>
  );
}
