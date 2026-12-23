import { z } from "zod";

/** Public endpoint of the Forecast app's server. It returns only what someone chose to share. */
const API =
  import.meta.env["VITE_FORECAST_API_URL"] ??
  "https://qxicmbqqyedtggaowvrr.supabase.co/functions/v1/forecast-api";

const query = z.object({
  keywords: z.array(z.string()),
  anchorKeyword: z.string().optional(),
  timeRange: z.string(),
  geo: z.string(),
  category: z.number(),
  searchType: z.string(),
});
const snapshot = z.object({
  data: z.array(
    z.object({
      timestamp: z.number(),
      date: z.string(),
      values: z.record(z.string(), z.number().nullable()),
    }),
  ),
  keywords: z.array(z.string()),
  scale: z.object({ mode: z.string() }),
});
const reply = z.union([
  z.object({ ok: z.literal(true), query, snapshot: snapshot.nullable() }),
  z.object({ ok: z.literal(false), error: z.object({ code: z.string(), message: z.string() }) }),
]);

export type SharedQuery = z.infer<typeof query>;
export type SharedSnapshot = z.infer<typeof snapshot>;

export async function getShare(id: string) {
  const res = await fetch(API, {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ action: "share_get", id }),
  });
  const body = reply.parse(await res.json());
  if (!body.ok) throw new Error(body.error.message);
  return body;
}

const RANGES: Record<string, string> = {
  "now 1-H": "Past hour",
  "now 4-H": "Past 4 hours",
  "now 1-d": "Past day",
  "now 7-d": "Past 7 days",
  "today 1-m": "Past 30 days",
  "today 3-m": "Past 90 days",
  "today 12-m": "Past 12 months",
  "today 5-y": "Past 5 years",
  all: "All time",
};
const TYPES: Record<string, string> = {
  web: "Web Search",
  images: "Images",
  news: "News",
  youtube: "YouTube",
  shopping: "Shopping",
};

export function describe(q: SharedQuery): string {
  const place = q.geo
    ? (new Intl.DisplayNames("en", { type: "region" }).of(q.geo.slice(0, 2)) ?? q.geo)
    : "Worldwide";
  return `${RANGES[q.timeRange] ?? q.timeRange.replace(" ", " to ")} · ${place} · ${TYPES[q.searchType] ?? q.searchType}`;
}

export function googleTrendsURL(q: SharedQuery): string {
  const u = new URL("https://trends.google.com/trends/explore");
  u.searchParams.set("date", q.timeRange);
  if (q.geo) u.searchParams.set("geo", q.geo);
  if (q.category) u.searchParams.set("cat", String(q.category));
  if (q.searchType !== "web")
    u.searchParams.set("gprop", q.searchType === "shopping" ? "froogle" : q.searchType);
  const words = [...(q.anchorKeyword ? [q.anchorKeyword] : []), ...q.keywords];
  u.searchParams.set("q", words.slice(0, 5).join(","));
  return u.toString().replaceAll("+", "%20");
}

/** Axis text for real dates: years, quarters, days or times depending on the span. */
export function tickLabel(seconds: number, spanDays: number): string {
  const d = new Date(seconds * 1000);
  if (spanDays > 900) return String(d.getUTCFullYear());
  if (spanDays > 270)
    return `Q${Math.floor(d.getUTCMonth() / 3) + 1} ’${String(d.getUTCFullYear()).slice(2)}`;
  if (spanDays > 2)
    return d.toLocaleDateString("en-US", { month: "short", day: "numeric", timeZone: "UTC" });
  return d.toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit" });
}

/** Ticks on calendar boundaries for long spans, so a year or quarter is never labeled twice. */
export function ticks(from: number, to: number, count = 5): number[] {
  const days = (to - from) / 86400;
  if (days <= 0) return [from];
  if (days <= 270) {
    return Array.from({ length: count }, (_, i) => from + ((to - from) * (i + 0.5)) / count);
  }
  const months = days > 900 ? 12 : 3;
  const out: number[] = [];
  for (let y = new Date(from * 1000).getUTCFullYear(); ; y++) {
    for (let m = 0; m < 12; m += months) {
      const t = Date.UTC(y, m, 1) / 1000;
      if (t > to) {
        const step = Math.ceil(out.length / (count + 1));
        return out.filter((_, i) => i % Math.max(1, step) === 0);
      }
      if (t >= from) out.push(t);
    }
  }
}
