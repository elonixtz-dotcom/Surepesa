import { useEffect, useState } from 'react';
import type { FormEvent } from 'react';
import { DEMO, loadBusinessVerification, sampleMerchantVerification, saveBusinessIdentifier, submitBusinessVerification } from '../lib/api';
import type { BusinessVerification as Verification } from '../lib/api';

export function BusinessVerification({ businessId }: { businessId: string }) {
  return DEMO ? <SampleVerification businessId={businessId} /> : <ConnectedVerification businessId={businessId} />;
}

function SampleVerification({ businessId }: { businessId: string }) {
  const [status, setStatus] = useState(() => sampleMerchantVerification(businessId));
  const labels = { NOT_STARTED: 'Not submitted', PENDING: 'Awaiting sample review', APPROVED: 'Verified sample merchant' };

  return <section className="workspace-card prism-verification" style={{ padding: 24, maxWidth: 640 }}>
    <h2>Sample business verification</h2>
    <p role="status">{labels[status]}</p>
    <p className="muted">This demonstration uses a sample document. For connected accounts, an authorised reviewer in the Admin Portal reviews the submission and the decision appears here.</p>
    {status === 'NOT_STARTED' && <button className="btn prism-primary" onClick={() => setStatus(sampleMerchantVerification(businessId, 'submit'))}>Submit sample document</button>}
  </section>;
}

function ConnectedVerification({ businessId }: { businessId: string }) {
  const [data, setData] = useState<Verification | null>(null);
  const [error, setError] = useState('');
  const [busy, setBusy] = useState(false);
  const [version, setVersion] = useState(0);
  const [type, setType] = useState<'BUSINESS_REGISTRATION'|'TIN_CERTIFICATE'>('BUSINESS_REGISTRATION');
  const [identifier, setIdentifier] = useState('');
  const [file, setFile] = useState<File|null>(null);
  useEffect(()=>{
    let active = true;
    setData(null); setError('');
    loadBusinessVerification(businessId).then(d=>{if(active){setData(d);setIdentifier(d.registrationNo ?? '');}}).catch(e=>{if(active)setError(e instanceof Error?e.message:'Could not load verification');});
    return ()=>{active=false;};
  },[businessId,version]);
  async function submit(e: FormEvent) {
    e.preventDefault();
    if(!data || !file || !identifier.trim()) return;
    if(file.size>4*1024*1024 || !['image/jpeg','image/png','application/pdf'].includes(file.type)){setError('Choose a JPEG, PNG or PDF up to 4 MB.');return;}
    setBusy(true);setError('');
    try {
      const existing = type==='BUSINESS_REGISTRATION'?data.registrationNo:data.tin;
      if(identifier.trim()!==existing)await saveBusinessIdentifier(businessId,type==='BUSINESS_REGISTRATION'?{registrationNo:identifier.trim()}:{tin:identifier.trim()});
      await submitBusinessVerification(businessId,type,file);
      setFile(null);setVersion(v=>v+1);
    }catch(e){setError(e instanceof Error?e.message:'Could not submit verification');}
    finally{setBusy(false);}
  }
  return <div>
    <div className="page-heading"><div><h2>Business verification</h2><p className="muted">Submit your registered business details and a supporting document for review in the SurePesa Admin Portal.</p></div><button className="btn" disabled={busy} onClick={()=>{setType('BUSINESS_REGISTRATION');setVersion(v=>v+1);}}>Refresh status</button></div>
    {error&&<div className="notice-inline" role="alert">{error}</div>}
    {data?<section className="workspace-card prism-verification" style={{padding:24,maxWidth:640}}>
      <h3>{data.legalName}</h3><p>Verification: <strong>{data.kycStatus.replaceAll('_',' ')}</strong></p>
      {data.submission?.rejectionReason&&data.kycStatus==='REJECTED'&&<p className="notice-inline">Reviewer note: {data.submission.rejectionReason}</p>}
      {data.kycStatus==='PENDING'?<p>Your documents are awaiting Admin review. Refresh this page to check the decision.</p>:data.kycStatus==='APPROVED'?<p>Business verification approved.</p>:<form onSubmit={submit} style={{display:'grid',gap:14}}>
        <label>Document type<select className="text-input" disabled={busy} value={type} onChange={e=>{const value=e.target.value as typeof type;setType(value);setIdentifier((value==='BUSINESS_REGISTRATION'?data.registrationNo:data.tin)??'');}}><option value="BUSINESS_REGISTRATION">BRELA registration certificate</option><option value="TIN_CERTIFICATE">TIN certificate</option></select></label>
        <label>{type==='BUSINESS_REGISTRATION'?'BRELA registration number':'TIN'}<input className="text-input" required disabled={busy} value={identifier} onChange={e=>setIdentifier(e.target.value)}/></label>
        <label>Supporting document (JPEG, PNG or PDF, up to 4 MB)<input type="file" required disabled={busy} accept="image/jpeg,image/png,application/pdf" onChange={e=>setFile(e.target.files?.[0]??null)}/></label>
        <p className="muted">Documents are stored privately and shared only with authorized reviewers. This is a test environment; verification does not activate live payment rails.</p>
        <button className="btn prism-primary" disabled={busy||!file||!identifier.trim()}>{busy?'Submitting…':'Submit for review'}</button>
      </form>}
      {data.submission&&<p className="muted">Latest submission: {new Date(data.submission.submittedAt).toLocaleString('en-GB')}</p>}
    </section>:!error&&<p className="muted">Loading verification…</p>}
  </div>;
}
