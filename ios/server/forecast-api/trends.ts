// Provider logic with no I/O of its own: the caller injects key handling and fetch, so every rule is testable.

export type Query = { keywords: string[]; anchorKeyword?: string; timeRange: string; geo: string; category: number; searchType: string };
export type Point = { timestamp: number; date: string; partial?: boolean; values: Record<string, number> };
export type Failed = { keyword: string; reason: string };
export type Key = { id: string; name: string; secret: string };
export type KeyStore = {
  reserve(override: boolean, exclude: string[]): Promise<Key | null>;
  release(id: string, error: string | null, exhausted: boolean): Promise<void>;
  count(): Promise<number>;
};
type Outcome = { kind: "ok"; json: any } | { kind: "no_results" | "bad_request" | "provider_error" | "provider_quota" | "quota_guard" | "no_keys" | "invalid_key" };

export class ApiError extends Error {
  constructor(public code: string, message: string, public status = 200) { super(message); }
}

export const MAX_KEYWORDS = 25;
const PRESETS = ["now 1-H", "now 4-H", "now 1-d", "now 7-d", "today 1-m", "today 3-m", "today 12-m", "today 5-y", "all"];
const TYPES = ["web", "images", "news", "youtube", "shopping"];

export function validateQuery(raw: any): Query {
  const bad = (m: string) => new ApiError("invalid_input", m, 400);
  if (!raw || typeof raw !== "object" || !Array.isArray(raw.keywords)) throw bad("Add at least one keyword.");
  const seen = new Set<string>(), keywords: string[] = [];
  const clean = (w: unknown) => {
    if (typeof w !== "string") throw bad("Keywords must be text.");
    const s = w.trim().replace(/\s+/g, " ");
    if (s.length > 100) throw bad("Keywords can have up to 100 characters.");
    if (s.includes(",")) throw bad("A keyword can't contain a comma.");
    return s;
  };
  for (const w of raw.keywords) {
    const s = clean(w);
    if (s && !seen.has(s.toLowerCase())) { seen.add(s.toLowerCase()); keywords.push(s); }
  }
  if (!keywords.length) throw bad("Add at least one keyword.");
  if (keywords.length > MAX_KEYWORDS) throw bad(`Use up to ${MAX_KEYWORDS} keywords at once.`);
  const anchor = raw.anchorKeyword ? clean(raw.anchorKeyword) : "";
  const timeRange = String(raw.timeRange ?? "today 12-m");
  if (!PRESETS.includes(timeRange) && !/^\d{4}-\d\d-\d\d(T\d\d)? \d{4}-\d\d-\d\d(T\d\d)?$/.test(timeRange)) throw bad("That time range isn't supported.");
  const geo = raw.geo && raw.geo !== "Worldwide" ? String(raw.geo) : "";
  if (geo && !/^[A-Z]{2}(-[A-Z0-9]{1,3}){0,2}$/.test(geo)) throw bad("That location isn't supported.");
  const category = Number(raw.category ?? 0);
  if (!Number.isInteger(category) || category < 0 || category > 99999) throw bad("That category isn't supported.");
  const searchType = String(raw.searchType ?? "web");
  if (!TYPES.includes(searchType)) throw bad("That search type isn't supported.");
  return { keywords, ...(anchor ? { anchorKeyword: anchor } : {}), timeRange, geo, category, searchType };
}

export function providerURL(q: Query, words: string[], type: "TIMESERIES" | "RELATED_QUERIES", key: string): URL {
  const u = new URL("https://serpapi.com/search.json");
  const p: Record<string, string> = { engine: "google_trends", data_type: type, q: words.join(","), date: q.timeRange, hl: "en" };
  if (q.geo) p.geo = q.geo; // worldwide means no geo at all
  if (q.category) p.cat = String(q.category);
  if (q.searchType !== "web") p.gprop = q.searchType === "shopping" ? "froogle" : q.searchType;
  for (const [k, v] of Object.entries({ ...p, api_key: key })) u.searchParams.set(k, v);
  return u;
}

/** One provider search, with key rotation. Each attempt reserves and counts exactly one search. */
export async function search(q: Query, words: string[], type: "TIMESERIES" | "RELATED_QUERIES", keys: KeyStore, override: boolean, deps: { fetch: typeof fetch; deadline: number }): Promise<Outcome> {
  const exclude: string[] = [];
  let retried = false, last: Outcome = { kind: "quota_guard" };
  for (;;) {
    if (Date.now() > deps.deadline) return { kind: "provider_error" };
    const key = await keys.reserve(override, exclude);
    if (!key) return exclude.length ? last : { kind: (await keys.count()) ? "quota_guard" : "no_keys" };
    let status = 0, json: any = null;
    try {
      const res = await deps.fetch(providerURL(q, words, type, key.secret), { signal: AbortSignal.timeout(25_000) });
      status = res.status;
      json = await res.json().catch(() => null);
    } catch { /* timeout or network */ }
    const message = String(json?.error ?? "");
    if (/hasn.t returned any results|no results/i.test(message)) return { kind: "no_results" };
    if (status === 200 && json && !message) return { kind: "ok", json };
    if (status === 429 || /run out of searches/i.test(message)) {
      // An hourly throughput limit isn't an empty account, so only the latter takes the key out of rotation.
      await keys.release(key.id, "Provider limit reached (429)", /run out of searches/i.test(message));
      last = { kind: "provider_quota" };
      if (override) return last;
      exclude.push(key.id);
      continue;
    }
    if (status === 401 || status === 403) {
      await keys.release(key.id, "The provider rejected this key", false);
      last = { kind: "invalid_key" };
      exclude.push(key.id);
      continue;
    }
    await keys.release(key.id, null, false);
    if (status === 400) return { kind: "bad_request" };
    if (retried) return { kind: "provider_error" };
    retried = true;
    await new Promise((r) => setTimeout(r, 600));
  }
}

type Batch = { words: string[]; rows: Map<number, { date: string; partial: boolean; values: (number | null)[] }>; approximated: number[] };

export function readTimeline(json: any, words: string[]): Batch | null {
  const rows: Batch["rows"] = new Map(), approximated = words.map(() => 0);
  for (const p of json?.interest_over_time?.timeline_data ?? []) {
    const t = Number(p.timestamp);
    if (!Number.isFinite(t) || t <= 0) continue;
    const values: (number | null)[] = words.map(() => null);
    (p.values ?? []).forEach((v: any, i: number) => {
      const at = Number.isInteger(v.query_index) ? v.query_index : i;
      if (at < 0 || at >= words.length) return;
      if (String(v.value ?? "").trim().startsWith("<")) { values[at] = 0.5; approximated[at]++; return; }
      const n = Number(v.extracted_value ?? v.value);
      if (v.extracted_value != null || (v.value != null && v.value !== "")) values[at] = Number.isFinite(n) ? n : null;
    });
    rows.set(t, { date: String(p.date ?? ""), partial: p.partial_data === true, values });
  }
  return rows.size ? { words, rows, approximated } : null;
}

const mean = (v: number[]) => v.length ? v.reduce((a, b) => a + b, 0) / v.length : 0;
const column = (b: Batch, i: number) => [...b.rows.values()].map((r) => r.values[i]).filter((v): v is number => v != null);

/**
 * Up to five keywords share one request and so one scale. More are fetched in further groups that repeat one
 * "bridge" keyword; each group is rescaled so the bridge matches. A group whose bridge shows no interest can't
 * be calibrated and is reported as its own scale.
 */
export async function fetchTimeseries(q: Query, keys: KeyStore, override: boolean, deps: { fetch: typeof fetch; deadline: number }) {
  const anchor = q.anchorKeyword;
  const all = anchor ? [anchor, ...q.keywords.filter((k) => k.toLowerCase() !== anchor.toLowerCase())] : q.keywords;
  const failed: Failed[] = [], merged = new Map<number, Point>(), groups: Record<string, number> = {};
  let bridge: { word: string; rows: Map<number, number> } | null = null, approximated = 0, extraGroup = 0, calibrated = false;
  const queue: string[][] = [];

  const add = (b: Batch, skipBridge: boolean) => {
    let factor = 1, group = 0;
    if (bridge) {
      const pairs = [...b.rows].flatMap(([t, r]) => r.values[0] != null && bridge!.rows.has(t) ? [[r.values[0]!, bridge!.rows.get(t)!]] : []);
      const here = mean(pairs.map((p) => p[0])), base = mean(pairs.map((p) => p[1]));
      if (skipBridge && here > 0 && base > 0) { factor = base / here; calibrated = true; } else group = ++extraGroup;
    }
    b.words.forEach((w, i) => {
      if (skipBridge && i === 0) return;
      if (!column(b, i).length) { failed.push({ keyword: w, reason: "no_results" }); return; }
      groups[w] = group;
      approximated += b.approximated[i];
      for (const [t, r] of b.rows) {
        const p = merged.get(t) ?? { timestamp: t, date: r.date, values: {} };
        if (r.partial) p.partial = true;
        if (r.values[i] != null) p.values[w] = r.values[i]! * factor;
        merged.set(t, p);
      }
    });
  };

  const run = async (words: string[]) => {
    const withBridge = bridge ? [bridge.word, ...words] : words;
    const r = await search(q, withBridge, "TIMESERIES", keys, override, deps);
    const batch = r.kind === "ok" ? readTimeline(r.json, withBridge) : null;
    if (batch) return { batch, bridged: !!bridge, words };
    // The provider refused the group as a whole: isolate the keyword it dislikes.
    if (r.kind === "bad_request" && words.length > 1) { words.forEach((w) => queue.push([w])); return null; }
    const reason = r.kind === "ok" ? "no_results" : r.kind;
    words.forEach((w) => failed.push({ keyword: w, reason }));
    return null;
  };

  // First group sets the scale. If it fails, the next one does.
  const rest = [...all];
  while (rest.length && !bridge) {
    const words = rest.splice(0, 5);
    const out = await run(words);
    if (!out) { while (queue.length && !bridge) { const o = await run(queue.shift()!); if (o) setBase(o.batch); } } else setBase(out.batch);
  }
  function setBase(b: Batch) {
    add(b, false);
    const ranked = b.words.map((w, i) => ({ w, i, m: mean(column(b, i)) })).sort((x, y) => y.m - x.m);
    const pick = ranked.find((x) => x.w === anchor && x.m > 0) ?? ranked[0];
    bridge = { word: pick.w, rows: new Map([...b.rows].flatMap(([t, r]) => r.values[pick.i] != null ? [[t, r.values[pick.i]!] as [number, number]] : [])) };
  }
  while (rest.length) queue.push(rest.splice(0, 4));
  while (queue.length) {
    const outs = await Promise.all(queue.splice(0, 3).map(run));
    for (const o of outs) if (o) add(o.batch, o.bridged);
  }

  // Keep the 0–100 convention when a later group rises above the first group's peak.
  const data = [...merged.values()].sort((a, b) => a.timestamp - b.timestamp);
  const top: Record<number, number> = {};
  for (const p of data) for (const [w, v] of Object.entries(p.values)) top[groups[w]] = Math.max(top[groups[w]] ?? 0, v);
  for (const p of data) for (const w of Object.keys(p.values)) {
    const m = top[groups[w]];
    p.values[w] = Math.round((calibrated && m > 100 ? p.values[w] * 100 / m : p.values[w]) * 100) / 100;
  }
  const keywords = all.filter((w) => w in groups);
  return {
    data, keywords, failedKeywords: failed, approximated,
    scale: { mode: extraGroup ? "separate" : calibrated ? "calibrated" : "shared", groups, ...(calibrated ? { bridge: (bridge as any)?.word } : {}) },
  };
}

export async function fetchRelated(q: Query, words: string[], keys: KeyStore, override: boolean, deps: { fetch: typeof fetch; deadline: number }) {
  const relatedQueries: Record<string, { top: unknown[]; rising: unknown[] }> = {}, relatedFailed: string[] = [];
  const queue = [...words];
  const map = (list: any) => (Array.isArray(list) ? list : []).slice(0, 25).map((x: any) => ({
    query: String(x.query ?? ""), value: String(x.value ?? ""), extractedValue: typeof x.extracted_value === "number" ? x.extracted_value : null,
    link: typeof x.link === "string" && x.link.startsWith("https://") ? x.link : null,
  }));
  await Promise.all([0, 1, 2].map(async () => {
    for (let w = queue.shift(); w !== undefined; w = queue.shift()) {
      const r = await search(q, [w], "RELATED_QUERIES", keys, override, deps).catch(() => ({ kind: "provider_error" as const }));
      if (r.kind === "ok") relatedQueries[w] = { top: map(r.json.related_queries?.top), rising: map(r.json.related_queries?.rising) };
      else if (r.kind === "no_results") relatedQueries[w] = { top: [], rising: [] };
      else relatedFailed.push(w);
    }
  }));
  return { relatedQueries, relatedFailed };
}

export const REASONS: Record<string, string> = {
  no_results: "Google Trends has no data for these keywords and settings. Try a longer time range or another location.",
  bad_request: "Google Trends couldn't read these keywords. Check the spelling and try again.",
  provider_error: "The trends provider didn't answer in time. Try again in a moment.",
  provider_quota: "The trends provider says its search limit is used up (429).",
  quota_guard: "All API keys have reached the app's own monthly search guard.",
  no_keys: "Live search isn't set up yet. An admin needs to add a SerpApi key.",
  invalid_key: "The trends provider rejected the API key. An admin needs to check it.",
};

export function overallError(failed: Failed[]): ApiError {
  const order = ["no_keys", "invalid_key", "provider_quota", "quota_guard", "provider_error", "bad_request", "no_results"];
  const code = order.find((c) => failed.some((f) => f.reason === c)) ?? "provider_error";
  return new ApiError(code, REASONS[code]);
}

/** Plain readable text: the app sets section titles in bold itself. */
export function plainText(s: string): string {
  return s.replace(/\r/g, "").replace(/^\s{0,3}#{1,6}\s*/gm, "").replace(/\*\*|__|`/g, "").replace(/^\s*[*•-]\s+/gm, "").replace(/\n{3,}/g, "\n\n").trim();
}
