#if DEBUG
import SwiftUI
import ForecastCore

/// Debug builds only: isolated storage and a scripted, clearly synthetic server for UI tests. Not compiled into Release.
@MainActor struct UITestSupport {
    static let current: UITestSupport? = ProcessInfo.processInfo.arguments.contains("-uitest") ? UITestSupport() : nil
    let transport: Transport = ScriptedTransport()
    let keychain = Keychain(service: "com.capemountco.forecast.uitest")
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("uitest", isDirectory: true)
    let defaults = UserDefaults(suiteName: "uitest")!

    static var scheme: ColorScheme? { ProcessInfo.processInfo.arguments.contains("-dark") ? .dark : nil }

    init() {
        guard !ProcessInfo.processInfo.arguments.contains("-keep") else { return }
        try? FileManager.default.removeItem(at: root)
        defaults.removePersistentDomain(forName: "uitest")
        for k in ["device", "user", "admin", "account", "revoke"] { keychain.write(k, nil) }
    }
    func prepare(_ w: Workspace) {
        if let csv = ProcessInfo.processInfo.environment["FORECAST_CSV"] { try? w.importCSV(Data(csv.utf8), name: "synthetic-test.csv") }
    }
}

struct ScriptedTransport: Transport {
    func send(_ body: Data, headers: [String: String], timeout: TimeInterval) async throws -> Data {
        let b = (try JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        let admin = headers["x-forecast-admin"] != nil, user = headers["x-forecast-session"] != nil
        let access: [String: Any] = ["paywallEnabled": false, "admin": admin, "freeSearchesLeft": 1, "credits": 0, "overrideEnabled": true, "purchasesAvailable": false, "allowed": true]
        let account = ["id": "test", "code": "TEST2345", "name": "Test"]
        func fail(_ c: String, _ m: String) -> [String: Any] { ["ok": false, "error": ["code": c, "message": m]] }
        var out: [String: Any]
        switch b["action"] as? String ?? "" {
        case "me": out = ["access": access, "admin": admin, "sessionExpired": false]; if user { out["account"] = account }
        case "fetch_trends":
            try await Task.sleep(for: .milliseconds(400))
            let q = b["query"] as? [String: Any] ?? [:], words = q["keywords"] as? [String] ?? []
            if words.contains("quota"), b["override"] as? Bool != true { out = fail("quota_guard", "All API keys have reached the app's own monthly search guard."); break }
            if words.contains("payment") { out = fail("payment_required", "You've used your free search."); break }
            let good = words.filter { $0 != "nodata" }
            if good.isEmpty { out = fail("no_results", "Google Trends has no data for these keywords and settings."); break }
            let data: [[String: Any]] = (0..<52).map { i in
                var v: [String: Double] = [:]
                for (k, w) in good.enumerated() { v[w] = max(0, (50 + 40 * sin(Double(i) / 7 + Double(k))) / Double(k + 1)).rounded() }
                return ["timestamp": 1_735_430_400 + Double(i) * 604_800, "date": "Week \(i + 1)", "values": v]
            }
            let related = Dictionary(uniqueKeysWithValues: good.map { ($0, ["top": [["query": "\($0) near me", "value": "100", "extractedValue": 100]], "rising": [["query": "\($0) recipe", "value": "+250%", "extractedValue": 250], ["query": "iced \($0)", "value": "Breakout", "extractedValue": 8700]]]) })
            out = ["data": data, "keywords": good, "scale": ["mode": "shared", "groups": [:] as [String: Int]], "relatedQueries": related, "failedKeywords": words.contains("nodata") ? [["keyword": "nodata", "reason": "no_results"]] : [], "approximated": 0]
        case "insights": out = ["text": "Market Position Analysis:\nSynthetic test answer about the supplied statistics.\nStrategic Recommendations:\nThis text only appears in tests."]
        case "share_create": out = ["id": "abcdefghijkl", "url": "https://example.com/?s=abcdefghijkl"]
        case "session_create", "session_login": out = ["account": account, "session": ["token": "u"]]
        case "admin_login": out = b["password"] as? String == "test-password" ? ["session": ["token": "a"]] : fail("wrong_login", "That password isn't right.")
        case "dashboards_list": out = ["dashboards": [] as [String]]
        case "dashboard_save": out = ["id": b["id"] ?? "", "updated_at": "1"]
        case "analytics": out = ["analytics": ["timeZone": "UTC", "periods": [("Today", 3), ("Yesterday", 5), ("This Week", 14), ("This Month", 48), ("All Time", 210)].map { ["name": $0.0, "searches": $0.1, "keywords": $0.1 * 3] as [String: Any] }, "topKeywords": [["keyword": "synthetic", "searches": 12]]] as [String: Any]]
        case "keys_list", "key_save", "key_default", "key_reset", "key_delete":
            let key: (String, String, Int, Bool) -> [String: Any] = { ["id": $0, "name": $1, "last_four": "1234", "priority": 100, "used": $2, "reset_day": 1, "is_default": $3, "exhausted": false] }
            out = ["threshold": 249, "selectedId": "1", "keys": [key("1", "Primary", 59, true), key("2", "Backup", 0, false)], "serverSecrets": [] as [String]]
        case "key_reveal": out = ["secret": "synthetic-key-for-tests-only-0000000000000000000000000000001234"]
        case "settings_get", "settings_set": out = ["paywallEnabled": b["paywallEnabled"] as? Bool ?? false, "overrideEnabled": true]
        case "trial_reset": out = ["access": access]
        default: out = [:]
        }
        if out["ok"] == nil { out["ok"] = true }
        return try JSONSerialization.data(withJSONObject: out)
    }
}
#endif
