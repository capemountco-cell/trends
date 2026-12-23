import Foundation

public struct SavedDashboard: Codable, Hashable, Identifiable, Sendable {
    public enum SyncState: Codable, Hashable, Sendable { case local, pending, synced, failed(String) }
    public let id: UUID
    public var name: String
    /// Missing on some older records.
    public var createdAt: Date?
    public var updatedAt: Date?
    public var dataset: TrendsDataset
    public var styles: [String: SeriesStyle]
    public var annotations: [Annotation]
    /// Account that owns it. `nil` is a guest dashboard that lives only on this device.
    public var accountID: String?
    public var sync: SyncState
    /// The server's own timestamp of the copy held here, so another device's newer copy is noticed without comparing clocks.
    public var serverVersion: String?

    public init(id: UUID = UUID(), name: String, createdAt: Date? = Date(), updatedAt: Date? = Date(), dataset: TrendsDataset,
                styles: [String: SeriesStyle], annotations: [Annotation], accountID: String? = nil, sync: SyncState = .local) {
        self.id = id; self.name = name; self.createdAt = createdAt; self.updatedAt = updatedAt; self.dataset = dataset
        self.styles = styles; self.annotations = annotations; self.accountID = accountID; self.sync = sync
    }
}

public enum DateFilter: String, CaseIterable, Sendable, Identifiable {
    case all = "All Time", today = "Today", week = "This Week", month = "This Month"
    public var id: String { rawValue }
}

public enum DashboardSort: String, CaseIterable, Sendable, Identifiable {
    case newest = "Newest", oldest = "Oldest", title = "Title"
    public var id: String { rawValue }
}

public enum DashboardList {
    /// Calendar periods in the given calendar's zone and week start (the device's own, in the app).
    public static func arrange(_ all: [SavedDashboard], search: String, filter: DateFilter, sort: DashboardSort,
                               pinned: Set<UUID>, now: Date = Date(), calendar: Calendar = .current) -> [SavedDashboard] {
        let needle = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let matches = all.filter { d in
            let textOK = needle.isEmpty || d.name.localizedCaseInsensitiveContains(needle)
                || d.dataset.series.contains { $0.keyword.localizedCaseInsensitiveContains(needle) }
            return textOK && inPeriod(d.createdAt, filter, now, calendar)
        }
        return matches.sorted { a, b in
            let pa = pinned.contains(a.id), pb = pinned.contains(b.id)
            if pa != pb { return pa }
            switch sort {
            case .title:
                let c = a.name.localizedCaseInsensitiveCompare(b.name)
                return c == .orderedSame ? a.id.uuidString < b.id.uuidString : c == .orderedAscending
            case .newest, .oldest:
                // Undated records go last either way.
                guard let da = a.createdAt, let db = b.createdAt, da != db else {
                    if (a.createdAt == nil) != (b.createdAt == nil) { return a.createdAt != nil }
                    return a.id.uuidString < b.id.uuidString
                }
                return sort == .newest ? da > db : da < db
            }
        }
    }

    static func inPeriod(_ date: Date?, _ f: DateFilter, _ now: Date, _ cal: Calendar) -> Bool {
        if f == .all { return true }
        guard let date else { return false }
        let unit: Calendar.Component = f == .today ? .day : f == .week ? .weekOfYear : .month
        return cal.dateInterval(of: unit, for: now).map { date >= $0.start && date < $0.end } ?? false
    }
}
