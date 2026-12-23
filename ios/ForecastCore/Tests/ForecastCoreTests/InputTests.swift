import XCTest
@testable import ForecastCore

final class InputTests: XCTestCase {
    func testPhrasesAndDuplicates() {
        XCTAssertEqual(KeywordParser.parse("Dave’s chicken"), .keywords(["Dave’s chicken"]))
        XCTAssertEqual(KeywordParser.parse(" raising cane's ,, wing stop , "), .keywords(["raising cane's", "wing stop"]))
        XCTAssertEqual(KeywordParser.merge(["Dave’s chicken"], adding: ["dave's  chicken", "kfc"]), ["Dave’s chicken", "kfc"])
        XCTAssertEqual(KeywordParser.parse("  "), .keywords([]))
    }

    func testTrendsURL() {
        let url = "https://trends.google.com/trends/explore?date=today%205-y&geo=GB&cat=71&gprop=froogle&q=Dave%E2%80%99s%20chicken,h%26m,c%2B%2B"
        XCTAssertEqual(KeywordParser.parse(url), .trends(TrendsQuery(keywords: ["Dave’s chicken", "h&m", "c++"], timeRange: "today 5-y", geo: "GB", category: 71, searchType: .shopping)))
        guard case .trends(let q) = KeywordParser.parse("https://trends.google.com/trends/explore?date=all&q=100%2525+cotton") else { return XCTFail() }
        XCTAssertEqual(q.geo, "")
        XCTAssertEqual(q.timeRange, "all")
        XCTAssertEqual(q.keywords, ["100%25 cotton"], "must decode once, not twice")
        guard case .trends(let old) = KeywordParser.parse("https://trends.google.com/trends/explore?date=2004-present&geo=Worldwide&q=a") else { return XCTFail() }
        XCTAssertEqual(old.timeRange, "all"); XCTAssertEqual(old.geo, "")
    }

    func testLookalikeHostsRejected() {
        for u in ["https://trends.google.com.evil.io/trends/explore?q=a", "https://nottrends.google.com/?q=a", "https://evil.io/trends.google.com?q=a"] {
            XCTAssertEqual(KeywordParser.parse(u), .unsupportedURL, u)
        }
    }

    func testOutgoingURLRoundTrips() {
        let q = TrendsQuery(keywords: ["c++", "h&m"], anchorKeyword: "java", timeRange: "all", geo: "", searchType: .youtube)
        XCTAssertFalse(q.googleTrendsURL.absoluteString.contains("geo="))
        guard case .trends(let back) = KeywordParser.parse(q.googleTrendsURL.absoluteString) else { return XCTFail() }
        XCTAssertEqual(back.keywords, ["java", "c++", "h&m"])
        XCTAssertEqual(back.searchType, .youtube)
    }

    func testLabels() {
        XCTAssertEqual(LabelCleaner.clean("Snapple"), "Snapple")
        XCTAssertEqual(LabelCleaner.clean("cal ai app"), "cal")
        XCTAssertEqual(LabelCleaner.clean("Yuka App"), "Yuka")
        XCTAssertEqual(LabelCleaner.clean("AI"), "AI")
        XCTAssertEqual(LabelCleaner.clean("OpenAI"), "OpenAI")
        let l = LabelCleaner.labels(for: [.init(id: "cal ai", keyword: "cal ai"), .init(id: "cal app", keyword: "cal app"), .init(id: "yuka app", keyword: "yuka app")])
        XCTAssertEqual(l, ["cal ai": "cal ai", "cal app": "cal app", "yuka app": "yuka"])
    }

    func testShareLinks() throws {
        XCTAssertEqual(ShareLinkParser.parse(URL(string: "https://forecast.churu.org/?s=aB3dE6gH9k")!), .short(id: "aB3dE6gH9k"))
        XCTAssertEqual(ShareLinkParser.parse(URL(string: "forecast://s/aB3dE6gH9k")!), .short(id: "aB3dE6gH9k"))
        XCTAssertEqual(ShareLinkParser.parse(URL(string: "https://x.app/s/aB3dE6gH9k")!), .short(id: "aB3dE6gH9k"))
        XCTAssertEqual(ShareLinkParser.parse(URL(string: "https://x.app/?s=../etc")!), .invalid)
        XCTAssertNil(ShareLinkParser.parse(URL(string: "https://x.app/")!))
        let json = #"{"keywords":["duolingo"],"timeRange":"2004-present","geo":"Worldwide","category":0,"searchType":"shopping"}"#
        let link = URL(string: "https://forecast.churu.org/?share=" + Data(json.utf8).base64EncodedString())!
        XCTAssertEqual(ShareLinkParser.parse(link), .legacy(TrendsQuery(keywords: ["duolingo"], timeRange: "all", geo: "", searchType: .shopping)))
        XCTAssertEqual(ShareLinkParser.parse(URL(string: "https://forecast.churu.org/?share=%%%")  ?? URL(string: "https://forecast.churu.org/?share=zz")!), .invalid)
    }
}
