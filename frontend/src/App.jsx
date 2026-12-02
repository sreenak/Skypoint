import { useState } from "react";
import Overview from "./components/Overview";
import Loads from "./components/Loads";
import Countries from "./components/Countries";
import Issues from "./components/Issues";
import Redemptions from "./components/Redemptions";
import MemberDetail from "./components/MemberDetail";

const TABS = [
  ["overview", "Overview"],
  ["loads", "Loads"],
  ["countries", "Country tables"],
  ["issues", "Data quality"],
  ["redemptions", "Redemptions"],
];

export default function App() {
  const [tab, setTab] = useState("overview");
  const [member, setMember] = useState(null);
  // Bumped after any load so every view refetches.
  const [refreshKey, setRefreshKey] = useState(0);
  const changed = () => setRefreshKey((k) => k + 1);
  const props = { refreshKey, onChanged: changed, onSelectMember: setMember };

  return (
    <div className="app">
      <header className="topbar">
        <div className="brand">
          <span className="logo" aria-hidden>✈</span>
          <div>
            <h1>SkyPoints</h1>
            <p>Member pipeline · raw → staging → country tables</p>
          </div>
        </div>
        <nav className="tabs" aria-label="sections">
          {TABS.map(([id, label]) => (
            <button key={id} className={tab === id ? "active" : ""} onClick={() => setTab(id)}>{label}</button>
          ))}
        </nav>
      </header>
      <main>
        {tab === "overview" && <Overview {...props} />}
        {tab === "loads" && <Loads {...props} />}
        {tab === "countries" && <Countries {...props} />}
        {tab === "issues" && <Issues {...props} />}
        {tab === "redemptions" && <Redemptions {...props} />}
      </main>
      {member && <MemberDetail memberKey={member} onClose={() => setMember(null)} />}
    </div>
  );
}
