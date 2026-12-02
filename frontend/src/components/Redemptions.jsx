import { useState } from "react";
import { api } from "../api";
import { useAsync } from "./useAsync";
import { Badge, PageHeader, Panel, Status, fmtDate, fmtNum } from "./ui";

export default function Redemptions({ refreshKey, onSelectMember }) {
  const [status, setStatus] = useState("");
  const data = useAsync(() => api.redemptions({ status }), [status, refreshKey]);

  return (
    <>
    <PageHeader
      title="Redemptions"
      lede="The partner feed flattened to one row per transaction, joined to members on member ID. A newer feed updates a transaction in place."
    />
    <Panel
      title={data.data ? `${data.data.total} transactions` : "Transactions"}
      actions={
        <select aria-label="status" value={status} onChange={(e) => setStatus(e.target.value)}>
          <option value="">Every status</option>
          {["COMPLETED", "PENDING", "CANCELLED", "REVERSED"].map((s) => <option key={s} value={s}>{s[0] + s.slice(1).toLowerCase()}</option>)}
        </select>
      }
    >
      <Status loading={data.loading} error={data.error} empty={data.data?.total ? null : "No redemptions loaded."}>
        <div className="table-wrap"><table className="table">
          <thead>
            <tr><th>Txn</th><th>Member</th><th>Txn date</th><th>Partner</th><th className="num">Miles</th><th>Status</th><th>Feed date</th></tr>
          </thead>
          <tbody>
            {data.data?.redemptions.map((r) => (
              <tr key={r.txn_id}>
                <td><code>{r.txn_id}</code></td>
                <td>
                  {r.member_known ? (
                    <button className="btn btn-link" onClick={() => onSelectMember(`ID:${r.member_id}`)}>{r.member_id}</button>
                  ) : (
                    <span>{r.member_id} <Badge value="orphan" label="No profile yet" /></span>
                  )}
                </td>
                <td>{fmtDate(r.txn_date)}</td>
                <td>{r.partner}</td>
                <td className="num">{fmtNum(r.miles_redeemed)}</td>
                <td><Badge value={r.status} /></td>
                <td>{fmtDate(r.feed_date)}</td>
              </tr>
            ))}
          </tbody>
        </table></div>
      </Status>
    </Panel>
    </>
  );
}
