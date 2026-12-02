import { useState } from "react";
import { api } from "../api";
import { useAsync } from "./useAsync";
import { Badge, Panel, Status, fmtNum } from "./ui";

export default function Overview({ onChanged }) {
  const summary = useAsync(() => api.summary());
  const countries = useAsync(() => api.countries());
  const [asOf, setAsOf] = useState("");
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState(null);

  const refresh = () => {
    summary.reload();
    countries.reload();
    onChanged?.();
  };

  const run = async (label, fn) => {
    setBusy(true);
    setMessage(null);
    try {
      await fn();
      setMessage(label);
      refresh();
    } catch (e) {
      setMessage(e.message);
    } finally {
      setBusy(false);
    }
  };

  const s = summary.data;
  const totalMembers = countries.data?.reduce((n, c) => n + c.members, 0) ?? 0;
  const maxMembers = Math.max(1, ...(countries.data?.map((c) => c.members) ?? [1]));
  const staged = s?.staging_status ?? {};
  const invariant = s?.invariants?.members_in_multiple_country_tables ?? [];

  return (
    <div className="stack">
      <Panel
        title="Demo controls"
        actions={
          <>
            <label className="inline">
              as-of date
              <input type="date" value={asOf} onChange={(e) => setAsOf(e.target.value)} aria-label="as-of date" />
            </label>
            <button disabled={busy} onClick={() => run("Sample data loaded", () => api.loadSamples(asOf))}>
              Load sample data
            </button>
            <button className="secondary" disabled={busy} onClick={() => run("All pipeline tables cleared", api.resetDemo)}>
              Reset
            </button>
          </>
        }
      >
        <p className="muted small">
          Loads the legacy AUS/IND/USA extracts, then day 1 and day 2 spec files and redemption feeds, in order.
          Age and Stale_Member are computed against the as-of date (default: today).
        </p>
        {message && <p className="note">{message}</p>}
      </Panel>

      <Status loading={summary.loading} error={summary.error}>
        <div className="kpis">
          <Kpi label="Members in country tables" value={fmtNum(totalMembers)} />
          <Kpi label="Staged rows accepted" value={fmtNum((staged.VALID ?? 0) + (staged.WARN ?? 0))} />
          <Kpi label="Rejected rows" value={fmtNum(staged.REJECTED ?? 0)} tone="bad" />
          <Kpi label="Duplicates skipped" value={fmtNum(staged.DUPLICATE ?? 0)} />
          <Kpi label="Redemptions" value={fmtNum(s?.redemptions?.count)} />
          <Kpi
            label="One-table-per-member invariant"
            value={invariant.length === 0 ? "OK" : `${invariant.length} broken`}
            tone={invariant.length === 0 ? "good" : "bad"}
          />
        </div>

        <div className="grid-2">
          <Panel title="Members per country table">
            <Status loading={countries.loading} error={countries.error}>
              <ul className="bars">
                {countries.data?.map((c) => (
                  <li key={c.code}>
                    <span className="bar-label">
                      {c.name} <code>{c.table_name}</code>
                    </span>
                    <span className="bar-track">
                      <span className="bar" style={{ width: `${(c.members / maxMembers) * 100}%` }} />
                    </span>
                    <span className="bar-value">
                      {c.members} <span className="muted small">({c.stale} stale)</span>
                    </span>
                  </li>
                ))}
              </ul>
            </Status>
          </Panel>

          <Panel title="Most frequent data-quality rules">
            <Status empty={s?.top_rules?.length ? null : "No issues yet — load some files."}>
              <table>
                <thead>
                  <tr><th>Rule</th><th>Severity</th><th className="num">Count</th></tr>
                </thead>
                <tbody>
                  {s?.top_rules?.map((r) => (
                    <tr key={`${r.rule_code}-${r.severity}`}>
                      <td><code>{r.rule_code}</code></td>
                      <td><Badge value={r.severity} /></td>
                      <td className="num">{r.count}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </Status>
          </Panel>
        </div>
      </Status>
    </div>
  );
}

function Kpi({ label, value, tone }) {
  return (
    <div className={`kpi ${tone ? `kpi-${tone}` : ""}`}>
      <div className="kpi-value">{value}</div>
      <div className="kpi-label">{label}</div>
    </div>
  );
}
