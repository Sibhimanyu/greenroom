//
//  ServiceClient.swift
//  Greenroom
//
//  The one door from this Mac to Greenroom's own service (QuestionsRules.serviceOrigin). It owns what every caller used to
//  repeat: the base address, the device token as `Authorization: Bearer`, the JSON headers, the timeout, and the one rule for
//  a 401 (the service no longer knows this token: the account is told, once per call, and the caller hears `.signedOut`).
//  Callers (AccountStore, LibraryClient, ConnectionsStore, CarrierClient) turn a ServiceAnswer into their own words.
//  Foundation only: the tests drive it with a fake `ServiceTransport`. The seam has two real adapters: URLSession here, the
//  scripted fake in Tests/.
//
import Foundation

/// Version sent only to Greenroom's own service, never to third-party endpoints.
enum GreenroomServerVersion {
    static var current: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }
    static func add(to request: inout URLRequest) {
        request.setValue(current, forHTTPHeaderField: "X-Greenroom-Version")
    }
}

enum MandatoryUpdateRules {
    static let required = Notification.Name("GreenroomUpdateRequired")
    static func isRequired(status: Int, data: Data) -> Bool {
        guard status == 426,
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return false }
        return object["error"] as? String == "update_required"
    }
    static func observe(_ response: URLResponse, data: Data) {
        guard let http = response as? HTTPURLResponse, isRequired(status: http.statusCode, data: data) else { return }
        NotificationCenter.default.post(name: required, object: nil)
    }
}

extension URLSession {
    func greenroomData(for request: URLRequest) async throws -> (Data, URLResponse) {
        let (data, response) = try await data(for: request)
        MandatoryUpdateRules.observe(response, data: data)
        return (data, response)
    }
    func greenroomBytes(for request: URLRequest) async throws -> (URLSession.AsyncBytes, URLResponse) {
        let (bytes, response) = try await bytes(for: request)
        if (response as? HTTPURLResponse)?.statusCode == 426 {
            var body = Data()
            for try await byte in bytes { body.append(byte); if body.count > 8192 { break } }
            MandatoryUpdateRules.observe(response, data: body)
        }
        return (bytes, response)
    }
}

/// How a request reaches the network. One adapter is URLSession; the tests' is a script.
protocol ServiceTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

struct URLSessionServiceTransport: ServiceTransport {
    private let session: URLSession

    init(timeout: TimeInterval = 20) {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = timeout
        session = URLSession(configuration: c)
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ServiceTransportError.notHTTP }
        return (data, http)
    }
}

enum ServiceTransportError: Error, LocalizedError {
    case notHTTP
    var errorDescription: String? { "Greenroom did not answer." }
}

/// What the service said, in the four ways a caller has to care about.
enum ServiceAnswer {
    /// 2xx, with the body.
    case ok(Data)
    /// No device token on this Mac, or the service answered 401 to the account's token.
    case signedOut
    /// Any other status (4xx, 5xx, and a 3xx that was not followed), with the body.
    case refused(Int, Data)
    /// No answer at all: offline, timed out, or the address did not make a request.
    case unreachable(Error)
}

/// Whose name a call is made in.
enum ServiceAuth {
    /// The account's device token. No token: `.signedOut`, nothing sent. A 401 tells the account.
    case account
    /// No token (the sign-in link and its poll).
    case anonymous
    /// A token held by the caller, for a call that must go out after the account has let it go (revoking on sign-out).
    /// A 401 here is not news to the account.
    case token(String)
}

final class ServiceClient: Sendable {
    private let origin: String
    private let transport: ServiceTransport
    private let token: @Sendable () -> String?
    private let onSignedOut: @Sendable () -> Void

    /// - token: this Mac's device token, read at each call (nil when signed out).
    /// - onSignedOut: called once for each account call the service answered with 401.
    init(origin: String, transport: ServiceTransport = URLSessionServiceTransport(),
         token: @escaping @Sendable () -> String?, onSignedOut: @escaping @Sendable () -> Void) {
        self.origin = origin
        self.transport = transport
        self.token = token
        self.onSignedOut = onSignedOut
    }

    func call(_ path: String, method: String = "GET", json: Data? = nil, hostKey: String? = nil, headers: [String: String] = [:], as auth: ServiceAuth = .account) async -> ServiceAnswer {
        guard let url = URL(string: origin + path) else { return .unreachable(URLError(.badURL)) }
        var r = URLRequest(url: url)
        GreenroomServerVersion.add(to: &r)
        r.httpMethod = method
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        // The Mac's own time zone, so the emails this call triggers (crew invites, host request) say the time in it.
        r.setValue(TimeZone.current.identifier, forHTTPHeaderField: "X-Time-Zone")
        switch auth {
        case .account:
            guard let t = token() else { return .signedOut }
            r.setValue("Bearer " + t, forHTTPHeaderField: "Authorization")
        case .anonymous: break
        case .token(let t): r.setValue("Bearer " + t, forHTTPHeaderField: "Authorization")
        }
        if let hostKey { r.setValue(hostKey, forHTTPHeaderField: "X-Host-Key") }
        for (name, value) in headers { r.setValue(value, forHTTPHeaderField: name) }
        if let json { r.httpBody = json; r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        do {
            let (data, http) = try await transport.send(r)
            MandatoryUpdateRules.observe(http, data: data)
            if (200...299).contains(http.statusCode) { return .ok(data) }
            if http.statusCode == 401, case .account = auth { onSignedOut(); return .signedOut }
            return .refused(http.statusCode, data)
        } catch {
            return .unreachable(error)
        }
    }
}
