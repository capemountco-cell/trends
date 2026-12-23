import XCTest
@testable import ForecastCore

func series(_ ids: [String]) -> [SeriesInfo] { ids.map { .init(id: $0, keyword: $0) } }
func daily(_ cols: [String: [Double?]], scale: ScaleInfo = .init(mode: .shared), step: Double = 7) -> TrendsDataset {
    let n = cols.values.map(\.count).max() ?? 0
    let samples = (0..<n).map { i in
        Sample(time: Date(timeIntervalSince1970: 1_700_000_000 + Double(i) * step * 86400), label: "p\(i)", values: cols.compactMapValues { $0[i] })
    }
    return TrendsDataset(query: TrendsQuery(keywords: cols.keys.sorted()), series: series(cols.keys.sorted()), samples: samples, scale: scale, source: .provider)
}

final class StateTests: XCTestCase {
    func testOnlyFirstVisible() {
        XCTAssertEqual(ChartState(series: series(["a app", "b", "c"])).visible, ["a app"])
    }

    func testToggleAndToggleAll() {
        var s = ChartState(series: series(["cal ai", "cal app", "c"]))
        s.toggle("cal app"); XCTAssertEqual(s.visible, ["cal ai", "cal app"])
        s.toggle("cal app"); s.toggle("cal app"); XCTAssertTrue(s.isVisible("cal app"))
        s.toggleAll(); XCTAssertEqual(s.visible, [])
        s.toggleAll(); XCTAssertEqual(s.visible.count, 3)
    }

    func testTrend() {
        let ids = (0..<7).map { "k\($0)" }
        let d = daily(Dictionary(uniqueKeysWithValues: ids.enumerated().map { ($1, [Double($0), Double($0) + 1]) }))
        var s = ChartState(series: d.series)
        s.styles["k6"] = SeriesStyle(color: "#123456", kind: .bar)
        let before = s
        XCTAssertEqual(s.toggleTrend(d), .on(count: 5))
        XCTAssertEqual(s.leaders, ["k6", "k5", "k4", "k3", "k2"])
        XCTAssertEqual(Set(s.leaders.map { s.style($0).color }).count, 5)
        XCTAssertEqual(s.style("k6").kind, .bar)
        XCTAssertEqual(s.style("k0").color, SeriesStyle.neutral)
        XCTAssertTrue(s.isVisible("k2"))
        XCTAssertEqual(s.toggleTrend(d), .off)
        XCTAssertEqual(s, before)
    }

    func testTrendRefusesSeparateScales() {
        let d = daily(["a": [1, 2], "b": [5, 6]], scale: ScaleInfo(mode: .separate, groups: ["a": 0, "b": 1]))
        var s = ChartState(series: d.series)
        XCTAssertEqual(s.toggleTrend(d), .notComparable)
        XCTAssertFalse(s.isTrendActive)
        XCTAssertEqual(Analysis(d).comparisons, [])
    }

    func testSegmentsBreakAtMissing() {
        XCTAssertEqual(daily(["a": [1, nil, 0, 4]]).segments("a").map(\.count), [1, 2])
    }

    func testTicks() {
        let utc = TimeZone(identifier: "UTC")!
        func d(_ s: String) -> Date { CSVImporter.parseDate(s)! }
        func labels(_ a: String, _ b: String) -> [String] { AxisPlanner.ticks(for: d(a)...d(b), timeZone: utc).map(\.label) }
        XCTAssertEqual(labels("2004-01-01", "2026-12-01"), ["2005", "2010", "2015", "2020", "2025"])
        XCTAssertEqual(labels("2025-12-20", "2026-12-20"), ["Q1 ’26", "Q2 ’26", "Q3 ’26", "Q4 ’26"])
        XCTAssertEqual(labels("2026-01-01", "2026-01-31").first, "Jan 1")
        XCTAssertLessThanOrEqual(labels("2026-01-01T00:00", "2026-01-02T00:00").count, 6)
        XCTAssertEqual(labels("2026-01-01", "2026-01-01"), ["Jan 1, 2026"])
        for days in [1.0, 0.04, 3, 7, 30, 90, 366, 1000, 5000, 9000] {
            let t = AxisPlanner.ticks(for: d("2010-03-04")...d("2010-03-04").addingTimeInterval(days * 86400), timeZone: utc)
            XCTAssertTrue((2...7).contains(t.count), "\(days): \(t.map(\.label))")
            XCTAssertEqual(Set(t.map(\.date)).count, t.count)
        }
    }

    func testDashboardList() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!; cal.firstWeekday = 2
        let now = CSVImporter.parseDate("2026-12-23T12:00")! // a Wednesday
        let data = daily(["pizza": [1, 2]])
        func dash(_ n: String, _ date: String?) -> SavedDashboard {
            SavedDashboard(name: n, createdAt: date.flatMap(CSVImporter.parseDate), dataset: data, styles: [:], annotations: [])
        }
        let all = [dash("b today", "2026-12-23"), dash("a mon", "2026-12-21"), dash("c sun", "2026-12-20"), dash("d nov", "2026-11-30"), dash("legacy", nil)]
        func names(_ f: DateFilter, _ s: DashboardSort = .newest, pin: Set<UUID> = [], search: String = "") -> [String] {
            DashboardList.arrange(all, search: search, filter: f, sort: s, pinned: pin, now: now, calendar: cal).map(\.name)
        }
        XCTAssertEqual(names(.today), ["b today"])
        XCTAssertEqual(names(.week), ["b today", "a mon"])
        XCTAssertEqual(names(.month), ["b today", "a mon", "c sun"])
        XCTAssertEqual(names(.all).last, "legacy")
        XCTAssertEqual(names(.all, .oldest).first, "d nov")
        XCTAssertEqual(names(.month, .title, pin: [all[2].id, all[3].id]), ["c sun", "a mon", "b today"], "a pin doesn't beat the filter")
        XCTAssertEqual(names(.all, search: "PIZZA").count, 5)
        XCTAssertEqual(names(.all, search: "nov"), ["d nov"])
    }
}
