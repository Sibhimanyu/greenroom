//
//  ZohoSession.swift
//  Greenroom
//
//  The signed-in Zoho account: tokens in the Keychain (service "Greenroom Zoho", never UserDefaults or a file), the
//  code-for-token exchange, a refresh two minutes before expiry that runs once however many calls ask, and sign-out
//  that revokes the refresh token. The browser part (ASWebAuthenticationSession) is `ZohoSignIn`; this file has no
//  UI so the tests drive it with a fake transport and keychain (Tests/ZohoSessionTests.swift). Spec W3 to W8.
//
import Foundation

protocol HTTPTransport {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

struct ZohoURLSessionTransport: HTTPTransport {
    var session: URLSession = .shared
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw ShareProblem.other("No answer from Zoho.") }
        return (data, http)
    }
}

/// Who is signed in, as kept with the tokens.
struct ZohoAccount: Codable, Equatable {
    var tokens: ZohoTokenSet
    var name: String = ""
    var email: String = ""
    var zuid: String = ""
}

/// The Keychain item. One generic password, service "Greenroom Zoho", its data a small JSON.
final class ZohoTokenStore {
    static let service = "Greenroom Zoho"
    static let account = "tokens"
    private let keychain: KeychainItems
    init(keychain: KeychainItems) { self.keychain = keychain }

    func load() -> ZohoAccount? {
        guard case .found(let data) = keychain.read(service: Self.service, account: Self.account) else { return nil }
        return try? JSONDecoder().decode(ZohoAccount.self, from: data)
    }

    @discardableResult
    func save(_ account: ZohoAccount) -> Bool {
        guard let data = try? JSONEncoder().encode(account) else { return false }
        return keychain.write(data, service: Self.service, account: Self.account) == errSecSuccess
    }

    func clear() { _ = keychain.delete(service: Self.service, account: Self.account) }
}

/// What the live client needs from the session.
protocol ZohoTokenProviding: AnyObject {
    func accessToken() async throws -> (token: String, region: ZohoRegion)
}

actor ZohoSession: ZohoTokenProviding {
    private let store: ZohoTokenStore
    private let transport: HTTPTransport
    private let clientID: String
    private let secret: String
    private let now: () -> Date
    private var account: ZohoAccount?
    private var refreshing: Task<ZohoTokenSet, Error>?
    /// How many refresh requests went out (the tests check single flight).
    private(set) var refreshCount = 0

    init(store: ZohoTokenStore, transport: HTTPTransport = ZohoURLSessionTransport(), clientID: String, secret: String,
         now: @escaping () -> Date = Date.init) {
        self.store = store
        self.transport = transport
        self.clientID = clientID
        self.secret = secret
        self.now = now
        self.account = store.load()
    }

    var current: ZohoAccount? { account }
    var isSignedIn: Bool { account != nil }

    func accessToken() async throws -> (token: String, region: ZohoRegion) {
        guard let a = account else { throw ShareProblem.signedOut }
        if !ZohoTokenRules.needsRefresh(expiresAt: a.tokens.expiresAt, now: now()) { return (a.tokens.accessToken, a.tokens.region) }
        let fresh = try await refresh(from: a.tokens)
        return (fresh.accessToken, fresh.region)
    }

    private func refresh(from old: ZohoTokenSet) async throws -> ZohoTokenSet {
        if let task = refreshing { return try await task.value }
        refreshCount += 1
        let task = Task { [transport, clientID, secret, now] () throws -> ZohoTokenSet in
            let answer = try await Self.post(transport, region: old.region.accounts, path: "oauth/v2/token",
                                             fields: ZohoAuthRules.refreshFields(clientID: clientID, secret: secret, refreshToken: old.refreshToken))
            guard let set = ZohoTokenRules.merge(answer, previous: old, accountsServer: old.region.accounts.absoluteString,
                                                 location: old.region.rawValue, now: now()) else {
                if case .error(let text) = answer { throw Self.problem(forTokenError: text) }
                throw ShareProblem.signedOut
            }
            return set
        }
        refreshing = task
        defer { refreshing = nil }
        do {
            let set = try await task.value
            account?.tokens = set
            if let a = account { store.save(a) }
            return set
        } catch let p as ShareProblem where p == .signedOut {
            // The refresh token no longer works: the sign-in is over.
            account = nil
            store.clear()
            throw p
        }
    }

    /// Finishes a sign-in: the code from the callback becomes tokens, which are kept.
    func complete(code: String, verifier: String, accountsServer: String?, location: String?) async throws {
        let base = accountsServer.flatMap(URL.init(string:)) ?? ZohoConfig.entryAccounts
        let answer = try await Self.post(transport, region: base, path: "oauth/v2/token",
                                         fields: ZohoAuthRules.exchangeFields(clientID: clientID, secret: secret, code: code, verifier: verifier))
        guard let set = ZohoTokenRules.merge(answer, previous: nil, accountsServer: accountsServer, location: location, now: now()) else {
            if case .error(let text) = answer { throw Self.problem(forTokenError: text) }
            throw ShareProblem.other("Zoho sent no sign-in.")
        }
        let a = ZohoAccount(tokens: set)
        account = a
        store.save(a)
    }

    func setProfile(name: String, email: String, zuid: String) {
        guard var a = account else { return }
        a.name = name; a.email = email; a.zuid = zuid
        account = a
        store.save(a)
    }

    /// Revokes the refresh token at Zoho, then forgets everything. True when Zoho confirmed.
    @discardableResult
    func signOut() async -> Bool {
        guard let a = account else { return true }
        account = nil
        store.clear()
        var items = URLComponents(url: a.tokens.region.accounts.appendingPathComponent("oauth/v2/token/revoke"), resolvingAgainstBaseURL: false)!
        items.queryItems = [URLQueryItem(name: "token", value: a.tokens.refreshToken)]
        var r = URLRequest(url: items.url!)
        r.httpMethod = "POST"
        guard let (_, http) = try? await transport.send(r) else { return false }
        return (200...299).contains(http.statusCode)
    }

    // MARK: helpers

    private static func post(_ transport: HTTPTransport, region base: URL, path: String,
                             fields: [(String, String)]) async throws -> ZohoTokenAnswer {
        var r = URLRequest(url: base.appendingPathComponent(path))
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        r.httpBody = ZohoAuthRules.formBody(fields)
        do {
            let (data, http) = try await transport.send(r)
            if http.statusCode >= 500 { throw ShareProblem.serverTrouble(http.statusCode) }
            if !(200...299).contains(http.statusCode) {
                let e = ShareProblemRules.zohoError(in: data)
                if ZohoAuthRules.looksLikeAdminBlock(e.text) || ZohoAuthRules.looksLikeAdminBlock(String(data: data, encoding: .utf8)) {
                    throw ShareProblem.adminBlock
                }
            }
            return ZohoTokenRules.parse(data)
        } catch {
            throw ShareProblemRules.map(error: error)
        }
    }

    /// `invalid_code`, `invalid_client`, `access_denied`... with the admin words, or a plain sign-in problem.
    static func problem(forTokenError text: String) -> ShareProblem {
        if ZohoAuthRules.looksLikeAdminBlock(text) { return .adminBlock }
        if text.contains("too many requests") || text.contains("Access Denied") { return .rateLimited }
        return .signedOut
    }
}
