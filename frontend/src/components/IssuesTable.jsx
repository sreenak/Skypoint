import { Badge } from "./ui";

export default function IssuesTable({ issues, showFile = false, onSelectMember }) {
  return (
    <div className="table-wrap"><table className="table">
      <thead>
        <tr>
          {showFile && <th>File</th>}
          <th>Line</th><th>Effect</th><th>Rule</th><th>Record</th><th>Column</th><th>Value received</th><th>What happened</th>
        </tr>
      </thead>
      <tbody>
        {issues.map((i) => (
          <tr key={i.id}>
            {showFile && <td><code>{i.file_name}</code></td>}
            <td>{i.line_no ?? <span className="muted">Whole file</span>}</td>
            <td><Badge value={i.severity} label={i.severity === "ERROR" ? "Rejected" : "Warning"} /></td>
            <td><code>{i.rule_code}</code></td>
            <td>
              {i.record_key && onSelectMember && /^(ID|NAME):/.test(i.record_key) ? (
                <button className="btn btn-link" onClick={() => onSelectMember(i.record_key)}>{i.record_key}</button>
              ) : (
                i.record_key ?? "—"
              )}
            </td>
            <td>{i.column_name ?? "—"}</td>
            <td><code>{i.column_value ?? ""}</code></td>
            <td>{i.message}</td>
          </tr>
        ))}
      </tbody>
    </table></div>
  );
}
