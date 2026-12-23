import Foundation
import Observation
import ForecastCore

/// Saved dashboards: always on this device first, then on the account when there is one.
@MainActor @Observable final class Library {
    private(set) var all: [SavedDashboard] = []
    private(set) var pins: Set<UUID>
    private(set) var isSyncing = false
    var problem: String?

    @ObservationIgnored private let store: DashboardStore
    @ObservationIgnored private let session: Session
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var saving: Set<UUID> = []

    init(store: DashboardStore, session: Session, defaults: UserDefaults) {
        self.store = store; self.session = session; self.defaults = defaults
        pins = Set((defaults.stringArray(forKey: "pinnedDashboards") ?? []).compactMap(UUID.init(uuidString:)))
    }

    /// Guest dashboards plus the signed-in account's own.
    var items: [SavedDashboard] { all.filter { $0.accountID == nil || $0.accountID == session.account?.id } }
    var guestItems: [SavedDashboard] { all.filter { $0.accountID == nil } }

    func load() async {
        do {
            let r = try await store.loadAll()
            all = r.items
            if r.unreadable > 0 { problem = "\(r.unreadable) saved dashboard\(r.unreadable == 1 ? "" : "s") couldn’t be read and \(r.unreadable == 1 ? "was" : "were") left untouched." }
        } catch { problem = "Saved dashboards couldn’t be opened: \(error.localizedDescription)" }
    }

    /// Returns only once the dashboard is safely stored here. Saving the same ID again replaces it.
    func save(_ d: SavedDashboard) async throws {
        guard saving.insert(d.id).inserted else { return }
        defer { saving.remove(d.id) }
        var d = d
        if d.accountID == nil, !all.contains(where: { $0.id == d.id }) { d.accountID = session.account?.id }
        d.sync = d.accountID == nil ? .local : .pending
        try await put(d)
        if d.accountID != nil { await push(d) }
    }

    func rename(_ d: SavedDashboard, to name: String) async throws { var d = d; d.name = name; d.updatedAt = Date(); try await save(d) }

    func delete(_ d: SavedDashboard) async throws {
        // The account copy goes first; otherwise the next sync would bring it back.
        if d.accountID != nil { let _: Empty = try await session.api.call("dashboard_delete", ["id": d.id.uuidString]) }
        try await store.delete(d.id)
        all.removeAll { $0.id == d.id }
        if pins.remove(d.id) != nil { savePins() }
    }

    func togglePin(_ id: UUID) {
        if pins.remove(id) == nil { pins.insert(id) }
        savePins()
    }
    private func savePins() { defaults.set(pins.map(\.uuidString), forKey: "pinnedDashboards") }

    /// Only ever called after the person agrees.
    func moveGuestItemsToAccount() async {
        guard let id = session.account?.id else { return }
        for var d in guestItems {
            d.accountID = id; d.sync = .pending
            do { try await put(d); await push(d) } catch { problem = "“\(d.name)” couldn’t be moved: \(error.localizedDescription)" }
        }
    }

    private struct Remote: Decodable { let id: UUID; let updated_at: String }
    private struct List: Decodable { let dashboards: [Remote] }
    private struct Payload: Decodable { let payload: SavedDashboard }
    private struct Saved: Decodable { let updated_at: String }

    func sync() async {
        guard let account = session.account?.id, !isSyncing else { return }
        isSyncing = true; defer { isSyncing = false }
        for d in all where d.accountID == account && d.sync != .synced { await push(d) }
        do {
            let list: List = try await session.api.call("dashboards_list")
            for r in list.dashboards {
                let local = all.first { $0.id == r.id }
                guard local?.serverVersion != r.updated_at, local == nil || local?.sync == .synced else { continue }
                var d = (try await session.api.call("dashboard_get", ["id": r.id.uuidString], as: Payload.self)).payload
                d.accountID = account; d.sync = .synced; d.serverVersion = r.updated_at
                try await put(d)
            }
            let remote = Set(list.dashboards.map(\.id))
            for d in all where d.accountID == account && d.sync == .synced && !remote.contains(d.id) {
                try await store.delete(d.id); all.removeAll { $0.id == d.id }
                if pins.remove(d.id) != nil { savePins() }
            }
        } catch { if !(error is CancellationError) { problem = "Sync didn’t finish. \(error.localizedDescription)" } }
    }

    /// After logout, copies that are safe on the account leave this device. Unsynced ones wait for the next login.
    func removeSyncedCopies(of account: String) async {
        for d in all where d.accountID == account && d.sync == .synced {
            try? await store.delete(d.id); all.removeAll { $0.id == d.id }
        }
    }

    private func put(_ d: SavedDashboard) async throws {
        try await store.save(d)
        if let i = all.firstIndex(where: { $0.id == d.id }) { all[i] = d } else { all.append(d) }
    }
    private func push(_ d: SavedDashboard) async {
        var d = d
        do {
            let r: Saved = try await session.api.call("dashboard_save", ["id": d.id.uuidString, "name": d.name, "payload": try jsonObject(d),
                                                                        "createdAt": (d.createdAt ?? Date()).ISO8601Format()], timeout: 60)
            d.sync = .synced; d.serverVersion = r.updated_at
        } catch { d.sync = .failed(error is CancellationError ? "Sync was interrupted." : error.localizedDescription) }
        do { try await put(d) } catch { problem = "“\(d.name)” couldn’t be updated on this iPhone." }
    }
}
