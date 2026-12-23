import SwiftUI
import ForecastCore

@main struct ForecastApp: App {
    @State private var session: Session
    @State private var library: Library
    @State private var workspace: Workspace
    @Environment(\.scenePhase) private var phase

    init() {
        var transport: Transport = HTTPTransport(url: Self.apiURL)
        var keychain = Keychain(), root = DashboardStore.standard, defaults = UserDefaults.standard
        #if DEBUG
        if let test = UITestSupport.current {
            transport = test.transport; keychain = test.keychain; root = test.root; defaults = test.defaults
        }
        #endif
        let store = DashboardStore(root: root)
        let session = Session(transport: transport, keychain: keychain)
        _session = State(initialValue: session)
        _library = State(initialValue: Library(store: store, session: session, defaults: defaults))
        _workspace = State(initialValue: Workspace(session: session, store: store))
    }
    static var apiURL: URL { URL(string: Bundle.main.object(forInfoDictionaryKey: "ForecastAPIURL") as? String ?? "")! }

    var body: some Scene {
        WindowGroup {
            RootView(workspace: workspace, session: session)
                .environment(session).environment(library)
                #if DEBUG
                .preferredColorScheme(UITestSupport.scheme)
                #endif
                .task {
                    await workspace.restore()
                    await library.load()
                    #if DEBUG
                    UITestSupport.current?.prepare(workspace)
                    #endif
                    await session.refresh()
                    await library.sync()
                }
        }
        .onChange(of: phase) { _, p in if p == .background { Task { await workspace.writeNow() } } }
    }
}
