import XCTest
@testable import ForecastCore

final class CSVTests: XCTestCase {
    func imported(_ s: String) throws -> CSVImportResult { try CSVImporter.importText(s, fileName: "t.csv") }
    func year(_ d: Date) -> Int { CSVImporter.utc.component(.year, from: d) }

    func testGoogleYearExport() throws {
        let r = try imported("\u{FEFF}Category: All categories\r\n\r\nYear,sameboy: (United States),\"Dave’s, chicken: (United States)\"\r\n2004,0,<1\r\n2005,12,\r\n2006,-,100\r\n")
        let d = r.dataset
        XCTAssertEqual(d.series.map(\.keyword), ["sameboy", "Dave’s, chicken"])
        XCTAssertEqual(d.samples.map { year($0.time) }, [2004, 2005, 2006])
        XCTAssertEqual(d.samples[0].values, ["sameboy": 0, "Dave’s, chicken": 0.5])
        XCTAssertNil(d.samples[1].values["Dave’s, chicken"], "blank is missing, not zero")
        XCTAssertNil(d.samples[2].values["sameboy"], "hyphen is missing, not zero")
        XCTAssertEqual(d.approximatedCount, 1)
        XCTAssertEqual(d.query.geo, "US")
        XCTAssertTrue(r.summary.contains("3 rows and 2 keywords"))
    }

    func testHeaderVariants() throws {
        for (h, date) in [("Week", "2025-01-05"), ("MONTH", "2025-01"), ("Day", "2025-01-05"), ("time", "2025-01-05T13"), ("Timestamp", "2025-01-05T13:00:00Z"), ("Period", "2025-01-05 - 2025-01-11")] {
            let d = try imported("\(h),a\n\(date),5\n").dataset
            XCTAssertEqual(year(d.samples[0].time), 2025, h)
            XCTAssertEqual(d.samples[0].label, date)
        }
    }

    func testMalformedRowsAreCountedNotInvented() throws {
        let r = try imported("Date,a,b\n2025-01-01,1,oops\n2025-13-01,2,2\nnonsense,3,3\n2025-02-30,3,3\n2025-01-02,4,\n")
        XCTAssertEqual(r.dataset.samples.count, 2)
        XCTAssertEqual(r.skippedRows, 3)
        XCTAssertEqual(r.invalidCells, 1)
        XCTAssertEqual(r.emptyColumns, ["b"])
        XCTAssertEqual(r.dataset.series.map(\.id), ["a"])
    }

    func testRejections() {
        func fails(_ s: String, _ e: CSVImportError) { XCTAssertThrowsError(try imported(s)) { XCTAssertEqual($0 as? CSVImportError, e) } }
        fails("Category: All categories\n\nTOP\ncoffee shop,100\n\nRISING\nusagi coffee,Breakout\n", .relatedQueries)
        fails("Category: All categories\n\nRegion,coffee: (1/1/20 - 1/1/21)\nOregon,100\n", .regions)
        fails("foo,bar\n1,2\n", .noTimeColumn)
        fails("Date,a\nxx,1\n", .noRows)
        fails("Date,a\n2025-01-01,\n", .noSeries)
        XCTAssertThrowsError(try CSVImporter.importData(Data([0, 1, 2, 0]), fileName: "x"))
    }

    func testDuplicateHeadersKeepSeparateIdentity() throws {
        let d = try imported("Date,cal ai,cal app,cal ai\n2025-01-01,1,2,3\n").dataset
        XCTAssertEqual(d.series.map(\.id), ["cal ai", "cal app", "cal ai#2"])
        XCTAssertEqual(Set(d.labels.values).count, 3)
        let header = CSVExporter.export(d).split(separator: "\r\n")[0]
        XCTAssertEqual(header, "\u{FEFF}Date,cal ai,cal app,cal ai (2)")
    }

    func testRoundTrip() throws {
        let src = "Year,\"say \"\"hi\"\", ok\",Dave’s chicken,sparse\n2004,0,1.25,\n2005,100,<1,7\n"
        let first = try imported(src).dataset
        let second = try imported(CSVExporter.export(first)).dataset
        XCTAssertEqual(second.series.map(\.keyword), ["say \"hi\", ok", "Dave’s chicken", "sparse"])
        XCTAssertEqual(second.samples.map(\.values), first.samples.map(\.values))
        XCTAssertEqual(second.samples.map(\.time), first.samples.map(\.time))
        XCTAssertEqual(second.samples.map(\.label), ["2004", "2005"])
    }

    func testEmbeddedNewlines() {
        XCTAssertEqual(CSVTable.parse("a,\"b\r\nc\"\r\nd,e"), [["a", "b\r\nc"], ["d", "e"]])
        XCTAssertEqual(CSVTable.parse(CSVTable.escape("x\r\ny") + ",2\n"), [["x\r\ny", "2"]])
    }
}
