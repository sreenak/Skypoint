import { useState } from "react";
import { api } from "../api";
import { useAsync } from "./useAsync";
import { Badge, PageHeader, Panel, Status, fmtNum } from "./ui";

export default function Overview({ onChanged, onNavigate }) {
  const summary = useAsync(() => api.summary());
  const countries = useAsync(() => api.countries());
  const [asOf, setAsOf] = useState("");
  const [busy, setBusy] = useState(false);
  const [message, setMessage] = useState(null);

  const run = async (done, fn) => {
    setBusy(true);
    setMessage(null);
    try {
      await fn();
      setMessage({ ok: true, text: done });
      summary.reload();
      countries.reload();
      onChanged?.();
    } catch (e) {
      setMessage({ ok: false, text: e.message });
    } finally {
      setBusy(false);
    }
  };

  const s = summary.data;
  const staged = s?.staging_status ?? {};
  const inTables = countries.data?.reduce((n, c) => n + c.members, 0) ?? 0;
  const flow = {
    received: (staged.VALID ?? 0) + (staged.WARN ?? 0) + (staged.DUPLICATE ?? 0) + (staged.REJECTED ?? 0),
    passed: (staged.VALID ?? 0) + (staged.WARN ?? 0),
    warned: staged.WARN ?? 0,
    rejected: staged.REJECTED ?? 0,
    duplicates: staged.DUPLICATE ?? 0,
    inTables,
  };
  flow.replaced = Math.max(0, flow.passed - flow.inTables);
  const broken = s?.invariants?.members_in_multiple_country_tables ?? [];
  const maxMembers = Math.max(1, ...(countries.data?.map((c) => c.members) ?? [1]));

  return (
    <>
      <PageHeader
        title="Overview"
        lede="Every member record the pipeline has received, and where it ended up."
        actions={
          <>
            <label className="field">
              <span>As-of date</span>
              <input type="date" value={asOf} onChange={(e) => setAsOf(e.target.value)} aria-label="as-of date" />
            </label>
            <button className="btn btn-primary" disabled={busy} onClick={() => run("Sample files loaded.", () => api.loadSamples(asOf))}>
              {busy ? "Loading…" : "Load sample files"}
            </button>
            <button className="btn" disabled={busy} onClick={() => run("All data cleared.", api.resetDemo)}>
              Clear all data
            </button>
          </>
        }
      />
      {message && (
        <p className={`alert ${message.ok ? "alert-ok" : "alert-bad"}`} role="status">{message.text}</p>
      )}

      <Status loading={summary.loading} error={summary.error}>
        <Route flow={flow} onNavigate={onNavigate} />

        <p className={`invariant ${broken.length ? "is-broken" : ""}`}>
          {broken.length === 0
            ? "Each member appears in exactly one country table."
            : `${broken.length} members appear in more than one country table: ${broken.join(", ")}`}
        </p>

        <div className="split">
          <Panel title="Members by country">
            <Status loading={countries.loading} error={countries.error}>
              <ul className="bars">
                {countries.data?.map((c) => (
                  <li key={c.code}>
                    <button className="bars-row" onClick={() => onNavigate?.("countries")}>
                      <span className="bars-name">{c.name}</span>
                      <span className="bars-track" aria-hidden="true">
                        <span className="bars-fill" style={{ width: `${(c.members / maxMembers) * 100}%` }} />
                      </span>
                      <span className="bars-value">{c.members}</span>
                      <span className="bars-note">{c.stale} stale</span>
                    </button>
                  </li>
                ))}
              </ul>
            </Status>
          </Panel>

          <Panel title="Most frequent data-quality rules">
            <Status empty={s?.top_rules?.length ? null : "No rules triggered yet. Load the sample files to see them."}>
              <table className="table">
                <thead>
                  <tr><th>Rule</th><th>Effect</th><th className="num">Records</th></tr>
                </thead>
                <tbody>
                  {s?.top_rules?.slice(0, 8).map((r) => (
                    <tr key={`${r.rule_code}-${r.severity}`}>
                      <td><code>{r.rule_code}</code></td>
                      <td><Badge value={r.severity} label={r.severity === "ERROR" ? "Rejects record" : "Warning only"} /></td>
                      <td className="num">{r.count}</td>
                    </tr>
                  ))}
                </tbody>
              </table>
              <button className="btn btn-link view-all" onClick={() => onNavigate?.("quality")}>
                See every issue
              </button>
            </Status>
          </Panel>
        </div>
      </Status>
    </>
  );
}

// The pipeline drawn as a flight route: records depart as "received",
// pass the checks, and arrive in the country tables. Records that are set
// aside divert off the route.
export function Route({ flow, onNavigate }) {
  const empty = flow.received === 0;
  return (
    <figure className="route" aria-label="Records through the pipeline">
      <ol className="route-line">
        <li className="waypoint">
          <span className="waypoint-dot" aria-hidden="true" />
          <span className="waypoint-value">{fmtNum(flow.received)}</span>
          <span className="waypoint-label">Records received</span>
          <span className="waypoint-note">From every member file, kept unchanged in the landing table</span>
        </li>
        <li className="waypoint">
          <span className="waypoint-dot" aria-hidden="true" />
          <span className="waypoint-value">{fmtNum(flow.passed)}</span>
          <span className="waypoint-label">Passed the checks</span>
          <span className="waypoint-note">{fmtNum(flow.warned)} of them loaded with a warning</span>
        </li>
        <li className="waypoint waypoint-end">
          <span className="waypoint-dot" aria-hidden="true" />
          <span className="waypoint-value">{fmtNum(flow.inTables)}</span>
          <span className="waypoint-label">Members in country tables</span>
          <span className="waypoint-note">
            {fmtNum(flow.replaced)} older {flow.replaced === 1 ? "record" : "records"} replaced by a newer one
          </span>
        </li>
      </ol>
      <div className="diversion">
        <span className="diversion-line" aria-hidden="true" />
        <div className="diversion-body">
          <span className="diversion-value">{fmtNum(flow.rejected + flow.duplicates)}</span>
          <span className="diversion-label">Set aside</span>
          <span className="waypoint-note">
            {fmtNum(flow.rejected)} rejected, {fmtNum(flow.duplicates)} {flow.duplicates === 1 ? "duplicate" : "duplicates"}
          </span>
          {!empty && onNavigate && (
            <button className="btn btn-link" onClick={() => onNavigate("quality")}>See why</button>
          )}
        </div>
      </div>
      {empty && <figcaption className="empty">Nothing received yet. Load the sample files to watch records move through.</figcaption>}
    </figure>
  );
}
