import { vi } from "vitest";

// Routes fetch() calls to canned JSON by URL prefix.
export function mockFetch(routes) {
  const fn = vi.fn(async (url, options = {}) => {
    const path = url.replace(/^\/api/, "");
    const key = Object.keys(routes).find((k) => {
      const [method, prefix] = k.includes(" ") ? k.split(" ") : ["GET", k];
      return (options.method || "GET") === method && path.startsWith(prefix);
    });
    if (!key) return new Response(JSON.stringify({ error: `no route ${path}` }), { status: 404 });
    const value = routes[key];
    const isTuple = Array.isArray(value) && value.length === 2 && typeof value[0] === "number";
    const [status, body] = isTuple ? value : [200, value];
    return new Response(body === null ? "" : JSON.stringify(body), { status });
  });
  globalThis.fetch = fn;
  return fn;
}

export const summary = {
  batches: [],
  staging_status: { VALID: 9, WARN: 3, DUPLICATE: 1, REJECTED: 6 },
  countries: {},
  redemptions: { count: 4, miles_by_status: { COMPLETED: 25000 } },
  top_rules: [{ rule_code: "AMBIGUOUS_DATE", severity: "ERROR", count: 2 }],
  invariants: { members_in_multiple_country_tables: [] },
};

export const countries = [
  { code: "USA", name: "United States", table_name: "table_usa", aliases: [], members: 3, stale: 3 },
  { code: "IND", name: "India", table_name: "table_india", aliases: [], members: 3, stale: 2 },
];
