//
//  AccountStore.swift
//  Greenroom
//
//  The Greenroom account on this Mac (docs/specs/accounts.md A3). Signing in opens the browser at the service's /app/link page
//  with a device code; this Mac polls until the person has approved it there and is handed a long-lived device token, kept in
//  the Keychain (SecretStore). Every later call to the service sends it as `Authorization: Bearer`. Signing out revokes the
//  token on the service and deletes it here. YouTube uses the account connection, or an existing legacy Mac connection (App/YouTube).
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

        var isSignedInValue: Bool { if case .signedIn = self { return true }; return false }
    }

    @Published private(set) var state: State = .signedOut {
        didSet {
            // Signed in (at launch or just now): leftover events go out and sessions made while signed out are offered to the account (one-truth Phase A).
            if case .signedIn = state, !oldValue.isSignedInValue { Task { @MainActor in SessionLibrary.shared.accountReady() } }
        }
    }
    /// One plain sentence when the last sign-in or sign-out did not work.
    @Published private(set) var problem: String?
    /// The sign-in page this Mac opened, kept so the Account tab can offer it again (copy, or another browser) when the hand-off to the browser fails.
    @Published private(set) var linkPage: URL?

    private let origin: String
    private var task: Task<Void, Never>?
    private var checking = false

    /// Every call to the service goes through this one client (device token, headers, timeout, the 401 rule).
    private(set) lazy var service = ServiceClient(
        origin: origin,
        token: { SecretStore.get(AccountRules.tokenKey).flatMap { AccountRules.isToken($0) ? $0 : nil } },
        onSignedOut: { [weak self] in Task { @MainActor in self?.serviceRefusedToken() } })

    init(origin: String = QuestionsRules.serviceOrigin) {
        self.origin = origin
        // A token from an earlier launch: signed in at once (so the Sessions page can show), then checked against the service.
        if token != nil { state = .signedIn(AccountRules.Profile(name: AccountRules.unknownName, email: "")) }
    }

    var token: String? { SecretStore.get(AccountRules.tokenKey).flatMap { AccountRules.isToken($0) ? $0 : nil } }
    var profile: AccountRules.Profile? { if case .signedIn(let p) = state { return p }; return nil }
    var isSignedIn: Bool { profile != nil }

    /// The service answered 401 to this Mac's token: ask who it thinks we are (a revoked token signs out; one check at a time).
    func serviceRefusedToken() {
        guard !checking, isSignedIn else { return }
        Task { await refresh() }
    }

    /// Launch and Settings: asks the service who the token is. A revoked token signs out; a network failure changes nothing.
    func refresh() async {
        guard !checking else { return }
        checking = true; defer { checking = false }
        let answer = await service.call("/api/account/me")
        let me: AccountRules.Me
        switch answer {
        case .ok(let data): me = AccountRules.decodeMe(data, status: 200)
        case .refused(let status, let data): me = AccountRules.decodeMe(data, status: status)
        case .signedOut, .unreachable: return
        }
        switch me {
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
        guard case .ok(let data) = await service.call("/api/account/link", method: "POST", json: try? JSONSerialization.data(withJSONObject: ["name": name]), as: .anonymous),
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
            let d: Data, status: Int
            switch await service.call("/api/account/link/" + start.deviceCode, as: .anonymous) {
            case .ok(let data): d = data; status = 200
            case .refused(let code, let data): d = data; status = code
            case .signedOut, .unreachable: continue
            }
            switch AccountRules.decodePoll(d, status: status) {
            case .pending, .failed: continue
            case .slowDown: slow += 1
            case .expired:
                state = .signedOut; problem = "That sign-in ran out of time. Try again."
                return
            case .approved(let token):
                SecretStore.set(token, forKey: AccountRules.tokenKey)
                state = .signedIn(AccountRules.Profile(name: AccountRules.unknownName, email: ""))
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
        let held = token
        SecretStore.remove(AccountRules.tokenKey)
        state = .signedOut
        LibraryClient.shared.clear()
        ShareController.loaded?.accountSignedOut()
        if let held { Task { [service] in _ = await service.call("/api/account/devices/current/revoke", method: "POST", json: Data("{}".utf8), as: .token(held)) } }
    }
}
