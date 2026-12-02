const LABELS = {
  VALID: "Valid", WARN: "Warning", DUPLICATE: "Duplicate", REJECTED: "Rejected",
  ERROR: "Error", LOADED: "Loaded", FAILED: "Failed", RECEIVED: "Received",
  COMPLETED: "Completed", PENDING: "Pending", CANCELLED: "Cancelled", REVERSED: "Reversed",
};

const TONES = {
  VALID: "good", LOADED: "good", COMPLETED: "good",
  WARN: "warn", PENDING: "warn", DUPLICATE: "neutral",
  ERROR: "bad", REJECTED: "bad", FAILED: "bad", ORPHAN: "bad",
};

// Status pill. Text always carries the meaning; colour only reinforces it.
export function Badge({ value, label }) {
  if (value === null || value === undefined) return <span className="muted">—</span>;
  if (typeof value === "boolean") {
    return <span className={`pill pill-${value ? "warn" : "good"}`}>{label ?? (value ? "Yes" : "No")}</span>;
  }
  const key = String(value).toUpperCase();
  return <span className={`pill pill-${TONES[key] ?? "neutral"}`}>{label ?? LABELS[key] ?? value}</span>;
}

export function Status({ loading, error, empty, children }) {
  if (loading) return <p className="muted">Loading…</p>;
  if (error) return <p className="alert alert-bad" role="alert">{error.message}</p>;
  if (empty) return <p className="empty">{empty}</p>;
  return children;
}

export function PageHeader({ title, lede, actions }) {
  return (
    <header className="page-head">
      <div>
        <h1>{title}</h1>
        {lede && <p className="lede">{lede}</p>}
      </div>
      {actions && <div className="page-actions">{actions}</div>}
    </header>
  );
}

export function Panel({ title, actions, children }) {
  return (
    <section className="panel">
      {(title || actions) && (
        <header className="panel-head">
          {title && <h2>{title}</h2>}
          {actions && <div className="panel-actions">{actions}</div>}
        </header>
      )}
      {children}
    </section>
  );
}

export const fmtDate = (v) => (v ? String(v).slice(0, 10) : "—");
export const fmtNum = (v) => (v === null || v === undefined ? "—" : Number(v).toLocaleString());
