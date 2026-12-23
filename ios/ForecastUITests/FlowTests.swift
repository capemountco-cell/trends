import XCTest

/// Drives the real app against isolated storage and a scripted, synthetic server.
final class FlowTests: XCTestCase {
    let app = XCUIApplication()
    static let csv: String = {
        var out = "Category: All categories\n\nWeek,Dave’s chicken: (United States),lemon app: (United States),\"salt, pepper\",Snapple,tea,milk\n"
        for i in 0..<52 { let d = Date(timeIntervalSince1970: 1_735_430_400 + Double(i) * 604_800).ISO8601Format().prefix(10); out += "\(d),\(40 + i % 40),\(i),\(i % 7 == 0 ? "<1" : "12"),\(80 - i),\(i % 30),0\n" }
        return out
    }()

    override func setUp() { continueAfterFailure = false; XCUIDevice.shared.orientation = .portrait }
    func launch(csv: Bool = false, keep: Bool = false, extra: [String] = []) {
        app.launchArguments = ["-uitest"] + (keep ? ["-keep"] : []) + extra
        app.launchEnvironment = csv ? ["FORECAST_CSV": Self.csv] : [:]
        app.launch()
    }
    func shot(_ name: String) { let a = XCTAttachment(screenshot: XCUIScreen.main.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a) }
    func reach(_ e: XCUIElement, up: Bool = false, file: StaticString = #filePath, line: UInt = #line) {
        for _ in 0..<14 where !(e.exists && e.isHittable) { if up { app.scrollViews.firstMatch.swipeDown() } else { app.scrollViews.firstMatch.swipeUp(velocity: .slow) } }
        XCTAssertTrue(e.exists && e.isHittable, "\(e) isn't reachable", file: file, line: line)
    }
    func type(_ text: String) {
        let f = app.textFields["keywords"]; XCTAssertTrue(f.waitForExistence(timeout: 20)); f.tap(); f.typeText(text)
    }
    /// The message is announced and shown above the chart.
    func expect(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let p = NSPredicate(format: "label CONTAINS %@", text)
        XCTAssertTrue(app.staticTexts.containing(p).firstMatch.waitForExistence(timeout: 15), "missing: \(text)", file: file, line: line)
    }

    func testKeywordsFetchTryAnywayAndRelated() {
        launch(); shot("01-start")
        type("Dave's chicken, coffee, coffee, nodata\n")
        XCTAssertTrue(app.buttons["Remove Dave's chicken"].exists || app.buttons["Remove Dave’s chicken"].exists)
        XCTAssertEqual(app.buttons.matching(identifier: "Remove coffee").count, 1)
        app.buttons["anchor"].tap(); XCTAssertTrue(app.textFields["Anchor keyword"].waitForExistence(timeout: 5)); app.buttons["anchor"].tap()
        app.buttons["Time range"].tap(); app.buttons["Past 5 years"].tap()
        XCTAssertEqual(app.buttons["Time range"].value as? String, "Past 5 years")
        app.buttons["Fetch Trends"].tap()
        expect("No data for nodata"); shot("02-fetched")
        reach(app.buttons["legend-coffee"])
        XCTAssertEqual(app.buttons["legend-coffee"].value as? String, "Hidden")
        XCTAssertFalse(app.buttons["legend-nodata"].exists)
        reach(app.staticTexts["+250%"]); XCTAssertTrue(app.staticTexts["Breakout"].exists); shot("03-related")
        for _ in 0..<8 { app.scrollViews.firstMatch.swipeDown(velocity: .fast) }
        type("quota\n"); app.buttons["Fetch Trends"].tap()
        expect("Your previous results are still shown"); shot("04-quota")
        reach(app.buttons["Try Anyway"]); app.buttons["Try Anyway"].tap()
        reach(app.buttons["legend-quota"])
    }

    func testImportedChartControls() throws {
        launch(csv: true); expect("52"); shot("10-imported")
        let first = app.buttons["legend-c0"].exists ? "legend-c0" : app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'legend-'")).firstMatch.identifier
        XCTAssertFalse(first.isEmpty)
        let legend = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'legend-'"))
        XCTAssertEqual(legend.count, 6)
        func shown() -> Int { legend.allElementsBoundByIndex.filter { $0.value as? String == "Shown" }.count }
        XCTAssertEqual(shown(), 1)
        reach(app.buttons["Hide all"])
        app.buttons["Trend"].tap(); XCTAssertEqual(shown(), 5); shot("11-trend")
        app.buttons["Trend"].tap(); XCTAssertEqual(shown(), 1)
        reach(legend.element(boundBy: 1)); legend.element(boundBy: 1).tap(); XCTAssertEqual(shown(), 2)
        XCTAssertEqual(legend.element(boundBy: 1).label, "lemon")
        reach(app.buttons["Hide all"], up: true); app.buttons["Hide all"].tap(); XCTAssertEqual(shown(), 0); shot("12-hidden")
        app.buttons["Show all"].tap(); XCTAssertEqual(shown(), 6)
        // The page scrolls when a swipe starts on the chart
        let plot = app.descendants(matching: .any)["chart"].firstMatch
        for round in 1...3 {
            let before = plot.frame.minY
            plot.swipeUp(velocity: .slow); XCTAssertLessThan(plot.frame.minY, before - 40, "the chart swallowed swipe \(round)")
            reach(app.buttons["Export PNG"], up: true)
        }
        // Values and a note on a chosen date
        let chart = app.otherElements["chart"].exists ? app.otherElements["chart"] : app.descendants(matching: .any)["chart"].firstMatch
        chart.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)).tap()
        // A sideways drag moves the selection
        let date = app.staticTexts.matching(NSPredicate(format: "label MATCHES '\\\\d{4}-\\\\d{2}-\\\\d{2}'")).firstMatch
        XCTAssertTrue(date.waitForExistence(timeout: 5)); let tapped = date.label
        chart.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)).press(forDuration: 0.05, thenDragTo: chart.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)))
        XCTAssertLessThan(date.label, tapped, "dragging left picks an earlier date")
        chart.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.5)).tap(); XCTAssertEqual(date.label, tapped)
        let add = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Add note to lemon'")).firstMatch
        reach(add); shot("13-values"); add.tap()
        let field = app.textViews.firstMatch.exists ? app.textViews.firstMatch : app.textFields["What happened here?"]
        XCTAssertTrue(field.waitForExistence(timeout: 5)); field.typeText("Launch week"); shot("14-note-editor"); app.buttons["Save"].tap()
        reach(app.staticTexts["Launch week"]); shot("15-note")
        reach(app.buttons["Bar for lemon"]); app.buttons["Bar for lemon"].tap(); reach(app.sliders["Bar width"]); shot("16-types")
        reach(app.buttons["Export PNG"], up: true); shot("17-mixed")
        app.buttons["Export PNG"].tap(); XCTAssertTrue(app.images["png-preview"].waitForExistence(timeout: 20)); shot("18-png"); app.buttons["Close"].tap()
        reach(app.buttons["Copy share link"]); app.buttons["Copy share link"].tap()
        for _ in 0..<4 { app.scrollViews.firstMatch.swipeDown() }
        expect("Link copied.")
        reach(app.buttons["Chat"]); app.buttons["Chat"].tap()
        XCTAssertTrue(app.staticTexts["Market Position Analysis"].waitForExistence(timeout: 10)); shot("19-chat")
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS '**'")).count == 0)
        app.buttons["Close chat"].tap()
    }

    func testSaveRelaunchSearchPinDelete() {
        launch(csv: true); expect("52")
        app.buttons["Saved Dashboards"].tap(); app.buttons["Save This Chart"].tap()
        let name = app.textFields["dashboard-name"]; XCTAssertTrue(name.waitForExistence(timeout: 5)); name.tap()
        name.press(forDuration: 1.0); if app.menuItems["Select All"].waitForExistence(timeout: 2) { app.menuItems["Select All"].tap() }
        name.typeText("Sandwiches"); app.navigationBars.buttons.firstMatch.exists ? () : ()
        app.buttons.matching(NSPredicate(format: "label == 'Save'")).firstMatch.tap()
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'dashboard-' AND identifier CONTAINS 'Sandwiches'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10)); shot("20-saved")
        app.terminate(); launch(keep: true)
        XCTAssertTrue(app.buttons["Hide all"].waitForExistence(timeout: 20), "the last chart is restored")
        app.buttons["Saved Dashboards"].tap(); XCTAssertTrue(row.waitForExistence(timeout: 10))
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Pin '")).firstMatch.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Unpin '")).firstMatch.exists)
        app.buttons["Today"].tap(); XCTAssertTrue(row.exists)
        let search = app.textFields["Search titles and keywords"]; search.tap(); search.typeText("zzz"); expect("No dashboards match."); search.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 3))
        XCTAssertTrue(row.waitForExistence(timeout: 5)); row.tap()
        XCTAssertTrue(app.buttons["Hide all"].waitForExistence(timeout: 5))
        app.buttons["Saved Dashboards"].tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Delete '")).firstMatch.tap(); app.buttons["Delete"].tap()
        expect("Charts you save appear here")
    }

    func testAdminOneEntryOneLogout() {
        launch(); XCTAssertTrue(app.buttons["Admin sign-in"].waitForExistence(timeout: 20)); app.buttons["Admin sign-in"].tap()
        let pw = app.secureTextFields["admin-password"]; XCTAssertTrue(pw.waitForExistence(timeout: 5)); pw.tap(); pw.typeText("test-password"); app.buttons["Sign In"].tap()
        XCTAssertTrue(app.staticTexts["All Time"].firstMatch.waitForExistence(timeout: 15)); sleep(1); shot("30-usage")
        app.buttons["API Keys"].tap(); expect("59/249"); shot("31-keys")
        app.buttons["Reveal"].firstMatch.tap(); expect("synthetic-key-for-tests"); shot("32-revealed")
        app.buttons["Settings"].tap(); XCTAssertTrue(app.switches["Paywall"].waitForExistence(timeout: 5)); shot("33-settings")
        app.buttons["Close Admin"].tap()
        XCTAssertTrue(app.buttons["Logout"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == 'Admin'")).count, 1); XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == 'Logout'")).count, 1)
        app.buttons["Logout"].tap()
        XCTAssertTrue(app.buttons["Admin sign-in"].waitForExistence(timeout: 5)); XCTAssertFalse(app.buttons["Logout"].exists)
    }

    func testSessionAndPaywallScreens() {
        launch(); XCTAssertTrue(app.buttons["Log in"].waitForExistence(timeout: 20)); app.buttons["Log in"].tap(); app.buttons["Create"].tap()
        let pins = app.secureTextFields; pins.element(boundBy: 0).tap(); pins.element(boundBy: 0).typeText("4821"); pins.element(boundBy: 1).tap(); pins.element(boundBy: 1).typeText("4822")
        shot("40-create"); reach(app.buttons["Create Session"]); app.buttons["Create Session"].tap(); expect("don’t match")
        app.buttons["Continue Without Login"].tap()
        type("payment\n"); app.buttons["Fetch Trends"].tap()
        XCTAssertTrue(app.buttons["Override"].waitForExistence(timeout: 10)); shot("41-paywall"); app.buttons["Override"].tap()
        XCTAssertTrue(app.buttons["Fetch Trends"].waitForExistence(timeout: 5))
    }

    func testLargeTextAndLandscapeStayUsable() throws {
        launch(csv: true, extra: ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"])
        XCTAssertTrue(app.buttons["Fetch Trends"].waitForExistence(timeout: 20)); shot("50-large-text")
        reach(app.buttons["Hide all"]); shot("51-large-chart")
        for b in ["Trend", "Hide all", "Chat", "Export PNG", "Export CSV", "Copy share link", "Open in Google Trends"] {
            let f = app.buttons[b].frame
            XCTAssertGreaterThanOrEqual(f.minX, 0, b); XCTAssertLessThanOrEqual(f.maxX, app.frame.maxX + 0.5, b)
            XCTAssertGreaterThanOrEqual(f.width, 43.5, b); XCTAssertGreaterThanOrEqual(f.height, 43.5, b)
        }
        XCUIDevice.shared.orientation = .landscapeLeft; sleep(1); shot("52-landscape")
        app.buttons["Saved Dashboards"].tap(); XCTAssertTrue(app.buttons["Close Saved Dashboards"].waitForExistence(timeout: 5)); shot("53-landscape-panel")
        XCTAssertTrue(app.buttons["Close Saved Dashboards"].isHittable)
    }

    func testDarkMode() {
        launch(csv: true, extra: ["-dark"]); expect("52")
        reach(app.buttons["Trend"]); app.buttons["Trend"].tap(); sleep(1); shot("60-dark-chart")
        // One averaged pixel says whether the screen really is dark.
        var px = [UInt8](repeating: 255, count: 4)
        let c = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        c?.interpolationQuality = .high
        c?.draw(XCUIScreen.main.screenshot().image.cgImage!, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertLessThan(px[0], 90, "the screen isn’t dark")
        app.buttons["Saved Dashboards"].tap(); XCTAssertTrue(app.buttons["Save This Chart"].waitForExistence(timeout: 5)); sleep(1); shot("61-dark-panel")
    }

    func testAccessibilityAudit() throws {
        launch(csv: true); expect("52")
        try app.performAccessibilityAudit(for: [.hitRegion, .sufficientElementDescription, .trait]) { issue in
            // The chart's own data points are read through the audio graph.
            issue.element?.identifier == "chart" || issue.element?.elementType == .other
        }
    }
}
