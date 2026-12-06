import { useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import { api } from '../lib/api';
import { day, humanize, when } from '../lib/format';
import { Badge, ErrorBox, Loading, PageHead, ReasonModal, toast, useApi } from '../components/ui';
import { AccountStatusActions } from '../components/AccountStatus';

interface AutoDecision {
  rulesVersion: string;
  step: 'NIDA' | 'SELFIE';
  outcome: 'APPROVE' | 'REVIEW';
  tier: string | null;
  reasons: { code: string; detail: string }[];
  thresholds: { livenessPass: number; faceMatchPass: number };
  autoApproveEnabled: boolean;
  evidence: { checkId: string; kind: string; provider: string; status: string; score: number | null; reasonCode: string | null; providerRef?: string | null }[];
  decidedAt: string;
  selfieDocumentId?: string;
}

const ACTION_LABEL: Record<string, string> = {
  KYC_AUTO_APPROVED: 'Approved automatically',
  KYC_AUTO_REFERRED: 'Sent to review by the engine',
  KYC_APPROVED: 'Approved by officer',
  KYC_REJECTED: 'Rejected by officer',
  KYC_APPROVAL_REVOKED: 'Automatic approval revoked',
  KYC_SUBMISSION_SUPERSEDED: 'Replaced by a newer attempt',
  USER_SUSPENDED: 'Account suspended',
  USER_REACTIVATION_REQUESTED: 'Reactivation requested',
  USER_REACTIVATION_DECLINED: 'Reactivation declined',
  USER_REACTIVATED: 'Account reactivated',
};

interface KycDetail {
  id: string;
  status: string;
  fullName: string;
  dateOfBirth: string | null;
  idType: string;
  idNumber: string;
  submittedAt: string;
  reviewedAt: string | null;
  reviewedBy: string | null;
  rejectionReason: string | null;
  customer: { id: string; name: string; phoneNumber: string | null; email: string | null; joinedAt: string; kycTier: string; status: string; suspendedAt: string | null } | null;
  autoDecision: AutoDecision | null;
  trail: { id: string; at: string; action: string; actor: string; reason: string | null }[];
  business: { id: string; tradingName: string; legalName: string; merchantCode: string } | null;
  documents: { id: string; type: string; mimeType: string; sizeBytes: number; sha256: string; url: string }[];
  stage: string;
  decisionSource: string | null;
  selfieAttempts: number;
  checks: {
    id: string;
    kind: string;
    provider: string;
    status: 'PASSED' | 'FAILED' | 'REVIEW' | 'ERROR';
    score: number | null;
    reasonCode: string | null;
    details: { registry?: Record<string, string | null>; otherUserId?: string } | null;
    createdAt: string;
  }[];
}

const CHECK_LABEL: Record<string, string> = {
  NIDA_LOOKUP: 'NIDA registry match',
  LIVENESS: 'Selfie liveness',
  FACE_MATCH: 'Face match to NIDA photo',
  DUPLICATE_IDENTITY: 'One identity per account',
};

const CHECK_TONE: Record<string, string> = { PASSED: 'APPROVED', FAILED: 'REJECTED', REVIEW: 'PENDING', ERROR: 'PENDING' };

export function KycDetailPage() {
  const { id } = useParams();
  const { data: k, error, loading, reload } = useApi(() => api<KycDetail>(`/kyc/${id}`), [id]);
  const [modal, setModal] = useState<'approve' | 'reject' | 'revoke' | null>(null);

  if (error != null) return <ErrorBox error={error} />;
  if (loading && !k) return <div className="card"><Loading rows={8} /></div>;
  if (!k) return null;

  const passedSelfie = ['LIVENESS', 'FACE_MATCH', 'NIDA_LOOKUP'].every((kind) => k.checks.filter((c) => c.kind === kind).at(-1)?.status === 'PASSED');
  const canRevoke = k.status === 'APPROVED' && k.decisionSource === 'AUTOMATED' && !!k.customer;
  const d = k.autoDecision;

  return (
    <>
      <PageHead
        title={`${k.business ? 'KYB' : 'KYC'} · ${k.fullName}`}
        subtitle={<><Badge value={k.status} /> Submitted {when(k.submittedAt)}</>}
        actions={
          <>
            {k.customer && <AccountStatusActions customer={k.customer} onChanged={reload} />}
            {canRevoke && <button className="btn danger" onClick={() => setModal('revoke')}>Revoke approval</button>}
            {k.status === 'PENDING' && (
              <>
                <button className="btn danger" onClick={() => setModal('reject')}>Reject</button>
                <button className="btn primary" onClick={() => setModal('approve')} disabled={k.documents.length === 0} title={k.documents.length === 0 ? 'No documents uploaded yet' : undefined}>
                  {k.business ? 'Approve business' : 'Approve identity'}
                </button>
              </>
            )}
          </>
        }
      />
      {k.customer?.status === 'SUSPENDED' && (
        <div className="alert bad" style={{ marginBottom: 16 }}>This customer's account is suspended{k.customer.suspendedAt ? ` since ${when(k.customer.suspendedAt)}` : ''}. They cannot move money.</div>
      )}
      {d && (
        <div className="card card-pad" style={{ marginBottom: 16 }}>
          <h2 style={{ marginBottom: 4 }}>Automatic decision</h2>
          <p className="muted" style={{ fontSize: 12, marginBottom: 12 }}>
            {d.outcome === 'APPROVE' ? `Approved at ${humanize(d.tier ?? '')}` : 'Sent to a person'} after the {d.step === 'NIDA' ? 'NIDA lookup' : 'selfie'} · {when(d.decidedAt)} · rules {d.rulesVersion} ·
            pass marks: liveness {d.thresholds.livenessPass}, face match {d.thresholds.faceMatchPass} · automatic approval {d.autoApproveEnabled ? 'on' : 'off'}
          </p>
          {d.reasons.length === 0
            ? <div className="alert good">Every rule was met: NIDA match, liveness and face match above the pass marks, NIN not used on another account, no provider errors.</div>
            : (
              <ul style={{ margin: 0, paddingLeft: 18 }}>
                {d.reasons.map((r) => <li key={r.code}><strong>{humanize(r.code)}</strong> — {r.detail}</li>)}
              </ul>
            )}
          <details style={{ marginTop: 12 }}>
            <summary className="muted" style={{ cursor: 'pointer', fontSize: 13 }}>Evidence the engine relied on</summary>
            <table className="table" style={{ marginTop: 8 }}>
              <thead><tr><th>Check</th><th>Result</th><th>Score</th><th>Provider</th><th>Provider reference</th><th>Check id</th></tr></thead>
              <tbody>
                {d.evidence.map((e) => (
                  <tr key={e.checkId}>
                    <td>{CHECK_LABEL[e.kind] ?? humanize(e.kind)}</td>
                    <td><Badge value={CHECK_TONE[e.status] ?? e.status} label={humanize(e.status)} /></td>
                    <td className="mono">{e.score ?? '—'}</td>
                    <td className="muted">{e.provider}</td>
                    <td className="mono">{e.providerRef ?? '—'}</td>
                    <td className="mono muted">{e.checkId.slice(0, 8)}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </details>
        </div>
      )}
      {k.status === 'PENDING' && k.documents.length === 0 && (
        <div className="alert warn" style={{ marginBottom: 16 }}>No documents have been uploaded. Approval is disabled until the customer uploads their ID.</div>
      )}
      {k.checks.length > 0 && (
        <div className="card card-pad" style={{ marginBottom: 16 }}>
          <h2 style={{ marginBottom: 4 }}>Automated checks</h2>
          <p className="muted" style={{ fontSize: 12, marginBottom: 12 }}>
            {humanize(k.stage)}{k.decisionSource ? ` · decided ${k.decisionSource.toLowerCase()}` : ''} · {k.selfieAttempts} selfie attempt{k.selfieAttempts === 1 ? '' : 's'}. Simulated providers in this environment.
          </p>
          <table className="table">
            <thead><tr><th>Check</th><th>Result</th><th>Score</th><th>Reason</th><th>Provider</th><th>When</th></tr></thead>
            <tbody>
              {k.checks.map((c) => (
                <tr key={c.id}>
                  <td>{CHECK_LABEL[c.kind] ?? humanize(c.kind)}</td>
                  <td><Badge value={CHECK_TONE[c.status] ?? c.status} label={humanize(c.status)} /></td>
                  <td className="mono">{c.score ?? '—'}</td>
                  <td>{c.reasonCode ? humanize(c.reasonCode) : '—'}{c.details?.otherUserId && <> · <Link to={`/customers/${c.details.otherUserId}`}>other account</Link></>}</td>
                  <td className="muted">{c.provider}</td>
                  <td className="muted">{when(c.createdAt)}</td>
                </tr>
              ))}
            </tbody>
          </table>
          {(() => {
            const reg = k.checks.filter((c) => c.kind === 'NIDA_LOOKUP' && c.details?.registry).at(-1)?.details?.registry;
            return reg ? (
              <dl className="kv" style={{ marginTop: 12 }}>
                <dt>NIDA name</dt><dd>{[reg.firstName, reg.middleName, reg.lastName].filter(Boolean).join(' ')}</dd>
                <dt>NIDA date of birth</dt><dd>{day(reg.dateOfBirth)}</dd>
                <dt>NIDA sex</dt><dd>{reg.sex}</dd>
              </dl>
            ) : null;
          })()}
        </div>
      )}
      <div className="grid cols-2">
        <div className="card card-pad">
          <h2 style={{ marginBottom: 12 }}>Declared details</h2>
          <dl className="kv">
            <dt>Full name</dt><dd>{k.fullName}</dd>
            <dt>Date of birth</dt><dd>{day(k.dateOfBirth)}</dd>
            <dt>ID type</dt><dd>{humanize(k.idType)}</dd>
            <dt>ID number</dt><dd className="mono">{k.idNumber}</dd>
            {k.business && <><dt>Business</dt><dd><Link to={`/merchants/${k.business.id}`}>{k.business.tradingName} · {k.business.merchantCode}</Link></dd></>}
            <dt>Customer</dt><dd>{k.customer ? <Link to={`/customers/${k.customer.id}`}>{k.customer.name}</Link> : '—'}</dd>
            <dt>Phone</dt><dd>{k.customer?.phoneNumber ?? '—'}</dd>
            <dt>Joined</dt><dd>{day(k.customer?.joinedAt)}</dd>
            {k.reviewedBy && (<><dt>Reviewed by</dt><dd>{k.reviewedBy} · {when(k.reviewedAt)}</dd></>)}
            {k.rejectionReason && (<><dt>Rejection reason</dt><dd>{k.rejectionReason}</dd></>)}
          </dl>
        </div>
        <div className="card card-pad">
          <h2 style={{ marginBottom: 12 }}>Documents</h2>
          {k.documents.length === 0 ? <p className="muted">Nothing uploaded.</p> : (
            <div className="grid cols-2">
              {k.documents.map((d) => (
                <a key={d.id} href={d.url} target="_blank" rel="noreferrer" className="note" style={{ color: 'inherit' }}>
                  {d.mimeType.startsWith('image/') ? (
                    <img src={d.url} alt={humanize(d.type)} style={{ width: '100%', height: 140, objectFit: 'contain', background: 'var(--surface)', borderRadius: 8 }} />
                  ) : <div className="empty">PDF</div>}
                  <div style={{ fontWeight: 600, marginTop: 6 }}>{humanize(d.type)}</div>
                  <div className="muted" style={{ fontSize: 12 }}>{(d.sizeBytes / 1024).toFixed(1)} KB · SHA-256 {d.sha256.slice(0, 12)}…</div>
                </a>
              ))}
            </div>
          )}
          <p className="muted" style={{ fontSize: 12, marginTop: 12 }}>Links expire after 5 minutes. Opening this page is recorded in the audit log.</p>
        </div>
      </div>
      <div className="card card-pad" style={{ marginTop: 16 }}>
        <h2 style={{ marginBottom: 12 }}>Decision history</h2>
        {k.trail.length === 0 ? <p className="muted">No decisions yet.</p> : (
          <ul className="timeline">
            {k.trail.map((t) => (
              <li key={t.id}>
                <strong>{ACTION_LABEL[t.action] ?? humanize(t.action)}</strong> · {t.actor} · <span className="muted">{when(t.at)}</span>
                {t.reason && <div className="muted">{t.reason}</div>}
              </li>
            ))}
          </ul>
        )}
      </div>
      {modal === 'approve' && (
        <ReasonModal
          title={k.business ? 'Approve business verification' : 'Approve identity verification'}
          description={k.business ? undefined : passedSelfie ? 'NIDA and selfie passed: the customer gets Tier 2 limits.' : 'Without a passed NIDA and selfie check the customer gets Tier 1 limits.'}
          label="Why are you approving? (recorded in the audit log)"
          confirmLabel="Approve"
          onConfirm={async (reason) => {
            await api(`/kyc/${k.id}/approve`, { method: 'POST', body: { reason } });
            toast(k.business ? 'Business verification approved.' : passedSelfie ? 'Approved at Tier 2.' : 'Approved at Tier 1.');
            reload();
          }}
          onClose={() => setModal(null)}
        />
      )}
      {(modal === 'reject' || modal === 'revoke') && (
        <ReasonModal
          title={modal === 'revoke' ? 'Revoke the automatic approval?' : k.business ? 'Reject business verification' : 'Reject identity verification'}
          description={modal === 'revoke'
            ? 'The customer loses their verification (back to Tier 0) and must verify again. To stop all money movement now, also suspend the account.'
            : 'The applicant will be asked to submit again. Be specific so they can fix it.'}
          label="Reason (the customer sees it; recorded in the audit log)"
          confirmLabel={modal === 'revoke' ? 'Revoke' : 'Reject'}
          danger
          onConfirm={async (reason) => {
            await api(`/kyc/${k.id}/reject`, { method: 'POST', body: { reason } });
            toast(modal === 'revoke' ? 'Approval revoked.' : 'Submission rejected.');
            reload();
          }}
          onClose={() => setModal(null)}
        />
      )}
    </>
  );
}
