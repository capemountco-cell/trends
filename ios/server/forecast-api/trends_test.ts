import { assertEquals, assertThrows, assertAlmostEquals } from "jsr:@std/assert@1";
import { ApiError, fetchRelated, fetchTimeseries, Key, KeyStore, overallError, plainText, providerURL, search, validateQuery } from "./trends.ts";

const q = (keywords: string[], extra = {}) => validateQuery({ keywords, ...extra });

/** Mirrors forecast_reserve_key: synchronous pick and count, so it is atomic here as the lock is there. */
function store(keys: (Key & { used: number; isDefault?: boolean; exhausted?: boolean })[], limit = 249) {
  const picks: string[] = [];
  const s: KeyStore = {
    reserve: (override, exclude) => {
      const k = [...keys].sort((a, b) => Number(!!b.isDefault) - Number(!!a.isDefault)).find((k) => !exclude.includes(k.id) && (override || (k.used < limit && !k.exhausted)));
      if (!k) return Promise.resolve(null);
      k.used++; picks.push(k.id);
      return Promise.resolve(k);
    },
    release: (id, _e, ex) => { const k = keys.find((k) => k.id === id)!; k.used--; if (ex) k.exhausted = true; return Promise.resolve(); },
    count: () => Promise.resolve(keys.length),
  };
  return { s, picks, keys };
}
const one = () => store([{ id: "a", name: "A", secret: "sa", used: 0 }]);

/** A provider with true volumes: each request is normalized to its own peak, like Google Trends. */
function provider(volume: Record<string, number[]>, opts: { status?: (u: URL) => number | undefined } = {}) {
  const urls: URL[] = [];
  const f = ((u: URL) => {
    urls.push(u);
    const st = opts.status?.(u);
    if (st === 429) return Promise.resolve(Response.json({ error: "Your account has run out of searches." }, { status: 429 }));
    if (st) return Promise.resolve(Response.json({ error: "x" }, { status: st }));
    const words = u.searchParams.get("q")!.split(",");
    if (u.searchParams.get("data_type") === "RELATED_QUERIES") {
      return Promise.resolve(Response.json({ related_queries: { top: [{ query: "t " + words[0], value: "100", extracted_value: 100 }], rising: [{ query: "r", value: "+250%", extracted_value: 250 }, { query: "b", value: "Breakout", extracted_value: 8700 }] } }));
    }
    const known = words.filter((w) => volume[w]);
    if (!known.length) return Promise.resolve(Response.json({ error: "Google Trends hasn't returned any results for this query." }));
    const peak = Math.max(...known.flatMap((w) => volume[w]));
    return Promise.resolve(Response.json({ interest_over_time: { timeline_data: volume[known[0]].map((_, i) => ({
      date: `d${i}`, timestamp: String(1700000000 + i * 604800),
      values: words.map((w, j) => { const v = (volume[w]?.[i] ?? 0) / peak * 100; return { query: w, query_index: j, value: v > 0 && v < 1 ? "<1" : String(v), extracted_value: v < 1 ? 0 : v }; }),
    })) } }));
  }) as unknown as typeof fetch;
  return { deps: { fetch: f, deadline: Date.now() + 60_000 }, urls };
}

Deno.test("validation and provider parameters", () => {
  const w = q(["a", " A ", "Dave’s  chicken"], { geo: "Worldwide", searchType: "shopping", timeRange: "all" });
  assertEquals(w.keywords, ["a", "Dave’s chicken"]);
  for (const t of ["TIMESERIES", "RELATED_QUERIES"] as const) {
    const u = providerURL(w, ["a"], t, "k");
    assertEquals(u.searchParams.has("geo"), false);
    assertEquals(u.searchParams.get("gprop"), "froogle");
    assertEquals(u.searchParams.get("date"), "all");
  }
  assertEquals(providerURL(q(["a"]), ["a"], "TIMESERIES", "k").searchParams.has("gprop"), false);
  for (const bad of [{}, { keywords: [] }, { keywords: [1] }, { keywords: ["a"], timeRange: "2004-present" }, { keywords: ["a"], geo: "x&y" }, { keywords: Array.from({ length: 26 }, (_, i) => "k" + i) }]) {
    assertThrows(() => validateQuery(bad), ApiError);
  }
});

Deno.test("five keywords use one search and one scale", async () => {
  const k = one(), p = provider({ a: [100, 50], b: [10, 0], c: [1, 1], d: [2, 2], e: [3, 3] });
  const r = await fetchTimeseries(q(["a", "b", "c", "d", "e"]), k.s, false, p.deps);
  assertEquals(p.urls.length, 1); assertEquals(k.keys[0].used, 1);
  assertEquals(r.scale.mode, "shared");
  assertEquals(r.data[1].values.b, 0);
});

Deno.test("larger sets are calibrated back to true ratios", async () => {
  const vol: Record<string, number[]> = {};
  for (let i = 1; i <= 11; i++) vol["k" + i] = [i * 10, i * 20, i * 15];
  const p = provider(vol), r = await fetchTimeseries(q(Object.keys(vol)), one().s, false, p.deps);
  assertEquals(r.scale.mode, "calibrated"); assertEquals(r.keywords.length, 11); assertEquals(r.failedKeywords, []);
  assertEquals(p.urls.length, 3);
  assertAlmostEquals(r.data[0].values.k11 / r.data[0].values.k1, 11, 0.05);
  assertEquals(Math.max(...r.data.flatMap((d) => Object.values(d.values))), 100);
});

Deno.test("the anchor is the bridge when it has data", async () => {
  const p = provider({ z: [50, 50], a: [1, 2], b: [1, 2], c: [1, 2], d: [1, 2], e: [90, 90], f: [5, 5] });
  const r = await fetchTimeseries(q(["a", "b", "c", "d", "e", "f"], { anchorKeyword: "z" }), one().s, false, p.deps);
  assertEquals(r.scale.bridge, "z"); assertEquals(r.keywords[0], "z");
});

Deno.test("a group that can't be calibrated is reported, not faked", async () => {
  const p = provider({ a: [1, 1], b: [1, 1], c: [1, 1], d: [1, 1], e: [1, 1], huge: [1e9, 1e9] });
  const inner = p.deps.fetch;
  p.deps.fetch = (async (u: URL) => { const j = await (await inner(u)).json(); for (const t of j.interest_over_time.timeline_data) for (const v of t.values) if (v.value === "<1") v.value = "0"; return Response.json(j); }) as unknown as typeof fetch;
  const r = await fetchTimeseries(q(["a", "b", "c", "d", "e", "huge"]), one().s, false, p.deps);
  assertEquals(r.scale.mode, "separate"); assertEquals(r.scale.groups.a !== r.scale.groups.huge, true);
});

Deno.test("partial success keeps the good keywords", async () => {
  const vol: Record<string, number[]> = { a: [5, 9], b: [3, 3], c: [1, 1], d: [1, 1], e: [1, 1], f: [2, 2] };
  const p = provider(vol, { status: (u) => u.searchParams.get("q")!.includes("f") ? 500 : undefined });
  const r = await fetchTimeseries(q(["a", "b", "c", "d", "e", "f"]), one().s, false, p.deps);
  assertEquals(r.keywords, ["a", "b", "c", "d", "e"]);
  assertEquals(r.failedKeywords, [{ keyword: "f", reason: "provider_error" }]);
  assertEquals(r.data.some((d) => "f" in d.values), false);
});

Deno.test("a refused group is split to isolate the bad keyword", async () => {
  const p = provider({ a: [5, 9], b: [3, 3] }, { status: (u) => u.searchParams.get("q")!.includes("bad") ? 400 : undefined });
  const r = await fetchTimeseries(q(["bad", "a", "b"]), one().s, false, p.deps);
  assertEquals(r.keywords, ["a", "b"]); assertEquals(r.failedKeywords, [{ keyword: "bad", reason: "bad_request" }]);
  assertAlmostEquals(r.data[1].values.a / r.data[1].values.b, 3, 0.05);
});

Deno.test("no data anywhere", async () => {
  const r = await fetchTimeseries(q(["x", "y"]), one().s, false, provider({}).deps);
  assertEquals(overallError(r.failedKeywords).code, "no_results");
});

Deno.test("concurrent work rotates at 249", async () => {
  const k = store([{ id: "a", name: "A", secret: "sa", used: 247, isDefault: true }, { id: "b", name: "B", secret: "sb", used: 0 }]);
  const p = provider({ w: [1] });
  await Promise.all(Array.from({ length: 10 }, () => search(q(["w"]), ["w"], "TIMESERIES", k.s, false, p.deps)));
  assertEquals(k.keys.map((x) => x.used), [249, 8]);
  assertEquals(p.urls.filter((u) => u.searchParams.get("api_key") === "sa").length, 2);
});

Deno.test("guard, override and a real 429", async () => {
  const k = store([{ id: "a", name: "A", secret: "sa", used: 249, isDefault: true }]);
  const ok = provider({ w: [1] });
  assertEquals((await search(q(["w"]), ["w"], "TIMESERIES", k.s, false, ok.deps)).kind, "quota_guard");
  assertEquals((await search(q(["w"]), ["w"], "TIMESERIES", k.s, true, ok.deps)).kind, "ok");
  const dry = provider({}, { status: () => 429 });
  assertEquals((await search(q(["w"]), ["w"], "TIMESERIES", k.s, true, dry.deps)).kind, "provider_quota");
  assertEquals(dry.urls.length, 1, "override must not switch keys");
  assertEquals(k.keys[0].used, 250, "a refused search isn't counted");
  assertEquals((await search(q(["w"]), ["w"], "TIMESERIES", store([]).s, false, ok.deps)).kind, "no_keys");
});

Deno.test("an exhausted key hands over to the backup", async () => {
  const k = store([{ id: "a", name: "A", secret: "sa", used: 3, isDefault: true }, { id: "b", name: "B", secret: "sb", used: 0 }]);
  const p = provider({ w: [1] }, { status: (u) => u.searchParams.get("api_key") === "sa" ? 429 : undefined });
  assertEquals((await search(q(["w"]), ["w"], "TIMESERIES", k.s, false, p.deps)).kind, "ok");
  assertEquals(k.picks, ["a", "b"]); assertEquals(k.keys[0].exhausted, true);
});

Deno.test("seven keys are drained one after another until all are finished", async () => {
  // SerpApi itself says when each key is out: 2 searches per key here.
  const left: Record<string, number> = {};
  const k = store(Array.from({ length: 7 }, (_, i) => { left["s" + i] = 2; return { id: "k" + i, name: "K" + i, secret: "s" + i, used: 0, isDefault: i === 0 }; }));
  const good = provider({ w: [1] }), used: string[] = [];
  const deps = { deadline: Date.now() + 60_000, fetch: ((u: URL) => {
    const key = u.searchParams.get("api_key")!;
    if (left[key] === 0) return Promise.resolve(Response.json({ error: "Your account has run out of searches." }, { status: 429 }));
    left[key]--; used.push(key);
    return good.deps.fetch(u);
  }) as unknown as typeof fetch };
  for (let i = 0; i < 14; i++) assertEquals((await search(q(["w"]), ["w"], "TIMESERIES", k.s, false, deps)).kind, "ok", `search ${i + 1}`);
  assertEquals(used.join(""), "s0s0s1s1s2s2s3s3s4s4s5s5s6s6");
  assertEquals((await search(q(["w"]), ["w"], "TIMESERIES", k.s, false, deps)).kind, "provider_quota");
  assertEquals(k.keys.every((x) => x.exhausted && x.used === 2), true);
});

Deno.test("related failures stay separate and keep real growth text", async () => {
  const p = provider({}, { status: (u) => u.searchParams.get("q") === "y" ? 500 : undefined });
  const r = await fetchRelated(q(["x", "y"]), ["x", "y"], one().s, false, p.deps);
  assertEquals(r.relatedFailed, ["y"]);
  assertEquals(r.relatedQueries.x.rising.map((v: any) => v.value), ["+250%", "Breakout"]);
});

Deno.test("plain text", () => assertEquals(plainText("## **Market Position**\n- a\n\n\n\nb `c`"), "Market Position\na\n\nb c"));
