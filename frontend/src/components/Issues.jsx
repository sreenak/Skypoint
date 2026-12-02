import { useState } from "react";
import { api } from "../api";
import { useAsync } from "./useAsync";
import { PageHeader, Panel, Status } from "./ui";
import IssuesTable from "./IssuesTable";

export default function Issues({ refreshKey, onSelectMember }) {
  const [severity, setSeverity] = useState("");
  const [rule, setRule] = useState("");
  const issues = useAsync(() => api.issues({ severity, rule_code: rule }), [severity, rule, refreshKey]);
  const summary = useAsync(() => api.summary(), [refreshKey]);
  const rules = [...new Set(summary.data?.top_rules?.map((r) => r.rule_code) ?? [])].sort();

  return (
    <>
    <PageHeader
      title="Data quality"
      lede="Every rule a record broke. Errors keep a record out of the country tables; warnings are logged and the record still loads."
    />
    <Panel
      title={issues.data ? `${issues.data.total} issues` : "Issues"}
      actions={
        <>
          <select aria-label="severity" value={severity} onChange={(e) => setSeverity(e.target.value)}>
            <option value="">Errors and warnings</option>
            <option value="ERROR">Errors (record rejected)</option>
            <option value="WARN">Warnings (record loaded)</option>
          </select>
          <select aria-label="rule" value={rule} onChange={(e) => setRule(e.target.value)}>
            <option value="">All rules</option>
            {rules.map((r) => <option key={r} value={r}>{r}</option>)}
          </select>
        </>
      }
    >
      <Status loading={issues.loading} error={issues.error} empty={issues.data?.total ? null : "No issues match."}>
        <IssuesTable issues={issues.data?.issues ?? []} showFile onSelectMember={onSelectMember} />
      </Status>
    </Panel>
    </>
  );
}
