import { fireEvent, render, screen } from "@testing-library/react";
import { afterEach, describe, expect, it, vi } from "vitest";

import {
  describe as describeQuery,
  getShare,
  googleTrendsURL,
  tickLabel,
  ticks,
} from "../lib/forecast-share";
import { Viewer } from "../routes/s.$id";

const query = {
  keywords: ["Dave’s chicken", "tea"],
  timeRange: "all",
  geo: "",
  category: 0,
  searchType: "shopping",
};
const snapshot = {
  keywords: query.keywords,
  scale: { mode: "shared" },
  data: [0, 1, 2].map((i) => ({
    timestamp: 1_700_000_000 + i * 604_800,
    date: `Week ${i}`,
    values: { "Dave’s chicken": i, tea: null },
  })),
};
afterEach(() => vi.unstubAllGlobals());

describe("shared chart", () => {
  it("sends the id in the body and surfaces the server's message", async () => {
    const f = vi.fn(async () =>
      Response.json(
        { ok: false, error: { code: "share_expired", message: "This link has expired." } },
        { status: 410 },
      ),
    );
    vi.stubGlobal("fetch", f);
    await expect(getShare("abcdefghijkl")).rejects.toThrow("This link has expired.");
    expect(
      JSON.parse((f.mock.calls[0] as unknown as [string, RequestInit])[1].body as string),
    ).toEqual({ action: "share_get", id: "abcdefghijkl" });
  });
  it("shows the first keyword, toggles others and has no private controls", () => {
    vi.stubGlobal(
      "ResizeObserver",
      class {
        observe() {}
        unobserve() {}
        disconnect() {}
      },
    );
    render(<Viewer query={query} snapshot={snapshot} />);
    const tea = screen.getByRole("button", { name: "tea" });
    expect(
      screen.getByRole("button", { name: "Dave’s chicken" }).getAttribute("aria-pressed"),
    ).toBe("true");
    expect(tea.getAttribute("aria-pressed")).toBe("false");
    fireEvent.click(tea);
    expect(tea.getAttribute("aria-pressed")).toBe("true");
    expect(screen.queryByText(/save|admin|log ?in/i)).toBeNull();
  });
  it("omits worldwide geo and labels dates once", () => {
    expect(describeQuery(query)).toBe("All time · Worldwide · Shopping");
    const u = new URL(googleTrendsURL(query));
    expect(u.searchParams.has("geo")).toBe(false);
    expect(u.searchParams.get("gprop")).toBe("froogle");
    const a = Date.UTC(2004, 0, 1) / 1000,
      b = Date.UTC(2026, 11, 1) / 1000;
    const labels = ticks(a, b).map((t) => tickLabel(t, (b - a) / 86400));
    expect(new Set(labels).size).toBe(labels.length);
    expect(labels[0]).toBe("2004");
  });
});
