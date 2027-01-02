//
//  LabAccountStore.swift
//
//  Being signed in to Greenroom Lab (docs/specs/lab-web.md LW2): a device link, made at Lab's server, but Lab is its own
//  device with its own token, kept in Lab's own Keychain item. Grown from App/Account/AccountStore.swift, without the
//  session library, Zoom keys or anything of Greenroom's app.
//
import Foundation

/// Where this Mac's token for Lab is kept.
protocol LabTokenStore: Sendable {
    func read() -> String?
    /// False: it could not be kept.
    func save(_ token: String) -> Bool
    func remove()
}

struct LabKeychainTokenStore: LabTokenStore {
    var key = AccountRules.tokenKey(origin: LabService.accountOrigin)
    func read() -> String? { SecretStore.get(key) }
    func save(_ token: String) -> Bool { SecretStore.set(token, forKey: key) }
    func remove() { SecretStore.remove(key) }
}

/// A sign-in that is waiting for the person in their browser.
struct LabLinking: Equatable {
    /// To compare with the one the page shows.
    var userCode: String
    var url: URL
}

@MainActor
final class LabAccountStore: ObservableObject {
    @Published private(set) var signedIn = false
    /// Who, as the service last said; nil while it has not yet.
    @Published private(set) var profile: AccountRules.Profile?
    @Published private(set) var linking: LabLinking?
    /// Asking for a sign-in code.
    @Published private(set) var starting = false
    @Published private(set) var problem: String?

    /// Told when the signed-in account comes, goes or changes.
    var changed: () -> Void = {}

    /// Greenroom's service. The keys things are kept under are named after it, wherever sign-in itself goes, so a Mac
    /// that is signed in stays signed in.
    private let origin: String
    private let labOrigin: String
    private let tokens: LabTokenStore
    private let defaults: UserDefaults
    private let openURL: (URL) -> Void
    private let copy: (String) -> Void
    private let deviceName: String
    private let sleep: (TimeInterval) async -> Void
    /// Every call to the service goes through here (also the upload's, via `CarrierClient`).
    private(set) var client: ServiceClient!
    private var task: Task<Void, Never>?

    private var profileKey: String { AccountRules.key("labAccountProfile", origin: origin) }
    private var ownerKey: String { AccountRules.key("labAccountOwner", origin: origin) }

    init(origin: String = LabService.accountOrigin, labOrigin: String = LabService.labOrigin, transport: ServiceTransport = URLSessionServiceTransport(),
         tokens: LabTokenStore = LabKeychainTokenStore(), defaults: UserDefaults = .standard,
         openURL: @escaping (URL) -> Void, copy: @escaping (String) -> Void, deviceName: String,
         sleep: @escaping (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }) {
        self.origin = origin; self.labOrigin = labOrigin; self.tokens = tokens; self.defaults = defaults
        self.openURL = openURL; self.copy = copy; self.deviceName = deviceName; self.sleep = sleep
        client = ServiceClient(origin: origin, labOrigin: labOrigin, transport: transport, token: { tokens.read() },
                               onSignedOut: { [weak self] in Task { @MainActor in self?.lost() } })
        signedIn = tokens.read() != nil
        if signedIn { profile = savedProfile() }
    }

    /// The signed-in account's id: nothing is uploaded until it is known.
    var userID: String? { signedIn ? profile?.userId : nil }

    /// Who signed in last (for "Waiting for … to sign in").
    var lastOwner: AccountRules.Owner? {
        defaults.data(forKey: ownerKey).flatMap { try? JSONDecoder().decode(AccountRules.Owner.self, from: $0) }
    }

    // MARK: Signing in

    func signIn() {
        guard !signedIn, linking == nil, !starting else { return }
        problem = nil
        starting = true
        task?.cancel()
        task = Task { [weak self] in await self?.link() }
    }

    func cancelSignIn() {
        task?.cancel(); task = nil
        starting = false
        linking = nil
        problem = nil
    }

    func openAgain() { if let linking { openURL(linking.url) } }
    func copyLink() { if let linking { copy(linking.url.absoluteString) } }

    private func link() async {
        let body = try? JSONSerialization.data(withJSONObject: ["name": deviceName])
        let answer = await client.call("/api/account/link", method: "POST", json: body, as: .anonymous)
        if Task.isCancelled { return }
        starting = false
        guard case .ok(let data) = answer, let start = AccountRules.decodeLinkStart(data),
              let page = LabService.origin(for: "/api/account/link", account: origin, lab: labOrigin),
              let url = AccountRules.linkPage(origin: page, path: start.path) else {
            switch answer {
            case .unreachable: problem = "No internet connection."
            case .refused(426, let body): problem = LabService.line426(body)
            default: problem = "Sign-in could not start. Try again."
            }
            return
        }
        linking = LabLinking(userCode: start.userCode, url: url)
        openURL(url)
        var slowDowns = 0
        var waited: TimeInterval = 0
        while waited < TimeInterval(start.expiresIn) {
            let delay = AccountRules.pollDelay(interval: start.interval, slowDowns: slowDowns)
            await sleep(delay)
            waited += delay
            if Task.isCancelled { return }
            let answer = await client.call("/api/account/link/\(start.deviceCode)", as: .anonymous)
            if Task.isCancelled { return }
            if case .refused(426, let body) = answer { linking = nil; problem = LabService.line426(body); return }
            let poll: AccountRules.Poll
            switch answer {
            case .ok(let d): poll = AccountRules.decodePoll(d, status: 200)
            case .refused(let status, let d): poll = AccountRules.decodePoll(d, status: status)
            case .signedOut, .unreachable: poll = .failed
            }
            switch poll {
            case .pending, .failed: continue
            case .slowDown: slowDowns += 1
            case .expired: break
            case .approved(let token): await approved(token); return
            }
            if poll == .expired { break }
        }
        linking = nil
        problem = "That sign-in ran out of time. Try again."
    }

    private func approved(_ token: String) async {
        let tokens = self.tokens, client = self.client!
        let kept = await AccountRules.keepToken(token, save: { tokens.save($0) }, revoke: { t in
            _ = await client.call("/api/account/devices/current/revoke", method: "POST", json: Data("{}".utf8), as: .token(t))
        })
        linking = nil
        guard kept else { problem = AccountRules.notSavedLine; return }
        profile = nil
        signedIn = true
        changed()
        await refresh()
    }

    // MARK: Who is signed in

    func refresh() async {
        guard signedIn else { return }
        let answer = await client.call("/api/account/me")
        guard signedIn, case .ok(let data) = answer else { return }
        switch AccountRules.decodeMe(data, status: 200) {
        case .signedIn(let p):
            let was = profile?.userId
            profile = p
            save(p)
            if was != p.userId { changed() }
        case .signedOut: lost()
        case .unknown: break
        }
    }

    // MARK: Signing out

    func signOut() {
        guard signedIn else { return }
        let token = tokens.read()
        forget()
        problem = nil
        if let token {
            let client = self.client!
            Task { _ = await client.call("/api/account/devices/current/revoke", method: "POST", json: Data("{}".utf8), as: .token(token)) }
        }
    }

    /// The service no longer takes the token.
    private func lost() {
        guard signedIn else { return }
        forget()
        problem = "You were signed out. Sign in again."
    }

    private func forget() {
        tokens.remove()
        defaults.removeObject(forKey: profileKey)
        signedIn = false
        profile = nil
        changed()
    }

    private func save(_ p: AccountRules.Profile) {
        defaults.set(["name": p.name, "email": p.email, "userId": p.userId ?? ""], forKey: profileKey)
        if let id = p.userId, let data = try? JSONEncoder().encode(AccountRules.Owner(id: id, email: p.email)) {
            defaults.set(data, forKey: ownerKey)
        }
    }

    private func savedProfile() -> AccountRules.Profile? {
        guard let d = defaults.dictionary(forKey: profileKey) as? [String: String], let name = d["name"], !name.isEmpty else { return nil }
        return AccountRules.Profile(name: name, email: d["email"] ?? "", userId: d["userId"].flatMap { $0.isEmpty ? nil : $0 })
    }
}
