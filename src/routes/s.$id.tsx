import { useQuery } from "@tanstack/react-query";
import { createFileRoute } from "@tanstack/react-router";
import { BarChart3, ExternalLink, LineChart as LineIcon } from "lucide-react";
import { useState } from "react";
import {
  Bar,
  CartesianGrid,
  ComposedChart,
  Line,
  ResponsiveContainer,
  Tooltip,
  XAxis,
  YAxis,
} from "recharts";

import logo from "../assets/forecast.svg";
import {
  describe,
  getShare,
  googleTrendsURL,
  tickLabel,
  ticks,
  type SharedQuery,
  type SharedSnapshot,
} from "../lib/forecast-share";

export const Route = createFileRoute("/s/$id")({
  head: () => ({
    meta: [
      { title: "Shared chart | Forecast" },
      { name: "description", content: "A search-interest comparison shared from Forecast." },
      { property: "og:title", content: "Shared chart | Forecast" },
      {
        property: "og:description",
        content: "A search-interest comparison shared from Forecast.",
      },
      { name: "robots", content: "noindex" },
    ],
  }),
  component: SharedChart,
});

const COLORS = ["#009445", "#8A5CC0", "#D9742B", "#2F6FDB", "#D0487A", "#C98A00", "#1A1A1A"];
const pill =
  "inline-flex min-h-11 items-center justify-center gap-2 rounded-full border border-neutral-200 bg-white px-4 text-sm font-medium";

export function SharedChart() {
  const { id } = Route.useParams();
  const share = useQuery({
    queryKey: ["share", id],
    queryFn: () => getShare(id),
    retry: false,
    staleTime: Infinity,
  });
  return (
    <div className="min-h-screen bg-[#F7F7F7] text-[#0D0D0D]">
      <main className="mx-auto max-w-4xl px-4 py-6">
        <img src={logo} alt="Forecast" className="mb-6 h-7 w-auto" />
        {share.isPending && <p role="status">Loading chart…</p>}
        {share.isError && (
          <div role="alert" className="space-y-4">
            <p>
              {share.error.message.startsWith("This link")
                ? share.error.message
                : "This chart couldn’t be loaded."}
            </p>
            <button className={pill} onClick={() => share.refetch()}>
              Try again
            </button>
          </div>
        )}
        {share.data && <Viewer query={share.data.query} snapshot={share.data.snapshot} />}
      </main>
    </div>
  );
}

/** Everything a visitor changes here stays in this tab. */
export function Viewer({
  query,
  snapshot,
}: {
  query: SharedQuery;
  snapshot: SharedSnapshot | null;
}) {
  const words = snapshot?.keywords ?? query.keywords;
  const [shown, setShown] = useState(() => new Set(words.slice(0, 1)));
  const [bars, setBars] = useState(() => new Set<string>());
  const [colors, setColors] = useState<Record<string, string>>({});
  const color = (w: string) => colors[w] ?? COLORS[words.indexOf(w)] ?? "#8A8A8A";
  const flip = (set: Set<string>, w: string) => {
    const next = new Set(set);
    if (!next.delete(w)) next.add(w);
    return next;
  };
  const link = (
    <a className={pill} href={googleTrendsURL(query)} target="_blank" rel="noreferrer">
      Open in Google Trends <ExternalLink className="size-4" aria-hidden />
    </a>
  );
  if (!snapshot?.data.length) {
    return (
      <section className="space-y-4 rounded-3xl border border-neutral-200 bg-white p-5">
        <h1 className="text-2xl font-semibold tracking-tight">{words.join(", ")}</h1>
        <p className="text-sm text-neutral-600">{describe(query)}</p>
        <p>This link has the comparison’s settings but no saved chart.</p>
        {link}
      </section>
    );
  }

  const data = snapshot.data;
  const from = data[0]!.timestamp;
  const to = data[data.length - 1]!.timestamp;
  const span = (to - from) / 86400;
  const visible = words.filter((w) => shown.has(w));
  return (
    <section className="rounded-3xl border border-neutral-200 bg-white p-4 sm:p-6">
      <h1 className="text-2xl font-semibold tracking-tight">Trends</h1>
      <p className="mb-4 text-sm text-neutral-600">{describe(query)}</p>
      <div
        className="h-[300px] sm:h-[380px]"
        role="img"
        aria-label={`Chart of ${visible.join(", ")}`}
      >
        <ResponsiveContainer width="100%" height="100%">
          <ComposedChart data={data} margin={{ top: 8, right: 12, bottom: 0, left: -20 }}>
            <CartesianGrid vertical={false} stroke="#E8E8E8" />
            <XAxis
              dataKey="timestamp"
              type="number"
              domain={["dataMin", "dataMax"]}
              ticks={ticks(from, to)}
              tickFormatter={(t: number) => tickLabel(t, span)}
              tick={{ fontSize: 12, fill: "#5C5C5C" }}
              padding={bars.size ? { left: 12, right: 12 } : undefined}
            />
            <YAxis tick={{ fontSize: 12, fill: "#5C5C5C" }} domain={[0, "auto"]} />
            <Tooltip
              labelFormatter={(_, p) => p[0]?.payload.date ?? ""}
              formatter={(v: number) => Math.round(v * 10) / 10}
              isAnimationActive={false}
            />
            {visible
              .filter((w) => bars.has(w))
              .map((w) => (
                <Bar
                  key={w}
                  name={w}
                  dataKey={(d) => d.values[w]}
                  fill={color(w)}
                  fillOpacity={0.8}
                  radius={[3, 3, 0, 0]}
                  isAnimationActive={false}
                />
              ))}
            {visible
              .filter((w) => !bars.has(w))
              .map((w) => (
                <Line
                  key={w}
                  name={w}
                  dataKey={(d) => d.values[w]}
                  stroke={color(w)}
                  strokeWidth={2}
                  dot={false}
                  isAnimationActive={false}
                />
              ))}
          </ComposedChart>
        </ResponsiveContainer>
      </div>
      <ul className="mt-4 divide-y divide-neutral-100">
        {words.map((w) => {
          const on = shown.has(w);
          return (
            <li key={w} className="flex items-center gap-1">
              <button
                aria-pressed={on}
                onClick={() => setShown((s) => flip(s, w))}
                className="flex min-h-11 min-w-0 flex-1 items-center gap-3 text-left"
              >
                <span className="size-3 shrink-0 rounded-full" style={{ background: color(w) }} />
                <span className={on ? "break-words" : "break-words text-neutral-500 line-through"}>
                  {w}
                </span>
              </button>
              <button
                aria-label={`Show ${w} as ${bars.has(w) ? "a line" : "bars"}`}
                onClick={() => setBars((s) => flip(s, w))}
                className="grid size-11 place-items-center"
              >
                {bars.has(w) ? <LineIcon className="size-5" /> : <BarChart3 className="size-5" />}
              </button>
              <input
                type="color"
                aria-label={`Color for ${w}`}
                value={color(w)}
                onChange={(e) => setColors((c) => ({ ...c, [w]: e.target.value }))}
                className="size-11 cursor-pointer bg-transparent p-2"
              />
            </li>
          );
        })}
      </ul>
      {snapshot.scale.mode === "separate" && (
        <p className="mt-3 text-sm text-neutral-600">
          Some keywords use different scales. Compare their shapes, not their heights.
        </p>
      )}
      <div className="mt-4">{link}</div>
    </section>
  );
}
