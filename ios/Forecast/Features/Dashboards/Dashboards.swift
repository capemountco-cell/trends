import SwiftUI
import ForecastCore

struct DashboardsPanel: View {
    let open: (SavedDashboard) -> Void
    let refresh: (SavedDashboard) -> Void
    let save: () -> Void
    let login: () -> Void
    let canSave: Bool
    let didDelete: (UUID) -> Void
    @Environment(Library.self) private var library
    @Environment(Session.self) private var session
    @State private var search = ""
    @State private var filter = DateFilter.all
    @State private var sort = DashboardSort.newest
    @State private var deleting: SavedDashboard?
    @State private var busy: UUID?
    @State private var problem: String?
    @State private var moving = false

    var body: some View {
        let list = DashboardList.arrange(library.items, search: search, filter: filter, sort: sort, pinned: library.pins)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if canSave { Button("Save This Chart", action: save).buttonStyle(.primaryCapsule) }
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.inkSecondary).accessibilityHidden(true)
                    TextField("Search titles and keywords", text: $search).autocorrectionDisabled().submitLabel(.search)
                }.fieldStyle()
                FlowLayout(spacing: 6, lineSpacing: 2) {
                    ForEach(DateFilter.allCases) { f in
                        Button { filter = f } label: {
                            Text(f.rawValue).font(.subheadline.weight(.medium)).padding(.horizontal, 12).frame(minHeight: 36)
                                .foregroundStyle(filter == f ? Theme.onInk : Theme.ink).background(filter == f ? Theme.ink : Theme.field, in: Capsule())
                                .frame(minWidth: Theme.hit, minHeight: Theme.hit).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityAddTraits(filter == f ? .isSelected : [])
                    }
                    Menu { Picker("Sort", selection: $sort) { ForEach(DashboardSort.allCases) { Text($0.rawValue).tag($0) } } } label: {
                        Label(sort.rawValue, systemImage: "arrow.up.arrow.down").font(.subheadline.weight(.medium)).foregroundStyle(Theme.ink).padding(.horizontal, 8).frame(minHeight: Theme.hit).contentShape(Rectangle())
                    }.accessibilityLabel("Sort").accessibilityValue(sort.rawValue)
                }
                accountStatus
                if let p = problem ?? library.problem { Notice(.error, p) { problem = nil; library.problem = nil } }
                if list.isEmpty {
                    Text(library.items.isEmpty ? "Charts you save appear here, even offline." : "No dashboards match.").font(.subheadline).foregroundStyle(Theme.inkSecondary)
                        .frame(maxWidth: .infinity).multilineTextAlignment(.center).padding(.vertical, 32)
                }
                ForEach(list) { row($0) }
            }.padding(16)
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await library.sync() }
        .confirmationDialog("Delete “\(deleting?.name ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible, presenting: deleting) { d in
            Button("Delete", role: .destructive) { Task { await delete(d) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text($0.accountID == nil ? "It’s stored only on this iPhone. This can’t be undone." : "It’s removed from your account too. This can’t be undone.") }
        .confirmationDialog("Move to your account?", isPresented: $moving, titleVisibility: .visible) {
            Button("Move \(library.guestItems.count) Dashboard\(library.guestItems.count == 1 ? "" : "s")") { Task { await library.moveGuestItemsToAccount() } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("They’ll sync to anyone who logs in with your session code and PIN.") }
    }

    @ViewBuilder private var accountStatus: some View {
        if let a = session.account {
            HStack {
                Text("Session \(a.name.map { "\($0), " } ?? "")\(a.displayCode)").font(.footnote).foregroundStyle(Theme.inkSecondary).textSelection(.enabled)
                Spacer()
                IconButton("arrow.triangle.2.circlepath", "Sync now", busy: library.isSyncing) { Task { await library.sync() } }
            }
            if !library.guestItems.isEmpty { Button("Move This iPhone’s Dashboards to Your Account") { moving = true }.buttonStyle(.secondaryCapsule) }
        } else {
            HStack {
                Text("Saved on this iPhone only.").font(.footnote).foregroundStyle(Theme.inkSecondary)
                Spacer()
                Button("Log In to Sync", action: login).font(.subheadline.weight(.semibold)).buttonStyle(.plain).frame(minHeight: Theme.hit).contentShape(Rectangle())
            }
        }
    }

    private func row(_ d: SavedDashboard) -> some View {
        let pinned = library.pins.contains(d.id)
        return VStack(alignment: .leading, spacing: 0) {
            Button { open(d) } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(d.name).font(.headline).multilineTextAlignment(.leading)
                    Text(d.createdAt.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "Date unknown").font(.footnote).foregroundStyle(Theme.inkSecondary)
                    Text(d.dataset.series.prefix(4).map(\.keyword).formatted(.list(type: .and, width: .narrow)) + (d.dataset.series.count > 4 ? " +\(d.dataset.series.count - 4)" : ""))
                        .font(.subheadline).foregroundStyle(Theme.inkSecondary).lineLimit(2).multilineTextAlignment(.leading)
                    if let s = Self.status(d.sync) { Label(s.text, systemImage: s.icon).font(.footnote).foregroundStyle(s.bad ? Theme.danger : Theme.inkSecondary) }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 4).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityHint("Opens the saved chart").accessibilityIdentifier("dashboard-\(d.name)")
            HStack(spacing: 0) {
                IconButton(pinned ? "pin.fill" : "pin", pinned ? "Unpin \(d.name)" : "Pin \(d.name)", selected: pinned) { library.togglePin(d.id) }
                if d.dataset.source == .provider { IconButton("arrow.clockwise", "Refresh \(d.name) with new data") { refresh(d) } }
                Spacer()
                IconButton("trash", "Delete \(d.name)", busy: busy == d.id) { deleting = d }
            }.padding(.horizontal, 6).padding(.bottom, 4)
        }
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.border) }
    }
    static func status(_ s: SavedDashboard.SyncState) -> (text: String, icon: String, bad: Bool)? {
        switch s {
        case .local, .synced: nil
        case .pending: ("Waiting to sync", "clock", false)
        case .failed(let m): ("Not synced. \(m)", "exclamationmark.icloud", true)
        }
    }
    private func delete(_ d: SavedDashboard) async {
        busy = d.id; defer { busy = nil }
        do { try await library.delete(d); didDelete(d.id) } catch { problem = "“\(d.name)” wasn’t deleted. \(error.localizedDescription)" }
    }
}

struct SaveSheet: View {
    let workspace: Workspace
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    /// Fixed while the sheet is open, so a retry can never create a second dashboard.
    @State private var newID = UUID()
    @State private var saving = false
    @State private var problem: String?
    private var current: SavedDashboard? { workspace.dashboardID.flatMap { id in library.items.first { $0.id == id } } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    LabeledField(title: "Name") { TextField("Dashboard name", text: $name).submitLabel(.done).fieldStyle().accessibilityIdentifier("dashboard-name") }
                    if let problem { Notice(.error, problem) }
                    Button { save(current?.id ?? newID) } label: { if saving { ProgressView().tint(Theme.onInk) } else { Text(current == nil ? "Save" : "Update") } }.buttonStyle(.primaryCapsule)
                    if current != nil { Button("Save as New") { save(newID) }.buttonStyle(.secondaryCapsule) }
                }.padding(20).disabled(saving)
            }
            .background(Theme.canvas.ignoresSafeArea()).navigationTitle("Save Dashboard").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(saving) } }
        }
        .presentationDetents([.medium, .large]).interactiveDismissDisabled(saving)
        .onAppear { if name.isEmpty { name = current?.name ?? workspace.dataset?.series.prefix(3).map(\.keyword).joined(separator: ", ") ?? "" } }
    }
    private func save(_ id: UUID) {
        guard !saving else { return }
        let clean = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
        guard !clean.isEmpty else { problem = "Enter a name."; return }
        let old = library.items.first { $0.id == id }
        guard let d = workspace.makeDashboard(id: id, name: clean, createdAt: old?.createdAt, accountID: old?.accountID) else { return }
        saving = true; problem = nil
        Task {
            defer { saving = false }
            do {
                try await library.save(d)
                workspace.didSave(id)
                if case .failed(let m)? = library.items.first(where: { $0.id == id })?.sync { workspace.message = "Saved on this iPhone. It hasn’t synced yet: \(m)" } else { workspace.message = "Saved “\(clean)”." }
                dismiss()
            } catch { problem = "Not saved. \(error.localizedDescription)" }
        }
    }
}
