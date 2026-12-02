import { useEffect } from "react";
import { api } from "../api";
import { useAsync } from "./useAsync";
import { Badge, Status, fmtDate, fmtNum } from "./ui";

// Everything about one member: where they live now, every record we ever
// received for them (and which one won), DQ issues and redemptions.
export default function MemberDetail({ memberKey, onClose }) {
  const member = useAsync(() => api.member(memberKey), [memberKey]);
  const d = member.data;

  useEffect(() => {
    const onKey = (e) => e.key === "Escape" && onClose();
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [onClose]);
  const c = d?.current;
  const winner = c && d.history.find((h) => h.load_batch_id === c.load_batch_id && h.line_no === c.line_no);

  return (
    <>
    <button className="backdrop" aria-label="Close member details" onClick={onClose} />
    <aside className="drawer" aria-label="member detail" role="dialog">
      <header className="drawer-head">
        <div>
          <h2>{d?.current?.member_name ?? d?.history?.[0]?.member_name ?? "Member"}</h2>
          <code className="sub">{memberKey}</code>
        </div>
        <button className="btn" onClick={onClose} aria-label="close">Close</button>
      </header>
      <Status loading={member.loading} error={member.error}>
        {d && (
          <>
            <section>
              <h3>Current profile</h3>
              {c ? (
                <dl className="facts">
                  <dt>Name</dt><dd>{c.member_name}</dd>
                  <dt>Country table</dt><dd><Badge value={c.country_code} /></dd>
                  <dt>Tier</dt><dd>{c.tier_code ?? "—"}</dd>
                  <dt>Last flight</dt><dd>{fmtDate(c.last_flight_date)}</dd>
                  <dt>Age</dt><dd>{c.age ?? "—"}</dd>
                  <dt>Status</dt><dd><Badge value={c.stale_member} label={c.stale_member ? "Stale (no flight in 90+ days)" : "Active"} /></dd>
                </dl>
              ) : (
                <p className="muted">Not in any country table — every record for this member was rejected.</p>
              )}
            </section>

            <section>
              <h3>Every record received</h3>
              <p className="hint">The newest record decides which country table the member is in.</p>
              <div className="table-wrap"><table className="table">
                <thead>
                  <tr><th>File</th><th>File date</th><th>Line</th><th>Country</th><th>Last flight</th><th>Check result</th></tr>
                </thead>
                <tbody>
                  {d.history.map((h) => (
                    <tr key={h.id} className={h === winner ? "is-selected" : ""}>
                      <td><code>{h.file_name}</code></td>
                      <td>{fmtDate(h.file_date)}</td>
                      <td>{h.line_no}</td>
                      <td>{h.country_code ?? h.country_raw ?? "—"}</td>
                      <td>{fmtDate(h.last_flight_date)}</td>
                      <td>
                        <Badge value={h.dq_status} /> {h === winner && <strong className="winner">Current</strong>}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table></div>
            </section>

            {d.issues.length > 0 && (
              <section>
                <h3>Issues found</h3>
                <ul className="issue-list">
                  {d.issues.map((i) => (
                    <li key={i.id}><Badge value={i.severity} /> <code>{i.rule_code}</code> {i.message}</li>
                  ))}
                </ul>
              </section>
            )}

            <section>
              <h3>Redemptions</h3>
              {d.redemptions.length === 0 ? (
                <p className="muted">No redemptions.</p>
              ) : (
                <div className="table-wrap"><table className="table">
                  <thead>
                    <tr><th>Transaction</th><th>Date</th><th>Partner</th><th className="num">Miles</th><th>Status</th></tr>
                  </thead>
                  <tbody>
                    {d.redemptions.map((r) => (
                      <tr key={r.txn_id}>
                        <td><code>{r.txn_id}</code></td>
                        <td>{fmtDate(r.txn_date)}</td>
                        <td>{r.partner}</td>
                        <td className="num">{fmtNum(r.miles_redeemed)}</td>
                        <td><Badge value={r.status} /></td>
                      </tr>
                    ))}
                  </tbody>
                </table></div>
              )}
            </section>
          </>
        )}
      </Status>
    </aside>
    </>
  );
}
