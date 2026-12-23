import Foundation
import Observation
import ForecastCore

/// Who is signed in. Admin is only ever true because the server said so for the token in hand.
@MainActor @Observable final class Session {
    private(set) var account: Account?
    private(set) var isAdmin = false
    private(set) var access: Access?
    /// Something the person should know, such as an expired session.
    var notice: String?

    @ObservationIgnored let api: API
    @ObservationIgnored private let keychain: Keychain

    var isSignedIn: Bool { account != nil || isAdmin }

    init(transport: Transport, keychain: Keychain) {
        self.keychain = keychain
        let device = keychain.read("device") ?? UUID().uuidString
        keychain.write("device", device)
        api = API(transport: transport, device: device)
        api.userToken = keychain.read("user")
        api.adminToken = keychain.read("admin")
        account = keychain.read("account").flatMap { try? JSONDecoder().decode(Account.self, from: Data($0.utf8)) }
        if api.userToken == nil { account = nil }
        api.onFailure = { [weak self] f in
            if f.code == "session_expired" { self?.dropAccount(notice: true) }
            if f.code == "admin_required" { self?.dropAdmin(notice: true) }
        }
    }

    private struct Me: Decodable { let access: Access; let admin, sessionExpired: Bool; let account: Account? }

    /// Checks stored tokens with the server. Offline, an ordinary session stays; admin mode waits for confirmation.
    func refresh() async {
        await retryRevocations()
        guard let me: Me = try? await api.call("me") else { return }
        access = me.access
        if me.sessionExpired { dropAccount(notice: true) } else if let a = me.account { account = a }
        if me.admin { isAdmin = true } else if api.adminToken != nil { dropAdmin(notice: true) }
    }

    private struct Opened: Decodable { let account: Account?; let session: SessionToken }

    func create(name: String, pin: String) async throws { try await open("session_create", ["name": name, "pin": pin]) }
    func login(code: String, pin: String) async throws { try await open("session_login", ["code": code, "pin": pin]) }
    private func open(_ action: String, _ body: [String: Any]) async throws {
        let r: Opened = try await api.call(action, body)
        guard let a = r.account else { throw APIFailure(code: "server_error", message: "The server had a problem. Try again.") }
        api.userToken = r.session.token; account = a
        let saved = keychain.write("user", r.session.token) && keychain.write("account", (try? JSONEncoder().encode(a)).map { String(decoding: $0, as: UTF8.self) })
        if !saved { notice = "You’re logged in, but this iPhone couldn’t remember the session." }
        await refresh()
    }
    func adminLogin(password: String) async throws {
        let r: Opened = try await api.call("admin_login", ["password": password])
        api.adminToken = r.session.token; isAdmin = true
        keychain.write("admin", r.session.token)
        await refresh()
    }

    /// The only logout: ends both sessions here at once and on the server as soon as it can be reached.
    func logout() async {
        let tokens = [api.userToken ?? "", api.adminToken ?? ""]
        dropAccount(notice: false); dropAdmin(notice: false)
        var queue = pendingRevocations; queue.append(tokens); pendingRevocations = queue
        await refresh()
    }
    private var pendingRevocations: [[String]] {
        get { keychain.read("revoke").flatMap { try? JSONDecoder().decode([[String]].self, from: Data($0.utf8)) } ?? [] }
        set { keychain.write("revoke", newValue.isEmpty ? nil : (try? JSONEncoder().encode(newValue)).map { String(decoding: $0, as: UTF8.self) }) }
    }
    private func retryRevocations() async {
        let queue = pendingRevocations
        guard !queue.isEmpty else { return }
        var left: [[String]] = []
        for t in queue where t.count == 2 {
            let old = API(transport: api.transport, device: api.device)
            old.userToken = t[0].isEmpty ? nil : t[0]; old.adminToken = t[1].isEmpty ? nil : t[1]
            do { let _: Empty = try await old.call("logout") } catch { left.append(t) }
        }
        pendingRevocations = left
    }

    func resetTrial() async throws {
        struct R: Decodable { let access: Access }
        let r: R = try await api.call("trial_reset")
        access = r.access
    }

    private func dropAccount(notice show: Bool) {
        guard api.userToken != nil || account != nil else { return }
        api.userToken = nil; account = nil
        keychain.write("user", nil); keychain.write("account", nil)
        if show { notice = "Your session ended. Log in again to sync your dashboards." }
    }
    private func dropAdmin(notice show: Bool) {
        guard api.adminToken != nil || isAdmin else { return }
        api.adminToken = nil; isAdmin = false
        keychain.write("admin", nil)
        if show { notice = "Your admin session ended. Sign in again to continue." }
    }
}
