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
    /// Who is signed in, by the server's id (AM2 to AM4): what queued work is stamped with and checked against. Nil when signed out,
    /// and after a first link until /api/account/me has answered. Kept between launches so it is known offline.
    @Published private(set) var owner: AccountRules.Owner? {
        didSet {
            if let id = owner?.id, id != oldValue?.id { Task { @MainActor in SessionLibrary.shared.accountReady() } }
        }
    }
    private static let realOwnerKey = "greenroomAccountOwner"
    private static let ownerKey = AccountRules.key(realOwnerKey, origin: QuestionsRules.serviceOrigin)
    /// The last account this Mac knew, signed out or not: work queued while signed out is still that account's. Forgotten at a new link.
    var lastOwner: AccountRules.Owner? {
        get { UserDefaults.standard.data(forKey: Self.ownerKey).flatMap { try? JSONDecoder().decode(AccountRules.Owner.self, from: $0) } }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.ownerKey) }
    }
    /// What newly queued work is stamped with: the signed-in account, or signed out, the last one.
    var queueOwner: AccountRules.Owner? { owner ?? lastOwner }
    /// How many times this launch has signed out, so a wait can tell the account may have changed.
    private(set) var signOuts = 0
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
        if token != nil {
            state = .signedIn(AccountRules.Profile(name: AccountRules.unknownName, email: ""))
            owner = lastOwner
            Task { await self.refresh() }
        }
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
        let held = token
        let answer = await service.call("/api/account/me")
        // Signed out, or linked anew, while this was out: the answer is about another token.
        guard token == held else { return }
        let me: AccountRules.Me
        switch answer {
        case .ok(let data): me = AccountRules.decodeMe(data, status: 200)
        case .refused(let status, let data): me = AccountRules.decodeMe(data, status: status)
        case .signedOut, .unreachable: return
        }
        switch me {
        case .signedIn(let p):
            state = .signedIn(p)
            if let id = p.userId {
                let o = AccountRules.Owner(id: id, email: p.email)
                lastOwner = o; owner = o
            }
        case .signedOut:
            CoordinatorController.sessionLog("Greenroom account: the service refused this Mac's sign-in, so it is signed out.")
            SecretStore.remove(AccountRules.tokenKey); state = .signedOut; accountLeft()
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
                // A new link: nothing known about an earlier account applies to it.
                lastOwner = nil
                let kept = await AccountRules.keepToken(token, save: { SecretStore.set($0, forKey: AccountRules.tokenKey) }, revoke: { await revoke($0) })
                guard kept else { state = .signedOut; problem = AccountRules.notSavedLine; return }
                state = .signedIn(AccountRules.Profile(name: AccountRules.unknownName, email: ""))
                await refresh()
                return
            }
        }
        if !Task.isCancelled { state = .signedOut; problem = "That sign-in ran out of time. Try again." }
    }

    // MARK: Sign out

    /// Set only by Greenroom Rooms (an open room told to the web app). Called while still signed in; the token is
    /// revoked after what it returns has ended.
    var beforeRevoke: (() -> Task<Void, Never>?)?

    /// Revokes the token on the service, then forgets it here. If the service cannot be reached the token is still deleted
    /// here (it stays listed under Devices on the web, where it can be removed).
    func signOut() {
        task?.cancel(); task = nil
        let held = token
        // What has to be said in this account\u{2019}s name while its token still works.
        let goodbye = beforeRevoke?()
        SecretStore.remove(AccountRules.tokenKey)
        state = .signedOut
        accountLeft()
        if let held { Task { await goodbye?.value; await revoke(held) } }
    }

    private func revoke(_ token: String) async {
        _ = await service.call("/api/account/devices/current/revoke", method: "POST", json: Data("{}".utf8), as: .token(token))
    }

    /// Signed out, by this person or by the service. Queued work stays for its owner.
    private func accountLeft() {
        signOuts += 1
        owner = nil
        // Own-app values from before accounts that were never given to one are not the next account's (AM4).
        ConnectionsRules.assignOwnAppValues(.standard, to: nil)
        LibraryClient.shared.clear()
        ShareController.loaded?.accountSignedOut()
        SessionLibrary.shared.accountLeft()
    }
}
