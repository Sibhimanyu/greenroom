//
//  ConnectionsStore.swift
//  Greenroom
//
//  Connections on this Mac (docs/specs/connections.md, phase 1). Two jobs:
//   1. The list for Settings -> Account: Zoom, YouTube and WorkDrive as the Greenroom account holds them.
//   2. The own-app credentials (Zoom's Meeting SDK and Server-to-Server apps, YouTube's Google app) follow the account. On sign-in
//      the Mac pulls them and fills its own fields (Keychain through the coordinator, so every local flow works unchanged); when a
//      field is edited while signed in, the Mac saves them to the account a moment later. If both sides have them and they
//      differ, nothing is overwritten: the person is asked once (`conflicts`).
//  The decisions are in ConnectionsRules. Secrets are never logged or shown here.
//
import AppKit
import Combine
import Foundation

@MainActor
final class ConnectionsStore: ObservableObject {
    static let shared = ConnectionsStore()

    @Published private(set) var listing: ConnectionsRules.Listing?
    /// Services whose copies differ and wait for the person's answer.
    @Published private(set) var conflicts: [ConnectionsRules.Service] = []
    @Published private(set) var problem: String?

    private weak var coordinator: CoordinatorController?
    private let service: ServiceClient
    private var bag = Set<AnyCancellable>()
    /// What the account holds, as last pulled or saved: a change is only saved when it differs.
    private var synced: [ConnectionsRules.Service: ConnectionsRules.Fields] = [:]
    private var serverCopy: [ConnectionsRules.Service: ConnectionsRules.Fields] = [:]
    /// When a person last edited each service's own-app fields on this Mac (ms). A removal on the account newer than this clears
    /// the Mac; fields are only sent up after an edit here (ConnectionsRules.decidePull).
    private let defaults = UserDefaults.standard
    private var account: String? { AccountStore.shared.owner?.id }
    private func editedAt(_ s: ConnectionsRules.Service) -> Double? {
        account.flatMap { defaults.object(forKey: ConnectionsRules.editedAtKey(s, account: $0)) as? Double }
    }
    private func markEdited(_ s: ConnectionsRules.Service, _ at: Double?) {
        if let account { defaults.set(at, forKey: ConnectionsRules.editedAtKey(s, account: account)) }
    }
    func keySharing(_ s: ConnectionsRules.Service) -> ConnectionsRules.KeySharing? {
        account.flatMap { defaults.string(forKey: ConnectionsRules.keySharingKey(s, account: $0)) }.flatMap(ConnectionsRules.KeySharing.init(rawValue:))
    }
    func setKeySharing(_ choice: ConnectionsRules.KeySharing, for s: ConnectionsRules.Service) {
        guard let account else { return }
        defaults.set(choice.rawValue, forKey: ConnectionsRules.keySharingKey(s, account: account))
        objectWillChange.send()
        if choice == .account { Task { await sync() } }
    }
    private var askingKeySharing = Set<ConnectionsRules.Service>()
    private func askKeySharingIfNeeded(_ s: ConnectionsRules.Service) {
        guard !askingKeySharing.contains(s), ConnectionsRules.askToShareKeys(choice: keySharing(s), hasLocalKeys: localSet(s), signedIn: account != nil) else { return }
        askingKeySharing.insert(s)
        defer { askingKeySharing.remove(s) }
        let alert = NSAlert()
        alert.messageText = ConnectionsRules.keySharingQuestion(s)
        alert.addButton(withTitle: "Save to account")
        alert.addButton(withTitle: "Keep on this Mac only")
        let answer = alert.runRoomsModal()
        setKeySharing(answer == .alertFirstButtonReturn ? .account : .macOnly, for: s)
    }
    private var pushTask: Task<Void, Never>?
    private var syncing = false

    init(service: ServiceClient? = nil) {
        self.service = service ?? AccountStore.shared.service
    }

    /// Called once by the coordinator: follow its own-app fields and the account's sign-in.
    func attach(_ coordinator: CoordinatorController) {
        guard self.coordinator == nil else { return }
        self.coordinator = coordinator
        startPresenceTimer()
        // Signed out at the first launch of this build: nothing says whose the old per-Mac values were.
        if AccountStore.shared.token == nil { ConnectionsRules.assignOwnAppValues(defaults, to: nil) }
        // The publishers fire before the property changes: read one hop later.
        let changes: [AnyPublisher<Void, Never>] = [
            coordinator.$sdkClientID.map { _ in () }.eraseToAnyPublisher(),
            coordinator.$sdkClientSecret.map { _ in () }.eraseToAnyPublisher(),
            coordinator.$s2sAccountID.map { _ in () }.eraseToAnyPublisher(),
            coordinator.$s2sClientID.map { _ in () }.eraseToAnyPublisher(),
            coordinator.$s2sClientSecret.map { _ in () }.eraseToAnyPublisher(),
            coordinator.$youtubeClientID.map { _ in () }.eraseToAnyPublisher(),
            coordinator.$youtubeClientSecret.map { _ in () }.eraseToAnyPublisher(),
        ]
        Publishers.MergeMany(changes).dropFirst(changes.count)
            .receive(on: DispatchQueue.main)
            .debounce(for: .seconds(1.5), scheduler: DispatchQueue.main)
            .sink { [weak self] in self?.pushChanges() }
            .store(in: &bag)
        // New Zoom keys are untried: an earlier "turned down" says nothing about them (CM31). The Mac's Zoom state is told to the
        // account when it changes (CM30).
        Publishers.MergeMany([coordinator.$sdkClientID, coordinator.$sdkClientSecret].map { $0.dropFirst().map { _ in () }.eraseToAnyPublisher() })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                guard let self, let c = self.coordinator, c.zoomOwnAppHealth != .unknown else { return }
                c.zoomOwnAppHealth = .unknown
                self.zoomPresenceChanged()
            }
            .store(in: &bag)
        coordinator.objectWillChange.debounce(for: .seconds(3), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in Task { await self?.reportZoomPresence() } }
            .store(in: &bag)
        AccountStore.shared.$owner
            .map { $0?.id }
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] id in
                guard let self else { return }
                reset()
                guard let id else { return }
                ConnectionsRules.assignOwnAppValues(defaults, to: id)
                Task { await self.sync() }
            }
            .store(in: &bag)
    }

    // MARK: Local fields (the coordinator's, Keychain behind the secrets)

    private func local(_ s: ConnectionsRules.Service) -> ConnectionsRules.Fields {
        guard let c = coordinator else { return [:] }
        c.loadSecretsIfNeeded()
        switch s {
        case .zoom: return ["sdkClientId": c.sdkClientID, "sdkClientSecret": c.sdkClientSecret, "s2sAccountId": c.s2sAccountID, "s2sClientId": c.s2sClientID, "s2sClientSecret": c.s2sClientSecret]
        case .youtube: return ["clientId": c.youtubeClientID, "clientSecret": c.youtubeClientSecret]
        case .workdrive: return [:]
        }
    }
    /// Whether this Mac holds any of the service's own-app fields.
    func localSet(_ s: ConnectionsRules.Service) -> Bool { !ConnectionsRules.normalized(local(s), s).isEmpty }

    private func fill(_ s: ConnectionsRules.Service, _ f: ConnectionsRules.Fields) {
        guard let c = coordinator else { return }
        c.loadSecretsIfNeeded()
        // Recorded first, so the change this causes is not sent back as an edit.
        synced[s] = ConnectionsRules.normalized(f, s)
        switch s {
        case .zoom:
            c.sdkClientID = f["sdkClientId"] ?? ""; c.sdkClientSecret = f["sdkClientSecret"] ?? ""
            c.s2sAccountID = f["s2sAccountId"] ?? ""; c.s2sClientID = f["s2sClientId"] ?? ""; c.s2sClientSecret = f["s2sClientSecret"] ?? ""
        case .youtube:
            c.youtubeClientID = f["clientId"] ?? ""; c.youtubeClientSecret = f["clientSecret"] ?? ""
        case .workdrive: break
        }
    }

    // MARK: Network

    private func call(_ path: String, method: String = "GET", json: Data? = nil) async -> (Data, Int)? {
        // A 401 is the service client's to handle (the account is told); here it is just no answer.
        switch await service.call(path, method: method, json: json) {
        case .ok(let d): return (d, 200)
        case .refused(let status, let d): return (d, status)
        case .signedOut, .unreachable: return nil
        }
    }

    /// The list (Settings opens, or after a change).
    func refresh() async {
        guard AccountStore.shared.isSignedIn, let (d, st) = await call("/api/account/connections") else { return }
        if let l = ConnectionsRules.decodeList(d, status: st) { listing = l }
    }

    /// Sign-in and launch: pull the account's own apps and decide per service.
    func sync() async {
        guard AccountStore.shared.isSignedIn, let account, coordinator != nil, !syncing else { return }
        syncing = true; defer { syncing = false }
        await refresh()
        await reportZoomPresence()
        guard let (d, st) = await call("/api/account/connections/own-app"), let pulled = ConnectionsRules.decodePulled(d, status: st) else { return }
        for (s, copy) in pulled {
            // The account changed while this was out: the answer is about someone else.
            guard self.account == account else { return }
            askKeySharingIfNeeded(s)
            let server = copy.fields
            serverCopy[s] = server
            if keySharing(s) == .macOnly { synced[s] = server; continue }
            switch ConnectionsRules.decidePull(local: local(s), server: copy, editedAt: editedAt(s), s) {
            case .nothing: synced[s] = server
            case .fillLocal(let f): fill(s, f)
            case .clearLocal: fill(s, [:]); markEdited(s, nil)
            case .upload(let f): await save(s, f)
            case .ask: synced[s] = nil; if !conflicts.contains(s) { conflicts.append(s) }
            }
        }
    }

    // MARK: Zoom on this Mac, told to the account (ZoomPresenceRules, CM30)

    private var lastPresence: (report: ZoomPresenceRules.Report, at: Date)?
    private var presenceTask: Task<Void, Never>?

    /// The Mac's Zoom state or the own-app verdict changed: say so soon.
    func zoomPresenceChanged() {
        presenceTask?.cancel()
        presenceTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if !Task.isCancelled { await self?.reportZoomPresence() }
        }
    }

    func reportZoomPresence() async {
        guard AccountStore.shared.isSignedIn, let c = coordinator else { return }
        let route = c.zoomRoute
        var account: String?
        var own = false
        switch route {
        case .greenroomApp(let a): account = a
        case .ownApps: own = true
        case .none: break
        }
        let report = ZoomPresenceRules.report(usable: route.isUsable, account: account, usingOwnApps: own, health: c.zoomOwnAppHealth)
        let now = Date()
        guard ZoomPresenceRules.shouldSend(last: lastPresence, now: report, at: now) else { return }
        guard let (_, st) = await call("/api/account/connections/zoom/presence", method: "POST", json: ZoomPresenceRules.body(report, at: now)), st == 200 else { return }
        lastPresence = (report, now)
        if report.ownAppBroken { await refresh() }
    }

    /// Every 20 minutes while signed in, so "checked" on the web stays true.
    private func startPresenceTimer() {
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(ZoomPresenceRules.refreshEvery * 1_000_000_000))
                await self?.reportZoomPresence()
            }
        }
    }

    /// Removes the service's own app from the account (DELETE .../own-app) and clears this Mac's copy. False when the server did
    /// not take it; nothing changes here then.
    func removeOwnApp(_ s: ConnectionsRules.Service) async -> Bool {
        guard AccountStore.shared.isSignedIn, coordinator != nil else { return false }
        switch await service.call("/api/account/connections/\(s.rawValue)/own-app", method: "DELETE", headers: ["X-Greenroom": "1"]) {
        case .ok:
            fill(s, [:]); markEdited(s, nil); serverCopy[s] = [:]; problem = nil
            if s == .zoom { coordinator?.zoomOwnAppHealth = .unknown; zoomPresenceChanged() }
            await refresh()
            return true
        default:
            problem = "Couldn\u{2019}t remove your own \(s.title) app from your account. Try again."
            return false
        }
    }

    private func save(_ s: ConnectionsRules.Service, _ f: ConnectionsRules.Fields) async {
        // Nothing is uploaded before the account is known and has answered (AM4).
        guard ConnectionsRules.mayPushKeys(keySharing(s)) else { return }
        let n = ConnectionsRules.normalized(f, s)
        guard let (_, st) = await call("/api/account/connections/\(s.rawValue)/own-app", method: "POST", json: ConnectionsRules.pushBody(n, s)) else {
            problem = "Couldn\u{2019}t save your own \(s.title) app to your account. It will try again after your next change."
            return
        }
        if st == 200 { synced[s] = n; problem = nil; await refresh() }
        else { problem = st == 503 ? "Saving your own app to your account isn\u{2019}t set up on the server yet." : "Couldn\u{2019}t save your own \(s.title) app to your account." }
    }

    /// A field was edited: save what differs from the account's copy (never while a question is open, never before the first pull).
    private func pushChanges() {
        guard AccountStore.shared.isSignedIn, coordinator != nil, !syncing else { return }
        pushTask?.cancel()
        pushTask = Task { [weak self] in
            guard let self else { return }
            for s in ConnectionsRules.Service.allCases where s.hasOwnApp {
                askKeySharingIfNeeded(s)
                guard ConnectionsRules.mayPushKeys(keySharing(s)), !conflicts.contains(s), let have = synced[s] else { continue }
                let now = ConnectionsRules.normalized(local(s), s)
                if now != have { markEdited(s, Date().timeIntervalSince1970 * 1000); await save(s, now) }
            }
        }
    }

    // MARK: The answer to a conflict

    func useAccount(_ s: ConnectionsRules.Service) {
        if let f = serverCopy[s] { fill(s, f) }
        conflicts.removeAll { $0 == s }
    }
    func keepThisMac(_ s: ConnectionsRules.Service) {
        conflicts.removeAll { $0 == s }
        let f = local(s)
        markEdited(s, Date().timeIntervalSince1970 * 1000)
        Task { await save(s, f) }
    }

    private func reset() {
        lastPresence = nil
        pushTask?.cancel(); synced = [:]; serverCopy = [:]; conflicts = []; listing = nil; problem = nil
    }
}


