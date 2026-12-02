import { useState } from "react";
import { api } from "../api";
import { useAsync } from "./useAsync";
import { Badge, PageHeader, Panel, Status, fmtDate } from "./ui";

export default function Countries({ refreshKey, onSelectMember }) {
  const countries = useAsync(() => api.countries(), [refreshKey]);
  const [code, setCode] = useState("USA");
  const [query, setQuery] = useState("");
  const [stale, setStale] = useState("");
  const members = useAsync(() => api.country(code, { q: query, stale }), [code, query, stale, refreshKey]);

  return (
    <>
      <PageHeader
        title="Members by country"
        lede="One table per country. A member who moved appears only in the country of their latest record."
      />
      <nav className="segmented" aria-label="countries">
        {countries.data?.map((c) => (
          <button
            key={c.code}
            className={c.code === code ? "is-active" : ""}
            aria-pressed={c.code === code}
            onClick={() => setCode(c.code)}
          >
            {c.name} <span className="count">{c.members}</span>
          </button>
        ))}
      </nav>
      <Panel
        title={members.data ? <>{members.data.total} members in <code>{members.data.table_name}</code></> : "Members"}
        actions={
          <>
            <input type="search" placeholder="Search name or member ID" aria-label="search" value={query} onChange={(e) => setQuery(e.target.value)} />
            <select aria-label="stale filter" value={stale} onChange={(e) => setStale(e.target.value)}>
              <option value="">Stale and active</option>
              <option value="true">Stale only (no flight in 90+ days)</option>
              <option value="false">Active only</option>
            </select>
          </>
        }
      >
        <Status loading={members.loading} error={members.error} empty={members.data?.total ? null : "No members in this table."}>
          <div className="table-wrap"><table className="table table-select">
            <thead>
              <tr>
                <th>Member key</th><th>Name</th><th>Member ID</th><th>Tier</th><th>State</th><th>Enrolled</th>
                <th>Last flight</th><th>Date of birth</th><th className="num">Age</th><th>Status</th><th>Latest record</th>
              </tr>
            </thead>
            <tbody>
              {members.data?.members.map((m) => (
                <tr
                  key={m.member_key}
                  tabIndex={0}
                  onClick={() => onSelectMember(m.member_key)}
                  onKeyDown={(e) => e.key === "Enter" && onSelectMember(m.member_key)}
                >
                  <td><code>{m.member_key}</code></td>
                  <td>{m.member_name}</td>
                  <td>{m.member_id ?? <span className="muted">none</span>}</td>
                  <td>{m.tier_code}</td>
                  <td>{m.state_code ?? "—"}</td>
                  <td>{fmtDate(m.enrollment_date)}</td>
                  <td>{fmtDate(m.last_flight_date)}</td>
                  <td>{fmtDate(m.date_of_birth)}</td>
                  <td className="num">{m.age ?? "—"}</td>
                  <td><Badge value={m.stale_member} label={m.stale_member ? "Stale" : "Active"} /></td>
                  <td className="sub">File {m.load_batch_id}, line {m.line_no}</td>
                </tr>
              ))}
            </tbody>
          </table></div>
        </Status>
      </Panel>
    </>
  );
}
