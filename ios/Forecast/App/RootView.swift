import SwiftUI
import UniformTypeIdentifiers
import ForecastCore

enum Panel { case dashboards, admin }

struct RootView: View {
    @Environment(Session.self) private var session
    @Environment(Library.self) private var library
    @Bindable var workspace: Workspace
    @State private var chat: ChatModel
    @State private var panel: Panel?
    @State private var sheet: Sheet?
    @State private var importing = false
    /// Waiting for a yes, because it would discard unsaved notes.
    @State private var replacing: Replacement?
    @Environment(\.accessibilityReduceMotion) private var still

    enum Sheet: Int, Identifiable { case account, admin, chat, save, paywall; var id: Int { rawValue } }
    struct Replacement { let run: () -> Void }

    init(workspace: Workspace, session: Session) {
        self.workspace = workspace
        _chat = State(initialValue: ChatModel(session: session))
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            VStack(spacing: 0) { header; main }.background(Theme.canvas.ignoresSafeArea())
                .accessibilityHidden(panel != nil)
            if let panel {
                Group {
                    switch panel {
                    case .dashboards:
                        SidePanel(title: "Saved Dashboards", close: { show(nil) }) {
                            DashboardsPanel(open: { d in guarded { workspace.open(d); show(nil) } },
                                            refresh: { d in guarded { workspace.open(d); show(nil); workspace.fetch() } },
                                            save: { sheet = .save }, login: { sheet = .account }, canSave: workspace.dataset != nil, didDelete: workspace.didDelete)
                        }
                    case .admin: SidePanel(title: "Admin", close: { show(nil) }) { AdminPanel(session: session) }
                    }
                }
                .transition(still ? .opacity : .move(edge: .trailing).combined(with: .opacity)).zIndex(1)
            }
        }
        .foregroundStyle(Theme.ink).tint(Theme.ink)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.commaSeparatedText, .plainText]) { r in
            switch r {
            case .success(let url): workspace.importCSV(url)
            case .failure(let e): workspace.failure = APIFailure(code: "import", message: "The file couldn’t be opened: \(e.localizedDescription)")
            }
        }
        .sheet(item: $sheet) { s in
            switch s {
            case .account: AccountSheet()
            case .admin: AdminLoginSheet { show(.admin) }
            case .chat: if let d = workspace.dataset { ChatSheet(model: chat, dataset: d) }
            case .save: SaveSheet(workspace: workspace)
            case .paywall: PaywallSheet()
            }
        }
        .confirmationDialog("Replace this chart?", isPresented: Binding(get: { replacing != nil }, set: { if !$0 { replacing = nil } }), titleVisibility: .visible) {
            Button("Replace Chart", role: .destructive) { let r = replacing; replacing = nil; r?.run() }
            Button("Cancel", role: .cancel) { replacing = nil }
        } message: { Text("Its notes haven’t been saved to a dashboard and will be removed.") }
        .onChange(of: workspace.paymentRequired) { _, need in if need { workspace.paymentRequired = false; sheet = .paywall } }
        .onChange(of: session.isAdmin) { _, on in if !on, panel == .admin { show(nil) } }
        .onChange(of: session.account?.id) { old, new in
            Task { if let old, new == nil { await library.removeSyncedCopies(of: old) }; await library.sync() }
        }
        .onOpenURL { url in if let ref = ShareLinkParser.parse(url) { openLink(ref) } }
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { a in if let u = a.webpageURL, let ref = ShareLinkParser.parse(u) { openLink(ref) } }
    }

    private func show(_ p: Panel?) { withAnimation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.3)) { panel = p } }
    private func guarded(_ run: @escaping () -> Void) { if workspace.hasUnsavedNotes { replacing = Replacement(run: run) } else { run() } }
    private func openLink(_ ref: ShareReference) { guarded { show(nil); Task { await workspace.open(ref) } } }

    @State private var scrollTop = 0
    private var header: some View {
        HStack(spacing: 0) {
            // Returns to the top of the workspace. It never clears the chart.
            Button { show(nil); scrollTop += 1 } label: {
                Image("Logo").resizable().scaledToFit().frame(height: 25).foregroundStyle(Theme.ink).frame(minHeight: Theme.hit).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityLabel("Forecast").accessibilityHint("Returns to the main workspace")
            Spacer(minLength: 8)
            IconButton("bookmark", "Saved Dashboards") { show(.dashboards) }
            IconButton(session.isAdmin ? "shield.lefthalf.filled" : "shield", session.isAdmin ? "Admin" : "Admin sign-in") { if session.isAdmin { show(.admin) } else { sheet = .admin } }
            if session.isSignedIn {
                IconButton("rectangle.portrait.and.arrow.right", "Logout") { show(nil); Task { await session.logout() } }
            } else {
                IconButton("person.crop.circle", "Log in") { sheet = .account }
            }
        }
        .padding(.leading, 16).padding(.trailing, 6).padding(.vertical, 4)
    }

    private var main: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(spacing: 14) {
                    if let n = session.notice { Notice(.warning, n) { session.notice = nil } }
                    QueryCard(workspace: workspace, fetch: { guarded { workspace.fetch() } }, pickFile: { guarded { importing = true } }, openLink: openLink).id("top")
                    Color.clear.frame(height: 0).id("results").accessibilityHidden(true)
                    if let f = workspace.failure { failure(f) }
                    if let w = workspace.warning { Notice(.warning, w) { workspace.warning = nil } }
                    if let m = workspace.message { Notice(.info, m) { workspace.message = nil }.accessibilityIdentifier("message") }
                    if let d = workspace.dataset {
                        ChartCard(workspace: workspace, dataset: d) { chat.opened(with: d); sheet = .chat }
                        Button(workspace.dashboardID == nil ? "Save Dashboard" : "Update Saved Dashboard") { sheet = .save }.buttonStyle(.secondaryCapsule)
                        ChartTypesCard(workspace: workspace, dataset: d)
                        RelatedCard(workspace: workspace, dataset: d)
                    } else if !workspace.isLoading {
                        Text("Add keywords and fetch, or import a Google Trends CSV, to see a chart here.").font(.subheadline).foregroundStyle(Theme.inkSecondary)
                            .multilineTextAlignment(.center).padding(.vertical, 40).padding(.horizontal, 20)
                    }
                }
                .padding(.horizontal, 12).padding(.top, 6).padding(.bottom, 32).frame(maxWidth: 760).frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            // A new chart comes into view by itself, along with any message about it.
            .onChange(of: workspace.dataset?.id) { old, new in
                if new != nil { withAnimation(still ? nil : .easeInOut) { reader.scrollTo("results", anchor: .top) } }
            }
            .onChange(of: scrollTop) { withAnimation { reader.scrollTo("top", anchor: .top) } }
        }
        .onChange(of: workspace.message) { _, m in if let m { AccessibilityNotification.Announcement(m).post() } }
    }

    private func failure(_ f: APIFailure) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Notice(.error, f.message + (workspace.isPrevious ? " Your previous results are still shown." : "")) { workspace.failure = nil }
            if f.allowsTryAnyway {
                Button("Try Anyway") { guarded { workspace.fetch(override: true) } }.buttonStyle(.secondaryCapsule)
            } else if !["import", "share", "no_keys", "invalid_input"].contains(f.code) {
                Button("Try Again") { guarded { workspace.fetch() } }.buttonStyle(.secondaryCapsule)
            }
        }
    }
}
