import { useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import { api, Page, Txn } from '../lib/api';
import { useAuth } from '../lib/auth';
import { money, when } from '../lib/format';
import { Badge, Empty, ErrorBox, Loading, PageHead, Pager, ReasonModal, Stat, TxnTable, toast, useApi } from '../components/ui';

interface BusinessRow {
  id: string; tradingName: string; legalName: string; merchantCode: string; category: string | null; region: string | null;
  kycStatus: string; isActive: boolean; createdAt: string; owner: { id: string; name: string };
  _count: { outlets: number; posDevices: number; members: number };
}
interface BusinessList extends Page<BusinessRow> { summary: { businesses: number; pending: number; activeDevices: number } }
interface BusinessDetail extends BusinessRow {
  registrationNo: string | null; tin: string | null; phoneNumber: string | null; email: string | null; address: string | null;
  owner: BusinessRow['owner'] & { email: string | null; phoneNumber: string | null };
  outlets: { id: string; name: string; region: string | null; isActive: boolean }[];
  posDevices: { id: string; label: string; serial: string; kind: string; status: string; lastSeenAt: string | null; outlet: { name: string } }[];
  members: { id: string; role: string; userId: string; name: string; outlet: string | null }[];
  wallets: { id: string; currency: string; balance: string; status: string }[];
  verification: { id: string; status: string; submittedAt: string; reviewedAt: string | null; rejectionReason: string | null }[];
  paymentIntents: { id: string; reference: string; channel: string; status: string; amount: string; currencyCode: string; createdAt: string; transaction: { id: string; reference: string } | null; outlet: { name: string } | null; posDevice: { label: string } | null }[];
  transactions: Txn[]; integrations: { activeKeys: number; activeWebhooks: number };
}
export function MerchantsPage() {
  const [search, setSearch] = useState('');
  const [kyc, setKyc] = useState('');
  const [active, setActive] = useState('');
  const [page, setPage] = useState(1);
  const { data, error, loading, reload } = useApi(() => api<BusinessList>('/merchants?' + new URLSearchParams({ page: String(page), ...(search.trim() ? { q: search.trim() } : {}), ...(kyc ? { kyc } : {}), ...(active ? { active } : {}) })), [search, kyc, active, page]);
  return <>
    <PageHead title="Merchants" subtitle="Business registration, verification and payment acceptance oversight." actions={<button className="btn" onClick={reload}>Refresh</button>}/>
    {data && <div className="grid cols-3" style={{ marginBottom: 16 }}><Stat label="Registered businesses" value={data.summary.businesses}/><Stat label="Pending verification" value={data.summary.pending}/><Stat label="Active POS devices" value={data.summary.activeDevices}/></div>}
    <div className="card">
      <div className="card-pad toolbar"><input value={search} placeholder="Business name or merchant code" aria-label="Search businesses" onChange={e => { setSearch(e.target.value); setPage(1); }}/><select aria-label="Verification" value={kyc} onChange={e=>{setKyc(e.target.value);setPage(1);}}><option value="">All verification statuses</option>{['NOT_STARTED','PENDING','APPROVED','REJECTED'].map(x=><option key={x}>{x}</option>)}</select><select aria-label="Payment acceptance" value={active} onChange={e=>{setActive(e.target.value);setPage(1);}}><option value="">All businesses</option><option value="true">Active</option><option value="false">Paused</option></select></div>
      {error != null ? <ErrorBox error={error}/> : loading ? <Loading/> : data && (data.items.length ? <><div className="table-wrap"><table><thead><tr><th>Business</th><th>Owner</th><th>Region</th><th>Verification</th><th>Acceptance</th><th>POS / outlets</th></tr></thead><tbody>{data.items.map(b=><tr key={b.id}><td><Link to={'/merchants/'+b.id}>{b.tradingName}</Link><div className="mono muted">{b.merchantCode}</div></td><td>{b.owner.name}</td><td>{b.region ?? '—'}</td><td><Badge value={b.kycStatus}/></td><td><Badge value={b.isActive?'ACTIVE':'SUSPENDED'} label={b.isActive?'Active':'Paused'}/></td><td>{b._count.posDevices} / {b._count.outlets}</td></tr>)}</tbody></table></div><Pager page={data.page} pageSize={data.pageSize} total={data.total} onPage={setPage}/></> : <Empty>No businesses match.</Empty>)}
    </div>
  </>;
}
export function MerchantDetailPage() {
  const { id } = useParams();
  const { can } = useAuth();
  const { data: b, error, loading, reload } = useApi(() => api<BusinessDetail>('/merchants/'+id), [id]);
  const [changing, setChanging] = useState(false);
  if (error != null) return <ErrorBox error={error}/>;
  if (loading || !b) return <Loading/>;
  return <>
    <PageHead title={b.tradingName} subtitle={<>{b.merchantCode} · <Badge value={b.kycStatus}/> <Badge value={b.isActive?'ACTIVE':'SUSPENDED'} label={b.isActive?'Payment acceptance active':'Payment acceptance paused'}/></>} actions={<><Link to="/merchants" className="btn">Back</Link><button className="btn" onClick={reload}>Refresh</button>{can('customers:status') && <button className={b.isActive?'btn danger':'btn primary'} onClick={()=>setChanging(true)}>{b.isActive?'Pause payment acceptance':'Resume payment acceptance'}</button>}</>}/>
    <div className="grid cols-2" style={{marginBottom:16}}>
      <div className="card card-pad"><h2>Business information</h2><dl className="kv"><dt>Legal name</dt><dd>{b.legalName}</dd><dt>Owner</dt><dd><Link to={'/customers/'+b.owner.id}>{b.owner.name}</Link></dd><dt>Contact</dt><dd>{b.phoneNumber ?? b.email ?? '—'}</dd><dt>Category</dt><dd>{b.category ?? '—'}</dd><dt>Region / address</dt><dd>{[b.region,b.address].filter(Boolean).join(' · ') || '—'}</dd>{can('kyc:review') && <><dt>BRELA</dt><dd>{b.registrationNo ?? '—'}</dd><dt>TIN</dt><dd>{b.tin ?? '—'}</dd></>}<dt>Registered</dt><dd>{when(b.createdAt)}</dd></dl></div>
      <div className="card card-pad"><h2>Business wallets</h2><p className="muted">Internal ledger balances, not bank settlement.</p>{b.wallets.map(w=><div key={w.id} style={{marginTop:12}}><strong>{money(w.balance,w.currency)}</strong> <Badge value={w.status}/></div>)}<h2 style={{marginTop:20}}>Integrations</h2><p>{b.integrations.activeKeys} active API keys · {b.integrations.activeWebhooks} active webhook endpoints</p><p className="muted">Secrets are never exposed.</p></div>
    </div>
    {can('kyc:review') && <div className="card card-pad" style={{marginBottom:16}}><h2>Business verification</h2>{b.verification.length ? b.verification.map(v=><p key={v.id}><Link to={'/kyc/'+v.id}>Review submission</Link> · <Badge value={v.status}/> · {when(v.submittedAt)} {v.rejectionReason && ' · '+v.rejectionReason}</p>) : <Empty>No business verification submitted.</Empty>}</div>}
    <div className="grid cols-2" style={{marginBottom:16}}><div className="card card-pad"><h2>Outlets ({b._count.outlets})</h2>{b.outlets.length ? b.outlets.map(o=><p key={o.id}>{o.name} · {o.region ?? '—'} · <Badge value={o.isActive?'ACTIVE':'SUSPENDED'}/></p>):<Empty>No outlets.</Empty>}<h2 style={{marginTop:16}}>POS devices ({b._count.posDevices})</h2>{b.posDevices.length ? b.posDevices.map(d=><p key={d.id}>{d.label} · {d.outlet.name} · {d.kind} · <Badge value={d.status}/><small className="muted"> {d.serial}</small></p>):<Empty>No devices.</Empty>}</div><div className="card card-pad"><h2>Active team members</h2>{b.members.length ? b.members.map(m=><p key={m.id}><Link to={'/customers/'+m.userId}>{m.name}</Link> · {m.role} · {m.outlet ?? 'All assigned access'}</p>):<Empty>No additional team members.</Empty>}<p className="muted">Up to 100 records per operational list. Business owners manage daily access.</p></div></div>
    <div className="card" style={{marginBottom:16}}><div className="card-pad"><h2>Recent payment requests (up to 25)</h2></div><div className="table-wrap"><table><thead><tr><th>Request</th><th>Channel</th><th>Outlet / device</th><th>Amount</th><th>Status</th><th>Transaction</th></tr></thead><tbody>{b.paymentIntents.map(p=><tr key={p.id}><td>{p.reference}</td><td>{p.channel}</td><td>{p.outlet?.name ?? '—'} / {p.posDevice?.label ?? '—'}</td><td>{money(p.amount,p.currencyCode)}</td><td><Badge value={p.status}/></td><td>{p.transaction?<Link to={'/transactions/'+p.transaction.id}>{p.transaction.reference}</Link>:'—'}</td></tr>)}</tbody></table></div>{!b.paymentIntents.length&&<Empty>No payment requests.</Empty>}</div>
    <div className="card"><div className="card-pad"><h2>Recent business wallet transactions (up to 25)</h2></div><TxnTable items={b.transactions}/></div>
    {changing && <ReasonModal title={b.isActive?'Pause business payment acceptance':'Resume business payment acceptance'} description="This changes new payment acceptance only. It does not freeze the wallet, reverse payments or cancel in-flight settlements." label="Reason" confirmLabel={b.isActive?'Pause':'Resume'} danger={b.isActive} onClose={()=>setChanging(false)} onConfirm={async reason=>{await api('/merchants/'+b.id+'/status',{method:'POST',body:{isActive:!b.isActive,reason}});toast('Business status updated.');reload();}}/>}
  </>;
}
