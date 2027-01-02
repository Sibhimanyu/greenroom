//
//  ServiceClient.swift
//
//  Lab's copy of Greenroom's one door to the service (App/Account/ServiceClient.swift): the two base addresses
//  (`LabService.accountOrigin`, `labOrigin`), the device token as `Authorization: Bearer`, the JSON headers, the timeout, and the one rule
//  for a 401. Cut from the original: the required-update screen and its URLSession helpers. Foundation only: the tests
//  drive it with a fake `ServiceTransport`.
//
import Foundation

/// How a request reaches the network. One adapter is URLSession; the tests' is a script.
protocol ServiceTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// A redirect is never followed: the token would go along to wherever it points.
final class ServiceNoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct URLSessionServiceTransport: ServiceTransport {
    private let session: URLSession

    init(timeout: TimeInterval = 20) {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = timeout
        session = URLSession(configuration: c, delegate: ServiceNoRedirects(), delegateQueue: nil)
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
    private let labOrigin: String
    private let transport: ServiceTransport
    private let token: @Sendable () -> String?
    private let onSignedOut: @Sendable () -> Void

    /// - token: this Mac's device token, read at each call (nil when signed out).
    /// - onSignedOut: called once for each account call the service answered with 401.
    init(origin: String, labOrigin: String = LabService.labOrigin, transport: ServiceTransport = URLSessionServiceTransport(),
         token: @escaping @Sendable () -> String?, onSignedOut: @escaping @Sendable () -> Void) {
        self.origin = origin
        self.labOrigin = labOrigin
        self.transport = transport
        self.token = token
        self.onSignedOut = onSignedOut
    }

    func call(_ path: String, method: String = "GET", json: Data? = nil, hostKey: String? = nil, headers: [String: String] = [:], as auth: ServiceAuth = .account) async -> ServiceAnswer {
        guard let base = LabService.origin(for: path, account: origin, lab: labOrigin),
              let url = URL(string: base + path) else { return .unreachable(URLError(.badURL)) }
        var r = URLRequest(url: url)
        LabService.identify(&r)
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
            if (200...299).contains(http.statusCode) { return .ok(data) }
            if http.statusCode == 401, case .account = auth { onSignedOut(); return .signedOut }
            if LabService.refusesThisVersion(http.statusCode, data) { NotificationCenter.default.post(name: LabService.updateRequired, object: nil) }
            return .refused(http.statusCode, data)
        } catch {
            return .unreachable(error)
        }
    }
}
