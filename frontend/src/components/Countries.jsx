import { useState } from "react";
import { api } from "../api";
import { useAsync } from "./useAsync";
import { Badge, Panel, Status, fmtDate } from "./ui";

export default function Countries({ refreshKey, onSelectMember }) {
  const countries = useAsync(() => api.countries(), [refreshKey]);
  const [code, setCode] = useState("USA");
  const [query, setQuery] = useState("");
  const [stale, setStale] = useState("");
  const members = useAsync(() => api.country(code, { q: query, stale }), [code, query, stale, refreshKey]);

  return (
    <div className="stack">
      <nav className="subtabs" aria-label="countries">
        {countries.data?.map((c) => (
          <button key={c.code} className={c.code === code ? "active" : ""} onClick={() => setCode(c.code)}>
            {c.name} <span className="count">{c.members}</span>
          </button>
        ))}
      </nav>
      <Panel
        title={members.data ? `${members.data.table_name} · ${members.data.total} members` : "Members"}
        actions={
          <>
            <input placeholder="Search name or id" aria-label="search" value={query} onChange={(e) => setQuery(e.target.value)} />
            <select aria-label="stale filter" value={stale} onChange={(e) => setStale(e.target.value)}>
              <option value="">All</option>
              <option value="true">Stale (&gt; 90 days)</option>
              <option value="false">Active (≤ 90 days)</option>
            </select>
          </>
        }
      >
        <Status loading={members.loading} error={members.error} empty={members.data?.total ? null : "No members in this table."}>
          <table className="clickable">
            <thead>
              <tr>
                <th>Member key</th><th>Name</th><th>Member ID</th><th>Tier</th><th>State</th><th>Enrolled</th>
                <th>Last flight</th><th>DOB</th><th className="num">Age</th><th>Stale</th><th>Won from</th>
              </tr>
            </thead>
            <tbody>
              {members.data?.members.map((m) => (
                <tr key={m.member_key} onClick={() => onSelectMember(m.member_key)}>
                  <td><code>{m.member_key}</code></td>
                  <td>{m.member_name}</td>
                  <td>{m.member_id ?? <span className="muted">none</span>}</td>
                  <td>{m.tier_code}</td>
                  <td>{m.state_code ?? "—"}</td>
                  <td>{fmtDate(m.enrollment_date)}</td>
                  <td>{fmtDate(m.last_flight_date)}</td>
                  <td>{fmtDate(m.date_of_birth)}</td>
                  <td className="num">{m.age ?? "—"}</td>
                  <td><Badge value={m.stale_member} /></td>
                  <td className="small">batch {m.load_batch_id} · line {m.line_no}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </Status>
      </Panel>
    </div>
  );
}
