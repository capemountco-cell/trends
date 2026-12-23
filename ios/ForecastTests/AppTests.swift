import XCTest
import SwiftUI
import ForecastCore
@testable import Forecast

/// Records every request and answers from a script.
final class MockTransport: Transport, @unchecked Sendable {
    struct Call { let action: String; let body: [String: Any]; let headers: [String: String] }
    private let lock = NSLock()
    private var log: [Call] = []
    var calls: [Call] { lock.withLock { log } }
    var reply: @Sendable (String, [String: Any]) throws -> Any = { _, _ in [:] as [String: Any] }
    var delay: Duration = .zero
    func send(_ body: Data, headers: [String: String], timeout: TimeInterval) async throws -> Data {
        let b = try JSONSerialization.jsonObject(with: body) as! [String: Any], action = b["action"] as! String
        lock.withLock { log.append(Call(action: action, body: b, headers: headers)) }
        if delay > .zero { try await Task.sleep(for: delay) }
        if action == "me", (try? reply(action, b) as? [String: Any])?.isEmpty ?? true { return try JSONSerialization.data(withJSONObject: ["ok": false, "error": ["code": "offline", "message": "x"]]) }
        let r = try reply(action, b)
        if let raw = r as? Data { return raw }
        var o = r as! [String: Any]; if o["ok"] == nil { o["ok"] = true }
        return try JSONSerialization.data(withJSONObject: o)
    }
    static func fail(_ code: String) -> [String: Any] { ["ok": false, "error": ["code": code, "message": "message for \(code)"]] }
    static func trends(_ words: [String], failed: [[String: String]] = []) -> [String: Any] {
        ["data": (0..<10).map { i in ["timestamp": 1_700_000_000 + i * 604_800, "date": "Week \(i)", "values": Dictionary(uniqueKeysWithValues: words.enumerated().map { ($1, i * ($0 + 1)) })] as [String: Any] },
         "keywords": words, "scale": ["mode": "shared", "groups": [:] as [String: Int]], "failedKeywords": failed, "approximated": 0]
    }
}

@MainActor final class AppTests: XCTestCase {
    var transport: MockTransport!, session: Session!, store: DashboardStore!, workspace: Workspace!, library: Library!, root: URL!, defaults: UserDefaults!, keychain: Keychain!

    override func setUp() async throws {
        transport = MockTransport()
        let id = UUID().uuidString
        root = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        defaults = UserDefaults(suiteName: id)!; keychain = Keychain(service: id)
        launch()
        await workspace.restore()
    }
    /// The same storage with fresh objects, as after a relaunch.
    func launch() {
        session = Session(transport: transport, keychain: keychain)
        store = DashboardStore(root: root)
        workspace = Workspace(session: session, store: store)
        library = Library(store: store, session: session, defaults: defaults)
    }
    func settle() async throws { for _ in 0..<200 where workspace.isLoading { try await Task.sleep(for: .milliseconds(20)) }; XCTAssertFalse(workspace.isLoading) }
    let csv = "Category: All categories\n\nWeek,alpha: (United States),beta: (United States)\n2024-01-07,10,<1\n2024-01-14,20,0\n2024-01-21,30,5\n"

    func testPartialSuccessKeepsGoodKeywords() async throws {
        transport.reply = { a, _ in a == "fetch_trends" ? MockTransport.trends(["a", "c"], failed: [["keyword": "b", "reason": "no_results"]]) : [:] as [String: Any] }
        XCTAssertNil(workspace.add("a, b, c"))
        workspace.fetch(); workspace.fetch()
        XCTAssertTrue(workspace.isLoading)
        try await settle()
        XCTAssertEqual(transport.calls.filter { $0.action == "fetch_trends" }.count, 1, "no duplicate submissions")
        XCTAssertEqual(workspace.dataset?.series.map(\.id), ["a", "c"])
        XCTAssertEqual(workspace.chart.visible, ["a"])
        XCTAssertEqual(workspace.warning, "No data for b. The other keywords are shown.")
        XCTAssertNil(workspace.failure)
        XCTAssertFalse(CSVExporter.export(workspace.dataset!).contains(",b"))
    }

    func testFailureKeepsPreviousResultsAndTryAnywayOverrides() async throws {
        try workspace.importCSV(Data(csv.utf8), name: "x.csv")
        let before = workspace.dataset
        transport.reply = { a, b in a == "fetch_trends" ? MockTransport.fail(b["override"] as? Bool == true ? "provider_quota" : "quota_guard") : [:] as [String: Any] }
        workspace.fetch(); try await settle()
        XCTAssertEqual(workspace.dataset, before); XCTAssertTrue(workspace.isPrevious)
        XCTAssertEqual(workspace.failure?.code, "quota_guard"); XCTAssertTrue(workspace.failure!.allowsTryAnyway)
        workspace.fetch(override: true); try await settle()
        XCTAssertEqual(transport.calls.last { $0.action == "fetch_trends" }?.body["override"] as? Bool, true)
        XCTAssertEqual(workspace.failure?.code, "provider_quota"); XCTAssertEqual(workspace.dataset, before)
    }

    func testBodyTransportAndUnreadableErrors() async throws {
        _ = workspace.add("a")
        transport.reply = { a, _ in if a == "fetch_trends" { throw URLError(.notConnectedToInternet) }; return [:] as [String: Any] }
        workspace.fetch(); try await settle(); XCTAssertEqual(workspace.failure?.code, "offline")
        transport.reply = { a, _ in if a == "fetch_trends" { return Data("<html>".utf8) }; return [:] as [String: Any] }
        workspace.fetch(); try await settle(); XCTAssertEqual(workspace.failure?.code, "server_error")
        transport.reply = { a, _ in a == "fetch_trends" ? MockTransport.fail("payment_required") : [:] as [String: Any] }
        workspace.fetch(); try await settle(); XCTAssertTrue(workspace.paymentRequired); XCTAssertNil(workspace.failure)
    }

    func testCancelClearsLoading() async throws {
        transport.delay = .seconds(20); _ = workspace.add("a")
        workspace.fetch(); try await Task.sleep(for: .milliseconds(50)); transport.delay = .zero
        workspace.cancel(); try await settle()
        XCTAssertNil(workspace.failure); XCTAssertNil(workspace.dataset)
    }

    func testNotesSurviveRelaunchAndStayWithTheirDataset() async throws {
        try workspace.importCSV(Data(csv.utf8), name: "x.csv")
        let d = workspace.dataset!, beta = d.series[1].id
        workspace.saveNote(id: nil, seriesID: beta, time: d.samples[1].time, text: " launch ")
        XCTAssertEqual(workspace.annotations.first?.value, 0); XCTAssertEqual(workspace.annotations.first?.text, "launch")
        XCTAssertTrue(workspace.visibleNotes.isEmpty, "beta is hidden")
        workspace.chart.toggle(beta); XCTAssertEqual(workspace.visibleNotes.count, 1)
        await workspace.writeNow()
        launch(); await workspace.restore()
        XCTAssertEqual(workspace.annotations.first?.text, "launch"); XCTAssertTrue(workspace.hasUnsavedNotes)
        XCTAssertEqual(workspace.chart.visible, [d.series[0].id])
        try workspace.importCSV(Data(csv.utf8), name: "y.csv"); XCTAssertTrue(workspace.annotations.isEmpty)
    }

    func testBadImportChangesNothing() throws {
        try workspace.importCSV(Data(csv.utf8), name: "x.csv")
        let before = workspace.dataset
        XCTAssertThrowsError(try workspace.importCSV(Data("TOP\ncoffee near me,100\n".utf8), name: "related.csv"))
        XCTAssertEqual(workspace.dataset, before)
    }

    func testGuestSaveReloadPinsAndDelete() async throws {
        try workspace.importCSV(Data(csv.utf8), name: "x.csv")
        workspace.chart.styles[workspace.dataset!.series[0].id] = SeriesStyle(color: "#123456", kind: .bar)
        let id = UUID(), d = workspace.makeDashboard(id: id, name: "One", createdAt: nil, accountID: nil)!
        try await library.save(d); try await library.save(d)
        library.togglePin(id)
        launch(); await library.load()
        XCTAssertEqual(library.items.map(\.name), ["One"]); XCTAssertTrue(library.pins.contains(id))
        workspace.open(library.items[0])
        XCTAssertEqual(workspace.chart.style(workspace.dataset!.series[0].id), SeriesStyle(color: "#123456", kind: .bar))
        XCTAssertEqual(workspace.chart.visible.count, 1)
        XCTAssertFalse(transport.calls.contains { $0.action != "me" }, "loading must not call the server")
        try await library.delete(library.items[0])
        XCTAssertTrue(library.items.isEmpty); XCTAssertTrue(library.pins.isEmpty)
    }

    func testAccountSaveReportsSyncTruthfully() async throws {
        let account = ["id": "acc", "code": "ABCD2345", "name": "N"]
        transport.reply = { a, _ in
            if a == "session_login" { return ["account": account, "session": ["token": "user-token"]] }
            return a == "dashboard_save" ? MockTransport.fail("server_error") : [:] as [String: Any]
        }
        try await session.login(code: "ABCD2345", pin: "1234")
        try workspace.importCSV(Data(csv.utf8), name: "x.csv")
        let d = workspace.makeDashboard(id: UUID(), name: "One", createdAt: nil, accountID: nil)!
        try await library.save(d)
        XCTAssertEqual(library.items.first?.sync, .failed("message for server_error")); XCTAssertEqual(library.items.first?.accountID, "acc")
        transport.reply = { a, _ in a == "dashboard_save" ? ["updated_at": "v1"] : [:] as [String: Any] }
        try await library.save(library.items[0])
        XCTAssertEqual(library.items.map(\.sync), [.synced])
        let call = transport.calls.last { $0.action == "dashboard_save" }!
        XCTAssertEqual(call.headers["x-forecast-session"], "user-token")
        XCTAssertEqual(call.body["id"] as? String, d.id.uuidString)
        XCTAssertNil(call.body["pins"])
    }

    func testOneLogoutEndsBothSessions() async throws {
        transport.reply = { a, _ in
            switch a {
            case "session_login": ["account": ["id": "acc", "code": "ABCD2345"], "session": ["token": "u"]]
            case "admin_login": ["session": ["token": "a"]]
            default: [:] as [String: Any]
            }
        }
        try await session.login(code: "x", pin: "1234"); try await session.adminLogin(password: "p")
        XCTAssertTrue(session.isAdmin); XCTAssertEqual(keychain.read("admin"), "a")
        await session.logout()
        XCTAssertFalse(session.isSignedIn); XCTAssertNil(keychain.read("user")); XCTAssertNil(keychain.read("admin"))
        let out = transport.calls.last { $0.action == "logout" }!
        XCTAssertEqual(out.headers["x-forecast-session"], "u"); XCTAssertEqual(out.headers["x-forecast-admin"], "a")
        XCTAssertNil(keychain.read("revoke"))
    }

    func testAdminIsNeverTrustedFromStorage() async throws {
        keychain.write("admin", "stale"); launch()
        XCTAssertFalse(session.isAdmin)
        transport.reply = { a, _ in a == "me" ? ["admin": false, "sessionExpired": false, "access": ["paywallEnabled": false, "admin": false, "freeSearchesLeft": 1, "credits": 0, "overrideEnabled": true, "purchasesAvailable": false, "allowed": true]] : [:] as [String: Any] }
        await session.refresh()
        XCTAssertFalse(session.isAdmin); XCTAssertNil(keychain.read("admin")); XCTAssertNotNil(session.notice)
    }

    func testSharedLinkSendsTheIDInTheBody() async throws {
        transport.reply = { a, b in
            guard a == "share_get" else { return [:] as [String: Any] }
            XCTAssertEqual(b["id"] as? String, "abcdefghijkl")
            var snap = MockTransport.trends(["tea", "milk"]); snap["ok"] = true
            return ["query": ["keywords": ["tea", "milk"], "timeRange": "all", "geo": "", "category": 0, "searchType": "web"], "snapshot": snap]
        }
        await workspace.open(ShareLinkParser.parse(URL(string: "https://example.com/?s=abcdefghijkl")!)!)
        XCTAssertEqual(workspace.query.timeRange, "all"); XCTAssertEqual(workspace.query.geo, "")
        XCTAssertEqual(workspace.chart.visible, ["tea"])
    }

    func testChatSendsStatisticsEveryTurnAndNeverStartsAlone() async throws {
        transport.reply = { a, _ in a == "insights" ? ["text": "Market Position Analysis:\nFine."] : [:] as [String: Any] }
        try workspace.importCSV(Data(csv.utf8), name: "x.csv")
        let chat = ChatModel(session: session)
        XCTAssertFalse(transport.calls.contains { $0.action == "insights" })
        chat.opened(with: workspace.dataset!)
        while chat.busy { try await Task.sleep(for: .milliseconds(10)) }
        chat.opened(with: workspace.dataset!)
        chat.send("Why?"); while chat.busy { try await Task.sleep(for: .milliseconds(10)) }
        let calls = transport.calls.filter { $0.action == "insights" }
        XCTAssertEqual(calls.count, 2)
        for c in calls { XCTAssertEqual(((c.body["analysis"] as? [String: Any])?["series"] as? [Any])?.count, 2) }
        XCTAssertEqual((calls[1].body["messages"] as? [Any])?.count, 2)
        XCTAssertTrue(SectionedText.isTitle("Market Position Analysis:"))
    }

    // MARK: PNG

    private func image(_ d: TrendsDataset, _ s: ChartState, _ notes: [Annotation] = []) throws -> CGImage {
        let data = try XCTUnwrap(Exporter.png(d, s, notes)); return try XCTUnwrap(UIImage(data: data)?.cgImage)
    }
    /// Pixel counts by exact-ish color, over the whole image.
    private func count(_ i: CGImage, _ rgb: (Int, Int, Int), rows: Range<Int>? = nil) -> Int {
        var px = [UInt8](repeating: 0, count: i.width * i.height * 4)
        let c = CGContext(data: &px, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: i.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
        var n = 0
        for y in rows ?? 0..<i.height { for x in 0..<i.width { let o = (y * i.width + x) * 4
            if abs(Int(px[o]) - rgb.0) < 4, abs(Int(px[o + 1]) - rgb.1) < 4, abs(Int(px[o + 2]) - rgb.2) < 4 { n += 1 } } }
        return n
    }
    func testPNGIsCompleteAndRespectsVisibility() throws {
        try workspace.importCSV(Data(csv.utf8), name: "x.csv")
        let d = workspace.dataset!; var s = workspace.chart
        let one = try image(d, s)
        XCTAssertEqual(one.width, 2400)
        XCTAssertGreaterThan(count(one, (0, 0x94, 0x45)), 500, "the visible green series is drawn")
        XCTAssertEqual(count(one, (0x8A, 0x5C, 0xC0)), 0, "the hidden purple series is not")
        XCTAssertEqual(count(one, (0xF9, 0xF9, 0xF9), rows: 0..<20), 2400 * 20, "neutral margin at the top")
        XCTAssertEqual(count(one, (0xF9, 0xF9, 0xF9), rows: one.height - 20..<one.height), 2400 * 20, "nothing cut off at the bottom")
        s.toggle(d.series[1].id)
        XCTAssertGreaterThan(count(try image(d, s), (0x8A, 0x5C, 0xC0)), 500)
        attach(one, "png-one")
    }
    func testPNGGrowsForLongLegends() throws {
        let series = (0..<25).map { SeriesInfo(id: "k\($0)", keyword: "a rather long keyword number \($0) that needs its space") }
        let samples = (0..<52).map { i in Sample(time: Date(timeIntervalSince1970: 1_700_000_000 + Double(i) * 604_800), label: "w\(i)", values: Dictionary(uniqueKeysWithValues: series.enumerated().map { ($1.id, Double(($0 * 7 + i) % 100)) })) }
        let d = TrendsDataset(query: TrendsQuery(keywords: series.map(\.keyword)), series: series, samples: samples, scale: ScaleInfo(mode: .shared), source: .provider)
        var s = ChartState(series: series); let small = try image(d, s)
        s.toggleAll(); s.toggleAll(); s.styles["k0"]?.kind = .bar
        let big = try image(d, s)
        XCTAssertEqual(big.width, small.width); XCTAssertGreaterThan(big.height, small.height + 600)
        XCTAssertEqual(count(big, (0xF9, 0xF9, 0xF9), rows: big.height - 20..<big.height), 2400 * 20)
        attach(big, "png-many")
    }
    private func attach(_ i: CGImage, _ name: String) { let a = XCTAttachment(image: UIImage(cgImage: i)); a.name = name; a.lifetime = .keepAlways; add(a) }
}
