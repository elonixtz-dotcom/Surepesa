import { useCallback, useState } from 'react';
import { business } from '../../lib/business';
import { Failed, Loading, SectionHead, tzs, useAction, useLoad } from '../../components/ui';

const iso = (d: Date) => d.toISOString().slice(0, 10);

/** Daily settlements (gross, refunds, net) and the transactions CSV for the accountant. */
export function Reports({ businessId, onSignedOut }: { businessId: string; onSignedOut: () => void }) {
  const load = useCallback(() => business.settlements(businessId), [businessId]);
  const { data, error, reload } = useLoad(load, onSignedOut);
  const [from, setFrom] = useState(iso(new Date(Date.now() - 30 * 86_400_000)));
  const [to, setTo] = useState(iso(new Date()));
  const csv = useAction();

  async function downloadCsv() {
    const blob = await csv.run(() => business.transactionsCsv(businessId, `${from}T00:00:00+03:00`, `${to}T23:59:59+03:00`));
    if (!blob) return;
    const url = URL.createObjectURL(blob);
    const a = Object.assign(document.createElement('a'), { href: url, download: `surepesa-transactions-${from}-to-${to}.csv` });
    a.click();
    URL.revokeObjectURL(url);
  }

  if (error) return <Failed error={error} onRetry={reload} />;
  if (!data) return <Loading />;
  const max = Math.max(1, ...data.days.map((d) => Number(d.gross)));
  const totals = data.days.reduce((t, d) => ({ net: t.net + Number(d.net), count: t.count + d.transactions }), { net: 0, count: 0 });

  return (
    <>
      <SectionHead title="Reports" sub="Settlements by day (Dar es Salaam time) and a full transaction export for your books." />
      <section className="grid stats two" aria-label="Summary">
        <div className="card stat lead enter" style={{ ['--i' as string]: 1 }}>
          <div className="stat-label">Wallet balance</div>
          <div className="stat-value num">{tzs(data.walletBalance)}</div>
          <div className="stat-foot">{data.settlementMode === 'SIMULATED' ? 'Sandbox: settlement to bank is simulated' : 'Settles daily'}</div>
        </div>
        <div className="card stat enter" style={{ ['--i' as string]: 2 }}>
          <div className="stat-label">Net, last 30 days</div>
          <div className="stat-value num">{tzs(String(totals.net))}</div>
          <div className="stat-foot">{totals.count.toLocaleString('en-US')} transactions</div>
        </div>
      </section>

      <div className="card enter" style={{ ['--i' as string]: 3 }}>
        <div className="card-head"><h2>Daily settlements</h2></div>
        {data.days.length ? (
          <table className="table">
            <thead><tr><th>Day</th><th>Gross</th><th>Refunds</th><th>Net</th><th aria-label="Share of busiest day" /></tr></thead>
            <tbody>
              {data.days.map((d) => (
                <tr key={d.day}>
                  <td>{new Date(`${d.day}T12:00:00`).toLocaleDateString('en-GB', { weekday: 'short', day: 'numeric', month: 'short' })}</td>
                  <td className="num">{tzs(d.gross)}</td>
                  <td className="num muted">{Number(d.refunds) ? `− ${tzs(d.refunds)}` : '—'}</td>
                  <td className="num"><b>{tzs(d.net)}</b></td>
                  <td className="bar-cell"><span style={{ ['--w' as string]: `${(Number(d.gross) / max) * 100}%` }} /></td>
                </tr>
              ))}
            </tbody>
          </table>
        ) : (
          <p className="muted">No settled payments in the last 30 days.</p>
        )}
      </div>

      <div className="card enter" style={{ ['--i' as string]: 4 }}>
        <div className="card-head"><h2>Export transactions</h2></div>
        <div className="export-row">
          <div className="field"><label htmlFor="r-from">From</label><input id="r-from" type="date" className="text-input" value={from} max={to} onChange={(e) => setFrom(e.target.value)} /></div>
          <div className="field"><label htmlFor="r-to">To</label><input id="r-to" type="date" className="text-input" value={to} min={from} onChange={(e) => setTo(e.target.value)} /></div>
          <button className="btn primary" disabled={csv.busy} onClick={() => void downloadCsv()}>{csv.busy ? 'Preparing…' : 'Download CSV'}</button>
        </div>
        {csv.error && <p className="error" role="alert">{csv.error}</p>}
      </div>
    </>
  );
}
