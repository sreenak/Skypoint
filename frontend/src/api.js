// Thin client for the Rails API. Every call throws ApiError on a non-2xx
// response so components can show the server's message.
export class ApiError extends Error {
  constructor(status, body) {
    super(body?.error || `Request failed (${status})`);
    this.status = status;
    this.body = body;
  }
}

async function request(path, options = {}) {
  const res = await fetch(`/api${path}`, options);
  const text = await res.text();
  const body = text ? JSON.parse(text) : null;
  if (!res.ok) throw new ApiError(res.status, body);
  return body;
}

const qs = (params = {}) => {
  const entries = Object.entries(params).filter(([, v]) => v !== undefined && v !== null && v !== "");
  return entries.length ? `?${new URLSearchParams(entries)}` : "";
};

export const api = {
  summary: () => request("/summary"),
  loads: () => request("/loads?limit=100"),
  load: (id) => request(`/loads/${id}`),
  upload: (file, asOfDate) => {
    const form = new FormData();
    form.append("file", file);
    if (asOfDate) form.append("as_of_date", asOfDate);
    return request("/loads", { method: "POST", body: form });
  },
  issues: (params) => request(`/issues${qs({ limit: 500, ...params })}`),
  countries: () => request("/countries"),
  country: (code, params) => request(`/countries/${code}${qs({ limit: 200, ...params })}`),
  member: (key) => request(`/members/${encodeURIComponent(key)}`),
  redemptions: (params) => request(`/redemptions${qs(params)}`),
  resetDemo: () => request("/demo/reset", { method: "POST" }),
  loadSamples: (asOfDate) => request(`/demo/load_samples${qs({ as_of_date: asOfDate })}`, { method: "POST" }),
};
