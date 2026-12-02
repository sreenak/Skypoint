import { useState } from "react";
import { api } from "../api";
import { useAsync } from "./useAsync";
import { Badge, Panel, Status, fmtDate } from "./ui";
import IssuesTable from "./IssuesTable";

export default function Loads({ refreshKey, onChanged }) {
  const loads = useAsync(() => api.loads(), [refreshKey]);
  const [selected, setSelected] = useState(null);

  return (
    <div className="stack">
      <UploadForm
        onUploaded={(batch) => {
          loads.reload();
          setSelected(batch.id);
          onChanged?.();
        }}
      />
      <Panel title="Load batches">
        <Status loading={loads.loading} error={loads.error} empty={loads.data?.length ? null : "No files loaded yet."}>
          <table className="clickable">
            <thead>
              <tr>
                <th>#</th><th>File</th><th>Feed</th><th>Source</th><th>File date</th><th>Status</th>
                <th className="num">Landed</th><th className="num">Valid</th><th className="num">Warn</th>
                <th className="num">Dup</th><th className="num">Rejected</th><th className="num">To target</th>
                <th className="num">Moved</th>
              </tr>
            </thead>
            <tbody>
              {loads.data?.map((b) => (
                <tr key={b.id} onClick={() => setSelected(b.id)} className={selected === b.id ? "selected" : ""}>
                  <td>{b.id}</td>
                  <td><code>{b.file_name}</code></td>
                  <td>{b.feed_type}</td>
                  <td>{b.source_system}</td>
                  <td>{fmtDate(b.file_date)}</td>
                  <td><Badge value={b.status} /></td>
                  <td className="num">{b.landed_rows}</td>
                  <td className="num">{b.valid_rows}</td>
                  <td className="num">{b.warning_rows}</td>
                  <td className="num">{b.duplicate_rows}</td>
                  <td className="num">{b.rejected_rows}</td>
                  <td className="num">{b.loaded_target_rows}</td>
                  <td className="num">{b.moved_members}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </Status>
      </Panel>
      {selected && <BatchIssues batchId={selected} />}
    </div>
  );
}

function BatchIssues({ batchId }) {
  const issues = useAsync(() => api.issues({ load_batch_id: batchId }), [batchId]);
  return (
    <Panel title={`Data-quality issues · batch ${batchId}`}>
      <Status loading={issues.loading} error={issues.error} empty={issues.data?.total ? null : "No issues: every row is clean."}>
        <IssuesTable issues={issues.data?.issues ?? []} />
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
      setResult({ ok: true, text: `Batch ${batch.id}: ${batch.status} — ${batch.loaded_target_rows} rows to target, ${batch.rejected_rows} rejected` });
      onUploaded?.(batch);
    } catch (err) {
      setResult({ ok: false, text: err.message });
    } finally {
      setBusy(false);
    }
  };

  return (
    <Panel title="Upload a file">
      <form className="upload" onSubmit={submit}>
        <input
          type="file"
          aria-label="file"
          accept=".txt,.dat,.csv,.json"
          onChange={(e) => setFile(e.target.files?.[0] ?? null)}
        />
        <label className="inline">
          as-of date
          <input type="date" value={asOf} onChange={(e) => setAsOf(e.target.value)} />
        </label>
        <button type="submit" disabled={!file || busy}>{busy ? "Loading…" : "Load"}</button>
      </form>
      <p className="muted small">
        Pipe-delimited spec file (<code>SKYPOINTS_MEMBERS_YYYYMMDD_HHMMSS.txt</code>), a legacy country CSV, or a
        redemption JSON feed. The format is detected from the content.
      </p>
      {result && <p className={result.ok ? "note" : "error"} role="status">{result.text}</p>}
    </Panel>
  );
}
