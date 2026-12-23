import Foundation
import ForecastCore

protocol Transport: Sendable {
    func send(_ body: Data, headers: [String: String], timeout: TimeInterval) async throws -> Data
}

struct HTTPTransport: Transport {
    let url: URL
    func send(_ body: Data, headers: [String: String], timeout: TimeInterval) async throws -> Data {
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        r.httpMethod = "POST"; r.httpBody = body
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return try await URLSession.shared.data(for: r).0
    }
}

extension JSONEncoder { static var forecast: JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970; return e } }
extension JSONDecoder { static var forecast: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970; return d } }

func jsonObject(_ value: some Encodable) throws -> Any { try JSONSerialization.jsonObject(with: JSONEncoder.forecast.encode(value)) }

struct Empty: Decodable {}

/// The one typed door to the server. Errors in the body and in transport both arrive as `APIFailure`.
@MainActor final class API {
    let transport: Transport
    let device: String
    var userToken: String?
    var adminToken: String?
    /// Told about every refusal, so an expired session is noticed wherever it happens.
    var onFailure: ((APIFailure) -> Void)?

    init(transport: Transport, device: String) { self.transport = transport; self.device = device }

    func call<T: Decodable>(_ action: String, _ body: [String: Any] = [:], timeout: TimeInterval = 30, as type: T.Type = T.self) async throws -> T {
        var b = body; b["action"] = action
        var headers = ["x-forecast-device": device]
        if let userToken { headers["x-forecast-session"] = userToken }
        if let adminToken { headers["x-forecast-admin"] = adminToken }
        let data: Data
        do {
            data = try await transport.send(JSONSerialization.data(withJSONObject: b), headers: headers, timeout: timeout)
        } catch let e as URLError {
            if e.code == .cancelled { throw CancellationError() }
            throw Self.failure(e)
        }
        struct Envelope: Decodable { let ok: Bool; let error: APIFailure? }
        guard let envelope = try? JSONDecoder().decode(Envelope.self, from: data) else {
            throw APIFailure(code: "server_error", message: "The server sent an answer Forecast couldn’t read. Try again.")
        }
        guard envelope.ok else {
            let f = envelope.error ?? APIFailure(code: "server_error", message: "The server had a problem. Try again.")
            onFailure?(f)
            throw f
        }
        do { return try JSONDecoder.forecast.decode(T.self, from: data) } catch {
            throw APIFailure(code: "server_error", message: "The server sent an answer Forecast couldn’t read. Try again.")
        }
    }

    static func failure(_ e: URLError) -> APIFailure {
        switch e.code {
        case .notConnectedToInternet, .dataNotAllowed: APIFailure(code: "offline", message: "You’re offline. Check your connection and try again.")
        case .timedOut: APIFailure(code: "timeout", message: "This took too long. Try again.")
        default: APIFailure(code: "network", message: "Couldn’t reach the server. Try again.")
        }
    }
}

struct Account: Codable, Equatable, Sendable {
    let id, code: String
    let name: String?
    var displayCode: String { code.count == 8 ? "\(code.prefix(4))-\(code.suffix(4))" : code }
}
struct SessionToken: Codable, Sendable { let token: String }

struct Access: Codable, Equatable, Sendable {
    var paywallEnabled, admin: Bool
    var freeSearchesLeft, credits: Int
    var plan, planEndsAt: String?
    var overrideEnabled, purchasesAvailable, allowed: Bool
}
