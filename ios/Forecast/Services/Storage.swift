import Foundation
import Security
import ForecastCore

/// Secrets only: session tokens and the random device identifier.
struct Keychain: Sendable {
    var service = "com.capemountco.forecast"

    func read(_ key: String) -> String? {
        var q = base(key); q[kSecReturnData as String] = true; q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    @discardableResult func write(_ key: String, _ value: String?) -> Bool {
        SecItemDelete(base(key) as CFDictionary)
        guard let value else { return true }
        var q = base(key)
        q[kSecValueData as String] = Data(value.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }
    private func base(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: key]
    }
}

/// What was on screen, so an unsaved chart and its notes survive a relaunch.
struct WorkspaceSnapshot: Codable, Sendable {
    var query: TrendsQuery
    var includeRelated: Bool
    var dataset: TrendsDataset?
    var styles: [String: SeriesStyle]
    var barWidth: Double
    var annotations: [Annotation]
    var related: [String: RelatedQueries]
    var dashboardID: UUID?
    var hasUnsavedNotes: Bool
}

/// One JSON file per dashboard, written atomically, so a failed write never damages an earlier save.
actor DashboardStore {
    let root: URL
    private var folder: URL { root.appendingPathComponent("Dashboards", isDirectory: true) }
    init(root: URL) { self.root = root }

    static var standard: URL { URL.applicationSupportDirectory.appendingPathComponent("Forecast", isDirectory: true) }

    func loadAll() throws -> (items: [SavedDashboard], unreadable: Int) {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var items: [SavedDashboard] = [], bad = 0
        for url in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) where url.pathExtension == "json" {
            if let d = try? Data(contentsOf: url), let v = try? JSONDecoder.forecast.decode(SavedDashboard.self, from: d) { items.append(v) } else { bad += 1 }
        }
        return (items, bad)
    }
    func save(_ d: SavedDashboard) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder.forecast.encode(d).write(to: file(d.id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    func delete(_ id: UUID) throws {
        let f = file(id)
        if FileManager.default.fileExists(atPath: f.path) { try FileManager.default.removeItem(at: f) }
    }
    private func file(_ id: UUID) -> URL { folder.appendingPathComponent(id.uuidString + ".json") }

    func saveWorkspace(_ s: WorkspaceSnapshot) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder.forecast.encode(s).write(to: root.appendingPathComponent("workspace.json"), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    func loadWorkspace() -> WorkspaceSnapshot? {
        (try? Data(contentsOf: root.appendingPathComponent("workspace.json"))).flatMap { try? JSONDecoder.forecast.decode(WorkspaceSnapshot.self, from: $0) }
    }
}
