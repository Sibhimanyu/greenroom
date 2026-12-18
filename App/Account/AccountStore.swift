//
//  AccountStore.swift
//  Greenroom
//
//  The Greenroom account on this Mac (docs/specs/accounts.md A3). Signing in opens the browser at the service's /app/link page
//  with a device code; this Mac polls until the person has approved it there and is handed a long-lived device token, kept in
//  the Keychain (SecretStore). Every later call to the service sends it as `Authorization: Bearer`. Signing out revokes the
//  token on the service and deletes it here. YouTube keeps its own Google sign-in (App/YouTube), untouched.
//
import AppKit
import Foundation
import SwiftUI

@MainActor
final class AccountStore: ObservableObject {
    static let shared = AccountStore()

    enum State: Equatable {
        case signedOut
        /// The browser is open; `code` is what the link page shows, to compare.
        case signingIn(code: String)
        case signedIn(AccountRules.Profile)
    }

    @Published private(set) var state: State = .signedOut
    /// One plain sentence when the last sign-in or sign-out did not work.
    @Published private(set) var problem: String?
    /// The sign-in page this Mac opened, kept so the Account tab can offer it again (copy, or another browser) when the hand-off to the browser fails.
    @Published private(set) var linkPage: URL?

    private let origin: String
    private let session: URLSession
    private var task: Task<Void, Never>?

    init(origin: String = QuestionsRules.serviceOrigin) {
        self.origin = origin
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 15
        session = URLSession(configuration: c)
        // A token from an earlier launch: signed in at once (so the Sessions page can show), then checked against the service.
        if token != nil { state = .signedIn(AccountRules.Profile(name: "Signed in", email: "")) }
    }

    var token: String? { SecretStore.get(AccountRules.tokenKey).flatMap { AccountRules.isToken($0) ? $0 : nil } }
    var profile: AccountRules.Profile? { if case .signedIn(let p) = state { return p }; return nil }
    var isSignedIn: Bool { profile != nil }

    /// A request to the service as this account, nil when signed out.
    func request(_ path: String, method: String = "GET", host: String? = nil, json: Data? = nil) -> URLRequest? {
        guard let token, let url = AccountRules.url(origin, path) else { return nil }
        var r = URLRequest(url: url)
        r.httpMethod = method
        r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if let host { r.setValue(host, forHTTPHeaderField: "X-Host-Key") }
        if let json { r.httpBody = json; r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        return r
    }

    /// Launch and Settings: asks the service who the token is. A revoked token signs out; a network failure changes nothing.
    func refresh() async {
        guard let r = request("/api/account/me") else { return }
        guard let (data, response) = try? await session.data(for: r) else { return }
        switch AccountRules.decodeMe(data, status: (response as? HTTPURLResponse)?.statusCode ?? 0) {
        case .signedIn(let p): state = .signedIn(p)
        case .signedOut: SecretStore.remove(AccountRules.tokenKey); state = .signedOut
        case .unknown: break
        }
    }

    // MARK: Sign in

    func signIn() {
        guard !isSignedIn, task == nil else { return }
        problem = nil
        task = Task { [weak self] in
            await self?.link()
            self?.task = nil
        }
    }

    func cancel() {
        task?.cancel(); task = nil
        if case .signingIn = state { state = .signedOut }
    }

    private func link() async {
        let name = AccountRules.deviceName(Host.current().localizedName)
        guard let url = AccountRules.url(origin, "/api/account/link") else { return }
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try? JSONSerialization.data(withJSONObject: ["name": name])
        guard let (data, response) = try? await session.data(for: r), (response as? HTTPURLResponse)?.statusCode == 200,
              let start = AccountRules.decodeLinkStart(data), let page = AccountRules.linkPage(origin: origin, path: start.path) else {
            problem = "Couldn\u{2019}t reach Greenroom. Check your connection and try again."
            return
        }
        state = .signingIn(code: start.userCode)
        linkPage = page
        NSWorkspace.shared.open(page)
        let deadline = Date().addingTimeInterval(TimeInterval(start.expiresIn))
        var slow = 0
        while !Task.isCancelled, Date() < deadline {
            try? await Task.sleep(nanoseconds: UInt64(AccountRules.pollDelay(interval: start.interval, slowDowns: slow) * 1e9))
            if Task.isCancelled { return }
            guard let poll = AccountRules.url(origin, "/api/account/link/" + start.deviceCode),
                  let (d, resp) = try? await session.data(from: poll) else { continue }
            switch AccountRules.decodePoll(d, status: (resp as? HTTPURLResponse)?.statusCode ?? 0) {
            case .pending, .failed: continue
            case .slowDown: slow += 1
            case .expired:
                state = .signedOut; problem = "That sign-in ran out of time. Try again."
                return
            case .approved(let token):
                SecretStore.set(token, forKey: AccountRules.tokenKey)
                state = .signedIn(AccountRules.Profile(name: "Signed in", email: ""))
                await refresh()
                return
            }
        }
        if !Task.isCancelled { state = .signedOut; problem = "That sign-in ran out of time. Try again." }
    }

    // MARK: Sign out

    /// Revokes the token on the service, then forgets it here. If the service cannot be reached the token is still deleted
    /// here (it stays listed under Devices on the web, where it can be removed).
    func signOut() {
        task?.cancel(); task = nil
        let revoke = request("/api/account/devices/current/revoke", method: "POST", json: Data("{}".utf8))
        SecretStore.remove(AccountRules.tokenKey)
        state = .signedOut
        LibraryClient.shared.clear()
        ShareController.loaded?.accountSignedOut()
        if let revoke { Task { [session] in _ = try? await session.data(for: revoke) } }
    }
}
