import { useState } from "react";
import { api } from "../api";
import { useAsync } from "./useAsync";
import { Badge, PageHeader, Panel, Status, fmtDate } from "./ui";
import IssuesTable from "./IssuesTable";

const FEEDS = { MEMBER_PROFILE: "Member profiles", REDEMPTION: "Redemptions" };

export default function Loads({ refreshKey, onChanged, onSelectMember }) {
  const loads = useAsync(() => api.loads(), [refreshKey]);
  const [selected, setSelected] = useState(null);
  const selectedBatch = loads.data?.find((b) => b.id === selected);

  return (
    <>
      <PageHeader
        title="Files"
        lede="Every file the pipeline has received, newest first. Select one to see what was set aside and why."
      />
      <UploadForm
        onUploaded={(batch) => {
          loads.reload();
          setSelected(batch.id);
          onChanged?.();
        }}
      />
      <Panel title="Received files">
        <Status loading={loads.loading} error={loads.error} empty={loads.data?.length ? null : "No files loaded yet."}>
          <div className="table-wrap">
            <table className="table table-select">
              <thead>
                <tr>
                  <th>File</th><th>Contents</th><th>Business date</th><th>Status</th>
                  <th className="col-outcome">Outcome per record</th>
                  <th className="num">Rejected</th><th className="num">To country tables</th><th className="num">Moved country</th>
                </tr>
              </thead>
              <tbody>
                {loads.data?.map((b) => (
                  <tr
                    key={b.id}
                    tabIndex={0}
                    onClick={() => setSelected(b.id)}
                    onKeyDown={(e) => e.key === "Enter" && setSelected(b.id)}
                    className={selected === b.id ? "is-selected" : ""}
                  >
                    <td><code>{b.file_name}</code><div className="sub">{b.source_system ?? "Unrecognised"}</div></td>
                    <td>{FEEDS[b.feed_type] ?? b.feed_type}</td>
                    <td>{fmtDate(b.file_date)}</td>
                    <td><Badge value={b.status} /></td>
                    <td><OutcomeStrip batch={b} /></td>
                    <td className="num">{b.rejected_rows}</td>
                    <td className="num">{b.loaded_target_rows}</td>
                    <td className="num">{b.feed_type === "MEMBER_PROFILE" ? b.moved_members : "—"}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        </Status>
      </Panel>
      {selectedBatch && <BatchIssues batch={selectedBatch} onSelectMember={onSelectMember} />}
    </>
  );
}

// One proportional strip per file: valid / warning / duplicate / rejected.
export function OutcomeStrip({ batch }) {
  const parts = [
    ["good", batch.valid_rows, "valid"],
    ["warn", batch.warning_rows, "with warnings"],
    ["neutral", batch.duplicate_rows, "duplicate"],
    ["bad", batch.rejected_rows, "rejected"],
  ];
  const total = parts.reduce((n, [, v]) => n + v, 0);
  const text = parts.filter(([, v]) => v > 0).map(([, v, l]) => `${v} ${l}`).join(", ") || "no records";
  return (
    <span className="strip" role="img" aria-label={text} title={text}>
      {total > 0 && parts.map(([tone, v]) => v > 0 && <span key={tone} className={`strip-${tone}`} style={{ flexGrow: v }} />)}
    </span>
  );
}

function BatchIssues({ batch, onSelectMember }) {
  const issues = useAsync(() => api.issues({ load_batch_id: batch.id }), [batch.id]);
  return (
    <Panel title={`Issues in ${batch.file_name}`}>
      <Status loading={issues.loading} error={issues.error} empty={issues.data?.total ? null : "No issues. Every record in this file passed the checks."}>
        <IssuesTable issues={issues.data?.issues ?? []} onSelectMember={onSelectMember} />
      </Status>
    </Panel>
  );
}

export function UploadForm({ onUploaded }) {
  const [file, setFile] = useState(null);
  const [asOf, setAsOf] = useState("");
  const [busy, setBusy] = useState(false);
  const [result, setResult] = useState(null);

  const submit = async (e) => {
    e.preventDefault();
    if (!file) return;
    setBusy(true);
    setResult(null);
    try {
      const batch = await api.upload(file, asOf);
      setResult({
        ok: true,
        text: `Loaded ${batch.file_name}: ${batch.loaded_target_rows} to country tables, ${batch.rejected_rows} rejected.`,
      });
      onUploaded?.(batch);
    } catch (err) {
      setResult({ ok: false, text: err.message });
    } finally {
      setBusy(false);
    }
  };

  return (
    <Panel title="Load a file">
      <form className="upload" onSubmit={submit}>
        <label className="field field-file">
          <span>File</span>
          <input
            type="file"
            aria-label="file"
            accept=".txt,.dat,.csv,.json"
            onChange={(e) => setFile(e.target.files?.[0] ?? null)}
          />
        </label>
        <label className="field">
          <span>As-of date</span>
          <input type="date" value={asOf} onChange={(e) => setAsOf(e.target.value)} />
        </label>
        <button className="btn btn-primary" type="submit" disabled={!file || busy}>
          {busy ? "Loading…" : "Load file"}
        </button>
      </form>
      <p className="hint">
        Accepts the pipe-delimited member file (<code>SKYPOINTS_MEMBERS_YYYYMMDD_HHMMSS.txt</code>), a legacy country
        CSV, or a redemption JSON feed. The format is detected from the content. Age and the stale flag are worked out
        against the as-of date, which defaults to today.
      </p>
      {result && <p className={`alert ${result.ok ? "alert-ok" : "alert-bad"}`} role="status">{result.text}</p>}
    </Panel>
  );
}
