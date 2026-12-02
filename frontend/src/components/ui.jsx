export function Badge({ value }) {
  if (value === null || value === undefined) return <span className="muted">—</span>;
  const text = typeof value === "boolean" ? (value ? "yes" : "no") : String(value);
  return <span className={`badge badge-${text.toLowerCase()}`}>{text}</span>;
}

export function Status({ loading, error, empty, children }) {
  if (loading) return <p className="muted">Loading…</p>;
  if (error) return <p className="error" role="alert">{error.message}</p>;
  if (empty) return <p className="muted">{empty}</p>;
  return children;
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
