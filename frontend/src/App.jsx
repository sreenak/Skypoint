import { useState } from "react";
import Overview from "./components/Overview";
import Loads from "./components/Loads";
import Countries from "./components/Countries";
import Issues from "./components/Issues";
import Redemptions from "./components/Redemptions";
import MemberDetail from "./components/MemberDetail";

const SECTIONS = [
  { id: "overview", label: "Overview", hint: "Where records went" },
  { id: "files", label: "Files", hint: "Every file received" },
  { id: "countries", label: "Members by country", hint: "The country tables" },
  { id: "quality", label: "Data quality", hint: "Why records were set aside" },
  { id: "redemptions", label: "Redemptions", hint: "Miles redeemed" },
];

export default function App() {
  const [section, setSection] = useState("overview");
  const [member, setMember] = useState(null);
  // Bumped after any load so every view refetches.
  const [refreshKey, setRefreshKey] = useState(0);
  const props = {
    refreshKey,
    onChanged: () => setRefreshKey((k) => k + 1),
    onSelectMember: setMember,
    onNavigate: setSection,
  };

  return (
    <div className="shell">
      <aside className="rail">
        <div className="brand">
          <svg className="brand-mark" viewBox="0 0 32 32" aria-hidden="true">
            <circle cx="6" cy="24" r="3.5" />
            <circle cx="26" cy="8" r="3.5" />
            <path d="M6 24 C 12 12, 18 20, 26 8" />
          </svg>
          <div>
            <div className="brand-name">SkyPoints</div>
            <div className="brand-sub">Member data pipeline</div>
          </div>
        </div>
        <nav aria-label="Sections">
          {SECTIONS.map((s) => (
            <button
              key={s.id}
              className={`rail-link ${section === s.id ? "is-active" : ""}`}
              aria-current={section === s.id ? "page" : undefined}
              onClick={() => setSection(s.id)}
            >
              <span className="rail-label">{s.label}</span>
              <span className="rail-hint">{s.hint}</span>
            </button>
          ))}
        </nav>
      </aside>

      <main className="content">
        {section === "overview" && <Overview {...props} />}
        {section === "files" && <Loads {...props} />}
        {section === "countries" && <Countries {...props} />}
        {section === "quality" && <Issues {...props} />}
        {section === "redemptions" && <Redemptions {...props} />}
      </main>

      {member && <MemberDetail memberKey={member} onClose={() => setMember(null)} />}
    </div>
  );
}
