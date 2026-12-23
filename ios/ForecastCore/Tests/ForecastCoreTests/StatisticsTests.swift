import XCTest
@testable import ForecastCore

final class StatisticsTests: XCTestCase {
    func stat(_ v: [Double?], step: Double = 7) -> SeriesStatistics { Analysis(daily(["a": v], step: step)).series[0] }

    func testConstant() {
        let s = stat(Array(repeating: 40, count: 12))
        XCTAssertEqual(s.mean, 40); XCTAssertEqual(s.standardDeviation, 0); XCTAssertEqual(s.percentChange, 0)
        XCTAssertEqual(s.slopePerWeek!, 0, accuracy: 1e-9)
        XCTAssertNil(s.exponentialDecay); XCTAssertFalse(s.isNearMonotonicDecline); XCTAssertFalse(s.isStrictlyDecreasing)
    }

    func testRising() {
        let s = stat((1...10).map { Double($0) * 10 })
        XCTAssertEqual(s.slopePerWeek!, 10, accuracy: 1e-9); XCTAssertEqual(s.percentChange!, 900, accuracy: 1e-9)
        XCTAssertEqual(s.linearRSquared!, 1, accuracy: 1e-9); XCTAssertNil(s.exponentialDecay)
    }

    func testLinearDeclineIsNotCalledExponential() {
        let s = stat(stride(from: 100, through: 10, by: -5).map { $0 })
        XCTAssertTrue(s.isStrictlyDecreasing); XCTAssertTrue(s.isNearMonotonicDecline)
        XCTAssertNil(s.exponentialDecay)
    }

    func testExponentialHalfLifeUsesRealTime() {
        let s = stat((0..<20).map { 100 * pow(0.5, Double($0) * 7 / 28) })
        XCTAssertEqual(s.exponentialDecay!.halfLifeDays, 28, accuracy: 1e-6)
        XCTAssertEqual(s.exponentialDecay!.rSquared, 1, accuracy: 1e-9)
        let monthly = stat((0..<20).map { 100 * pow(0.5, Double($0)) }, step: 30)
        XCTAssertEqual(monthly.exponentialDecay!.halfLifeDays, 30, accuracy: 1e-6)
    }

    func testNoisyDeclineToleratesSmallRises() {
        let s = stat([100, 90, 92, 80, 70, 71, 60, 40])
        XCTAssertFalse(s.isStrictlyDecreasing); XCTAssertTrue(s.isNearMonotonicDecline)
        XCTAssertFalse(stat([100, 60, 90, 50, 80, 40]).isNearMonotonicDecline)
    }

    func testZeroAndMissing() {
        let s = stat([0, nil, 10, 0, nil, 20])
        XCTAssertEqual(s.sampleCount, 4); XCTAssertEqual(s.missingCount, 2); XCTAssertEqual(s.zeroCount, 2)
        XCTAssertEqual(s.mean, 7.5); XCTAssertEqual(s.coverage, 4.0 / 6, accuracy: 1e-9)
        XCTAssertNil(s.percentChange, "no percent change from zero")
        XCTAssertNil(stat([0, 0, 0]).coefficientOfVariation)
    }

    func testSparse() {
        let s = stat([5, nil, nil])
        XCTAssertEqual(s.sampleCount, 1); XCTAssertNil(s.slopePerWeek); XCTAssertNil(s.exponentialDecay)
        XCTAssertFalse(s.isStrictlyDecreasing)
    }

    func testComparisonsAndCorrelation() {
        let up = (1...12).map(Double.init)
        let a = Analysis(daily(["a": up.map { $0 * 8 }, "b": up, "c": up.reversed()]))
        XCTAssertEqual(a.comparisons.first { $0.keyword == "a" }?.flag, "above")
        XCTAssertEqual(a.comparisons.first { $0.keyword == "b" }?.flag, "below")
        XCTAssertEqual(a.correlations.first { $0.a == "b" && $0.b == "c" }!.r, -1, accuracy: 1e-9)
        XCTAssertNoThrow(try JSONEncoder().encode(a))
    }

    func testFetchResponse() throws {
        let json = #"{"ok":true,"keywords":["x"],"failedKeywords":[{"keyword":"y","reason":"no_results"}],"scale":{"mode":"shared","groups":{"x":0}},"data":[{"timestamp":1700604800,"date":"B","partial":true,"values":{"x":0,"y":3}},{"timestamp":1700000000,"date":"A","values":{"x":null}}]}"#
        let d = try JSONDecoder().decode(FetchResponse.self, from: Data(json.utf8)).dataset(for: TrendsQuery(keywords: ["x", "y"]))
        XCTAssertEqual(d.samples.map(\.label), ["A", "B"])
        XCTAssertEqual(d.samples[1].values, ["x": 0], "failed series never reach the chart or export")
        XCTAssertTrue(d.samples[0].values.isEmpty)
        XCTAssertFalse(CSVExporter.export(d).contains("y"))
        let bad = #"{"ok":false,"error":{"code":"quota_guard","message":"m"}}"#
        XCTAssertThrowsError(try JSONDecoder().decode(FetchResponse.self, from: Data(bad.utf8)).dataset(for: TrendsQuery())) {
            XCTAssertEqual(($0 as? APIFailure)?.allowsTryAnyway, true)
        }
    }

    func testRisingText() {
        XCTAssertEqual(RelatedQuery(query: "q", value: "Breakout", extractedValue: 8700, link: nil).risingText, "Breakout")
        XCTAssertEqual(RelatedQuery(query: "q", value: "+250%", extractedValue: 250, link: nil).risingText, "+250%")
    }
}
