import { render, screen, waitFor, within } from "@testing-library/react";
import userEvent from "@testing-library/user-event";
import { afterEach, describe, expect, it, vi } from "vitest";
import App from "../App";
import Overview from "../components/Overview";
import { UploadForm } from "../components/Loads";
import MemberDetail from "../components/MemberDetail";
import IssuesTable from "../components/IssuesTable";
import { countries, mockFetch, summary } from "./fakeApi";

afterEach(() => vi.restoreAllMocks());

describe("Overview", () => {
  it("draws the record route and the invariant status", async () => {
    mockFetch({ "/summary": summary, "/countries": countries });
    render(<Overview />);

    const waypoint = async (label) => (await screen.findByText(label)).closest("li, .diversion-body");
    const value = async (label) => (await waypoint(label)).querySelector("[class$='-value']").textContent;
    expect(await value("Records received")).toBe("19"); // 9 valid + 3 warn + 1 duplicate + 6 rejected
    expect(await value("Passed the checks")).toBe("12");
    expect(await waypoint("Passed the checks")).toHaveTextContent("3 of them loaded with a warning");
    expect(await value("Members in country tables")).toBe("6");
    expect(await waypoint("Members in country tables")).toHaveTextContent("6 older records replaced by a newer one");
    expect(await value("Set aside")).toBe("7");
    expect(await waypoint("Set aside")).toHaveTextContent("6 rejected, 1 duplicate");
    expect(screen.getByText("Each member appears in exactly one country table.")).toBeInTheDocument();
    expect(await screen.findByText("India")).toBeInTheDocument();
    expect(screen.getByText("AMBIGUOUS_DATE")).toBeInTheDocument();
  });

  it("loads sample data with the chosen as-of date", async () => {
    const fetch = mockFetch({ "/summary": summary, "/countries": countries, "POST /demo/load_samples": [201, []] });
    render(<Overview />);
    await screen.findByText("Records received");

    await userEvent.type(screen.getByLabelText("as-of date"), "2024-01-20");
    await userEvent.click(screen.getByRole("button", { name: "Load sample files" }));

    expect(await screen.findByText("Sample files loaded.")).toBeInTheDocument();
    expect(fetch.mock.calls.some(([url]) => url === "/api/demo/load_samples?as_of_date=2024-01-20")).toBe(true);
  });
});

describe("UploadForm", () => {
  it("posts the file as multipart and reports the batch result", async () => {
    const fetch = mockFetch({
      "POST /loads": [201, { id: 7, file_name: "SKYPOINTS_MEMBERS_20240115_093000.txt", status: "LOADED", loaded_target_rows: 5, rejected_rows: 0 }],
    });
    const onUploaded = vi.fn();
    render(<UploadForm onUploaded={onUploaded} />);

    const file = new File(["|H|Member_Name\n"], "SKYPOINTS_MEMBERS_20240115_093000.txt", { type: "text/plain" });
    await userEvent.upload(screen.getByLabelText("file"), file);
    await userEvent.click(screen.getByRole("button", { name: "Load file" }));

    expect(await screen.findByRole("status")).toHaveTextContent("Loaded SKYPOINTS_MEMBERS_20240115_093000.txt: 5 to country tables, 0 rejected.");
    const [, options] = fetch.mock.calls[0];
    expect(options.body.get("file").name).toBe("SKYPOINTS_MEMBERS_20240115_093000.txt");
    expect(onUploaded).toHaveBeenCalledWith(expect.objectContaining({ id: 7 }));
  });

  it("shows the API error for a duplicate file", async () => {
    mockFetch({ "POST /loads": [409, { error: "IND.csv was already loaded as batch 2" }] });
    render(<UploadForm />);
    await userEvent.upload(screen.getByLabelText("file"), new File(["x"], "IND.csv"));
    await userEvent.click(screen.getByRole("button", { name: "Load file" }));
    expect(await screen.findByRole("status")).toHaveTextContent("already loaded as batch 2");
  });
});

describe("MemberDetail", () => {
  const detail = {
    member_key: "ID:223458",
    current: { member_name: "Ravi", country_code: "USA", tier_code: "GLD", load_batch_id: 2, line_no: 2,
               last_flight_date: "2024-01-10", age: 38, stale_member: false },
    history: [
      { id: 11, file_name: "SKYPOINTS_MEMBERS_20240116_093000.txt", file_date: "2024-01-16", load_batch_id: 2, line_no: 2, country_code: "USA", dq_status: "VALID" },
      { id: 3, file_name: "SKYPOINTS_MEMBERS_20240115_093000.txt", file_date: "2024-01-15", load_batch_id: 1, line_no: 3, country_code: "IND", dq_status: "VALID" },
    ],
    issues: [],
    redemptions: [{ txn_id: "RX10093", txn_date: "2024-01-11", partner: "AeroLink", miles_redeemed: 8000, status: "COMPLETED" }],
  };

  it("marks the winning record and lists redemptions", async () => {
    mockFetch({ "/members/ID%3A223458": detail });
    render(<MemberDetail memberKey="ID:223458" onClose={() => {}} />);

    const winnerRow = (await screen.findByText("Current")).closest("tr");
    expect(within(winnerRow).getByText("SKYPOINTS_MEMBERS_20240116_093000.txt")).toBeInTheDocument();
    expect(screen.getByText("RX10093")).toBeInTheDocument();
    expect(screen.getByText("8,000")).toBeInTheDocument();
  });

  it("explains when a member never reached a country table", async () => {
    mockFetch({ "/members/": { ...detail, current: null } });
    render(<MemberDetail memberKey="NAME:JOHN" onClose={() => {}} />);
    expect(await screen.findByText(/every record for this member was rejected/)).toBeInTheDocument();
  });
});

describe("IssuesTable", () => {
  it("links member keys but not redemption txn ids", () => {
    const onSelect = vi.fn();
    render(
      <IssuesTable
        onSelectMember={onSelect}
        issues={[
          { id: 1, line_no: 3, severity: "ERROR", rule_code: "AMBIGUOUS_DATE", record_key: "NAME:JOHN", message: "m" },
          { id: 2, line_no: 1, severity: "ERROR", rule_code: "INVALID_MILES", record_key: "RX10094", message: "m" },
          { id: 3, line_no: null, severity: "WARN", rule_code: "SPEC_COLUMN_MISSING", record_key: null, message: "m" },
        ]}
      />
    );
    expect(screen.getByRole("button", { name: "NAME:JOHN" })).toBeInTheDocument();
    expect(screen.queryByRole("button", { name: "RX10094" })).toBeNull();
    expect(screen.getByText("Whole file")).toBeInTheDocument(); // batch-level issue
  });
});

describe("App", () => {
  it("switches between sections", async () => {
    mockFetch({ "/summary": summary, "/countries": countries, "/loads": [] });
    render(<App />);
    await userEvent.click(screen.getByRole("button", { name: /^Files/ }));
    await waitFor(() => expect(screen.getByText("No files loaded yet.")).toBeInTheDocument());
  });
});
