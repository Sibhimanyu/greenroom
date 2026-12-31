//
//  ShareController.swift
//  Greenroom
//
//  The app-side owner of sharing (docs/specs/workdrive-sharing.md): whether WorkDrive is connected to this Greenroom account,
//  the sharer's records and running upload, the sessions shared with this account with their downloads, and the saved versions
//  that go between people. Views read it; the work is done by `ShareEngine`, `ShareReceiver` and `CarrierClient`, which know
//  nothing of the UI. One upload at a time; it waits while a recording runs (W24), keeps the Mac awake (W23) and says when it
//  is done with a banner (W25).
//
import AppKit
import AVFoundation
import Combine
import Foundation

extension Notification.Name {
    /// Something landed in `Documents/Greenroom/Shared`: the Sessions page scans again (object: a folder path to open, or nil).
    static let shareControllerLoaded = Notification.Name("GreenroomShareControllerLoaded")
    /// object: a session folder path to open (nil: only rescan). userInfo `["editor": true]` opens it in the editor.
    static let sharedSessionsChanged = Notification.Name("GreenroomSharedSessionsChanged")
    /// The editor kept a new version. object: the take's file URL; userInfo `["id": <version id>]`.
    static let takeVersionSaved = Notification.Name("GreenroomTakeVersionSaved")
    /// A session folder that kept something is done (object: its URL): the auto-save to the cloud listens.
    static let sessionFolderFinished = Notification.Name("GreenroomSessionFolderFinished")
    /// A `greenroom://session?id=` link (the web page's "Open in the Mac app"): the Sessions page opens it (object: library session id).
    static let openLibrarySession = Notification.Name("GreenroomOpenLibrarySession")
    /// An export finished (object: the video's file URL; userInfo `["folder": <session folder path>, "seconds": <length>, "send": Bool]`).
    /// `send` true: the person asked to send the render to the session (W169).
    static let renderFinished = Notification.Name("GreenroomRenderFinished")
}

/// A flag one thread sets and another reads.
final class PauseFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { get { lock.lock(); defer { lock.unlock() }; return value } set { lock.lock(); value = newValue; lock.unlock() } }
}

struct ShareRequest: Identifiable, Equatable {
    var id: String { folder.path }
    var folder: URL
    var title: String
    var lengthSeconds: Double?
    /// A frame of the recording for the modal's header (nil: the glyph).
    var image: NSImage?
    var kindSymbol = "play.rectangle"
    /// What opened it: the Share modal, or Save to cloud asking for a sign-in or WorkDrive it is missing.
    var intent: Intent = .share
    enum Intent: Equatable { case share, saveToCloud }
}

@MainActor
final class ShareController: ObservableObject {
    static let shared: ShareController = {
        let c = ShareController()
        loaded = c
        DispatchQueue.main.async { NotificationCenter.default.post(name: .shareControllerLoaded, object: nil) }
        return c
    }()
    /// Set once sharing has been touched; views that only show a job (the pill) wait for it, so launch never reads the Keychain.
    private(set) static var loaded: ShareController?

    /// Whether this Greenroom account has connected WorkDrive (hidden carrier of shared sessions).
    enum Connection: Equatable {
        case unknown
        /// The server has no Zoho client yet.
        case notSetUp
        case notConnected
        /// The browser is open on Zoho's consent page.
        case connecting
        case connected(ZohoRegion?)
    }

    struct Job: Equatable {
        var folderPath: String
        var title: String
        var progress: ShareProgress
        var updating: Bool
    }

    // WorkDrive connection
    @Published private(set) var connection: Connection = .unknown
    @Published var problem: ShareProblem?

    // Sharing
    @Published private(set) var records: [ShareRecord] = []
    @Published private(set) var job: Job?
    @Published private(set) var changedFolders: Set<String> = []
    @Published private(set) var shareProblems: [String: String] = [:]
    /// Sessions about to go up by themselves, or waiting to; `shareProblems` has why one waits.
    @Published private(set) var autoPending: Set<String> = []
    /// What the service says about each session this Mac shared (people and versions), by library session id.
    @Published private(set) var ownPackages: [String: CarrierPackageInfo] = [:]
    @Published private(set) var ownPeople: [String: [AccountRules.Person]] = [:]

    // Shared list
    @Published private(set) var rows: [SharedRow] = []
    @Published private(set) var isRefreshing = false
    @Published private(set) var listProblem: ShareProblem?
    @Published private(set) var lastRefresh: Date?
    @Published private(set) var downloadProgress: [String: Double] = [:]
    @Published private(set) var downloadFailures: [String: String] = [:]
    @Published private(set) var packageInfos: [String: CarrierPackageInfo] = [:]

    let carrier: CarrierClient
    /// The sharer's own WorkDrive (token from the service).
    let client: WorkDriveClient
    /// Sessions whose automatic upload is waiting (power, Wi-Fi, a recording): their card line is the reason, and clears when it starts.
    private var autoWaiting = Set<String>()
    private let store: ShareRecordStore
    private let receiver: ShareReceiver
    private var entries: [SharedEntry] = []
    private var received: [SharedRecord] = []
    private let receivedURL: URL
    private let pendingURL: URL
    private let rendersURL: URL
    /// `LibrarySyncRules.AutoUploadQueue`: sessions waiting to go up by themselves.
    private let autoQueueURL: URL
    /// Sends saved versions and renders straight into the owner's WorkDrive folder with this Mac's own WorkDrive token (W167 to W169).
    let direct: DirectEditor
    /// Why a session's saved versions are waiting, by session folder path ("Your versions will be sent when you connect WorkDrive.").
    @Published private(set) var directNotes: [String: String] = [:]
    /// The renders people sent to each session, and which one plays, by library session id.
    @Published private(set) var renderLists: [String: RenderList] = [:]
    private var control = TransferControl()
    private var jobTask: Task<Void, Never>?
    private var connectTask: Task<Void, Never>?
    private var downloadTasks: [String: (Task<Void, Never>, TransferControl)] = [:]
    private var openAfter: [String: Bool] = [:]
    private let awake = StayAwake(hold: .shareUpload, log: { CoordinatorController.sessionLog($0) },
                                  beginLine: "Keeping the Mac awake while uploading a shared session.",
                                  endLine: "The Mac may sleep again (the share upload ended).")
    private let pause = PauseFlag()
    private var recordingWatch: AnyCancellable?
    private var versionObserver: NSObjectProtocol?
    private var renderObserver: NSObjectProtocol?
    private var renderTasks: [String: (Task<Void, Never>, TransferControl)] = [:]
    private var finishedObserver: NSObjectProtocol?
    private var libraryWatch: AnyCancellable?
    /// The person's own Pause on the Activity row (the recording's pause is `pause`).
    private let userPause = PauseFlag()
    /// A library session a `greenroom://session?id=` link named before the Sessions page was up.
    var pendingLibraryOpen: String?
    /// "Share this section…" from the editor: the section to tick in the next Share modal (sections.md SC11); the modal clears it.
    @Published var sectionToTick: String?
    /// Section clips being made, by job id (sections.md SC18).
    var clipTasks: [String: (Task<Void, Never>, TransferControl)] = [:]
    /// A Share modal asked for from outside the Sessions page (the card after a recording); the page opens it.
    @Published var pendingRequest: ShareRequest?
    /// Why a `greenroom://session?id=` link did not open (signed out, another account, offline); the Sessions page shows it.
    @Published var linkNotice: SessionLinkRules.Notice?

    private init() {
        let carrier = CarrierClient(service: AccountStore.shared.service)
        self.carrier = carrier
        client = LiveWorkDriveClient(tokens: carrier)
        store = FileShareStore(url: FileShareStore.standardURL)
        receiver = ShareReceiver(source: carrier)
        let dir = FileShareStore.standardURL.deletingLastPathComponent()
        receivedURL = dir.appendingPathComponent("received.json")
        pendingURL = dir.appendingPathComponent("pending-versions.json")
        rendersURL = dir.appendingPathComponent("pending-renders.json")
        autoQueueURL = dir.appendingPathComponent("auto-uploads.json")
        direct = DirectEditor(client: client, service: carrier)
        records = store.load()
        received = Self.loadReceived(receivedURL)
    }

    // MARK: launch

    /// At launch: listen for saved versions, and carry on a share upload that was running when the app quit. Reads only the
    /// small records files, so a Mac that never shared does nothing.
    static func resumeIfNeeded() {
        let c = ShareController.shared
        c.installVersionRelay()
        c.installRenderRelay()
        c.installAutoSave()
        c.resumeAutoSaves()
        c.sweepSharedVideos()
        SharedVideoUpdater.shared.install()
        c.installReconcile()
        c.watchAccount()
        Task { @MainActor in await c.carryOnForAccount() }
    }

    /// Carries on what the signed-in account had waiting: at launch, and when it becomes known after a sign-in. Nothing goes while
    /// it is not known (AM2).
    private func carryOnForAccount() async {
        guard AccountStore.shared.isSignedIn, owner != nil else { return }
        await flushPendingVersions()
        // The service's copy is the truth: read it first, correct this Mac's records, and only then carry on what is still wanted.
        await LibraryClient.shared.refresh()
        reconcile()
        await resumeRenders()
        SharedVideoUpdater.shared.carryOn()
        let rows = LibraryClient.shared.loaded ? LibraryClient.shared.rows.map(AccountRules.info) : nil
        let open = records.filter { ShareReconcileRules.needsResume($0, rows: rows) && mayRun($0) }
        guard !open.isEmpty else { return }
        await refreshConnection()
        guard isConnected else { return }
        for r in open where record(for: r.folderPath) != nil { start(r, updating: r.lastUpdated != nil) }
    }

    // MARK: whose upload it is (account-safety.md AM2)

    private var owner: AccountRules.Owner? { AccountStore.shared.owner }

    /// Whether this record may go out now without a person pressing for it.
    private func mayRun(_ r: ShareRecord) -> Bool {
        AccountRules.mayRun(owner: r.ownerID, current: owner?.id, serverChecks: r.sessionID != nil)
    }

    /// A queued upload of this folder that belongs to another account: it is not written over.
    private func held(_ folderPath: String) -> ShareRecord? {
        records.first { $0.folderPath == folderPath && $0.jobOpen && !$0.stopped && AccountRules.waits(owner: $0.ownerID, current: owner?.id) }
    }

    /// Says on the session why a press did nothing: another account's upload is waiting there. True when so.
    private func refuseHeld(_ folderPath: String) -> Bool {
        guard let r = held(folderPath) else { return false }
        shareProblems[folderPath] = AccountRules.waitingLine(r.ownerEmail)
        return true
    }

    /// Auto-save waits of this launch whose account is not the signed-in one, by folder, and those the person removed.
    private var autoOwners: [String: AccountRules.Owner] = [:]
    private var autoRemoved = Set<String>()

    /// "Waiting for <email> to sign in": what this folder has queued for accounts that are not signed in. Nil when nothing.
    func waitingLine(forFolder path: String) -> String? {
        // Signed in but not yet known: nothing to say yet.
        if AccountStore.shared.isSignedIn, owner == nil { return nil }
        let current = owner?.id
        func other(_ id: String?) -> Bool { AccountRules.waits(owner: id, current: current) }
        let email: String?
        if let r = records.first(where: { $0.folderPath == path && $0.jobOpen && !$0.stopped && other($0.ownerID) }) { email = r.ownerEmail }
        else if let p = Self.loadPending(pendingURL).first(where: { $0.folder == path && other($0.ownerID) }) { email = p.ownerEmail }
        else if let j = Self.loadRenders(rendersURL).first(where: { $0.folder == path && other($0.ownerID) }) { email = j.ownerEmail }
        else if let o = SharedVideoUpdater.shared.waiting(folder: path, current: current) { email = o.ownerEmail }
        else if let a = autoOwners[path], other(a.id) { email = a.email }
        else { return nil }
        return AccountRules.waitingLine(email)
    }

    /// The waiting line's Remove: forgets what other accounts have queued for this folder on this Mac. Files of the session stay.
    func removeWaiting(folder path: String) {
        let current = owner?.id
        func other(_ id: String?) -> Bool { AccountRules.waits(owner: id, current: current) }
        if records.contains(where: { $0.folderPath == path && other($0.ownerID) }) { store.remove(folderPath: path); records = store.load() }
        for p in Self.loadPending(pendingURL) where p.folder == path && other(p.ownerID) { Self.removePending(p, at: pendingURL) }
        for j in Self.loadRenders(rendersURL) where j.folder == path && other(j.ownerID) { Self.removeRender(j, at: rendersURL) }
        SharedVideoUpdater.shared.removeWaiting(folder: path, current: current)
        if let a = autoOwners[path], other(a.id) { autoOwners[path] = nil; autoRemoved.insert(path) }
        shareProblems[path] = nil
        objectWillChange.send()
    }

    /// This Mac's records are a cache of the service's rows: whenever the library list arrives, they are corrected (a copy deleted
    /// on the web is forgotten here; "finished" is only believed while the service has a committed copy).
    private func installReconcile() {
        guard libraryWatch == nil else { return }
        libraryWatch = LibraryClient.shared.$rows.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async {
                self?.reconcile()
                // A grant that became active lets what waited go.
                Task { await self?.flushPendingVersions(); await self?.pollSectionClips() }
            }
        }
    }

    func reconcile() {
        guard AccountStore.shared.isSignedIn, LibraryClient.shared.loaded, let owner else { return }
        let rows = LibraryClient.shared.rows.map(AccountRules.info)
        for (old, new) in zip(records, ShareReconcileRules.adopted(records, rows: rows, account: owner)) where old != new { upsert(new) }
        let busy = Set(records.filter { r in
            let meta = SessionMetadata.load(in: URL(fileURLWithPath: r.folderPath))
            return JobCenter.shared.isActive(Self.jobID(r.folderPath)) || r.folderPath == job?.folderPath
                || LibrarySyncRules.ignoresDeletedShare(deletedLinkID: meta.deletedCloudLink?.id, recordID: r.sessionID)
                // Deleted in WorkDrive: nothing is forgotten, so one restored from its trash is as it was.
                || cloudGone(folder: r.folderPath)
                || ShareReconcileRules.leaves(r, rows: rows, account: owner.id)
        }.map(\.folderPath))
        let fixed = ShareReconcileRules.reconcile(records, rows: rows, skipping: busy)
        for (old, new) in zip(records, fixed) where old != new { upsert(new) }
    }

    // MARK: deleted in WorkDrive (Greenroom Rooms)

    /// The service knows this session's video was deleted in WorkDrive: nothing is written into its folder. Not while
    /// a new copy the person asked for is going. Always false in the everyday app.
    func cloudGone(folder path: String) -> Bool {
        guard RoomShareEditedOnly.roomsOn else { return false }
        let record = records.first { $0.folderPath == path }
        return RoomGoneRules.holds(rowGone: libraryRow(forFolder: path, rows: LibraryClient.shared.gridRows)?.cloud?.gone == true,
                                   newCopy: record?.newCopy, stopped: record?.stopped == true)
    }

    /// Versions, videos and section clips go straight into the package folder, past the upload: held while it is
    /// deleted, and while its new copy is not finished.
    func holdsDirectWrites(folder path: String) -> Bool {
        cloudGone(folder: path) || (RoomShareEditedOnly.roomsOn && records.contains { $0.folderPath == path && $0.newCopy == true && !$0.stopped })
    }

    /// "Upload again": the record lets go of the deleted copy, keeping the session and its people, so the next upload
    /// (`updateCloud`) sends everything into a new folder. False when that cannot be done now.
    func startNewCopy(folder path: String, title: String, length: Double?) -> Bool {
        guard cloudGone(folder: path), AccountStore.shared.isSignedIn, isConnected, let owner, !refuseHeld(path),
              job?.folderPath != path, !JobCenter.shared.isActive(Self.jobID(path)),
              let row = libraryRow(forFolder: path, rows: LibraryClient.shared.gridRows), row.mine else { return false }
        JobCenter.shared.remove(Self.jobID(path))
        var r = record(for: path)
            ?? ShareRecord(folderPath: path, title: title, recipients: [], role: .viewer, note: "", options: ShareOptions())
        r.sessionID = row.id
        if r.ownerID == nil { r.ownerID = owner.id; r.ownerEmail = owner.email }
        r.forgetCopy()
        // What was half way into the old folder starts over.
        for p in Self.loadPending(pendingURL) where p.folder == path { Self.updatePending(p.restarted(), at: pendingURL) }
        for j in Self.loadRenders(rendersURL) where j.folder == path { Self.updateRender(j.restarted(), at: rendersURL) }
        shareProblems[path] = nil
        lengths[path] = length
        upsert(r)
        return true
    }

    // MARK: WorkDrive connection

    var isConnected: Bool { if case .connected = connection { return true }; return false }

    var connectionKind: ShareConnectionKind {
        switch connection {
        case .unknown: return .unknown
        case .notSetUp: return .notSetUp
        case .notConnected: return .notConnected
        case .connecting: return .connecting
        case .connected: return .connected
        }
    }

    /// Signed in and WorkDrive connected, as the Share modal and Save to cloud read it.
    var readiness: ShareReadiness {
        ShareModalRules.readiness(signedIn: AccountStore.shared.isSignedIn, connection: connectionKind)
    }

    /// Asks the service whether this account has connected WorkDrive. Signed out of Greenroom reads as not connected.
    /// The last WorkDrive status the service gave (Mail state and the fixed sender included); nil until asked or signed out.
    @Published private(set) var carrierStatus: CarrierStatus?

    func refreshConnection() async {
        guard AccountStore.shared.isSignedIn else { connection = .unknown; carrierStatus = nil; return }
        do {
            let s = try await carrier.status()
            carrierStatus = s
            if !s.configured { connection = .notSetUp }
            else if s.connected {
                let was = isConnected
                connection = .connected(s.region)
                if problem?.needsSignIn == true { problem = nil }
                if !was { Task { await flushPendingVersions() }; resumeInterrupted() }
            }
            else if connection != .connecting { connection = .notConnected }
        } catch {
            let p = ShareProblemRules.map(error: error)
            if p == .signedOut { connection = .unknown } else if p != .noNetwork, !isConnected { problem = p }
        }
    }

    /// "Connect WorkDrive": opens Zoho's consent page in the browser (through the service) and waits for it to finish.
    /// "Allow Zoho Mail" under an invite or share: the connect page asking for the Mail permission too (WorkDrive's as well when not connected yet).
    func allowZohoMail() { connectWorkDrive(mail: true) }

    /// `mail`: also ask for the Mail permission. When WorkDrive is connected already the wait ends when the service says Mail is on or was
    /// refused, not when WorkDrive is connected (it is).
    func connectWorkDrive(mail: Bool = false) {
        guard connectTask == nil, AccountStore.shared.isSignedIn else { return }
        problem = nil
        if !isConnected { connection = .connecting }
        connectTask = Task { [weak self] in
            guard let self else { return }
            defer { connectTask = nil }
            do {
                let url = try await carrier.connectURL(mail: mail)
                NSWorkspace.shared.open(url)
            } catch {
                let p = ShareProblemRules.map(error: error)
                problem = p
                connection = p == .notSetUp ? .notSetUp : .notConnected
                return
            }
            // The page confirms in the browser; here the status is asked until it says connected (five minutes at most).
            let deadline = Date().addingTimeInterval(300)
            while !Task.isCancelled, Date() < deadline {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                if Task.isCancelled { return }
                if let s = try? await carrier.status(), s.connected, !mail || s.mailState == "on" || s.mailState == "blocked" {
                    connection = .connected(s.region)
                    carrierStatus = s
                    CoordinatorController.sessionLog("WorkDrive: connected (\(s.region?.rawValue ?? "?")).")
                    await flushPendingVersions()
                    await resumeRenders()
                    resumeInterrupted()
                    if mail { await resendFallbacks() }
                    return
                }
            }
            if !isConnected { connection = .notConnected }
        }
    }

    func cancelConnecting() {
        connectTask?.cancel(); connectTask = nil
        if connection == .connecting { connection = .notConnected }
    }

    func disconnectWorkDrive() async {
        cancelJob()
        do {
            try await carrier.disconnect()
            connection = .notConnected
            CoordinatorController.sessionLog("WorkDrive: disconnected.")
        } catch { problem = ShareProblemRules.map(error: error) }
    }

    /// An API call said the sign-in or the connection is over: show it where the person looks.
    func note(_ p: ShareProblem, askToast: String? = nil) {
        guard p.needsSignIn else { return }
        problem = p
        if let askToast {
            ToastController.show("WorkDrive needs you", detail: askToast, kind: .failure, action: { [weak self] in
                guard let self else { return }
                if AccountStore.shared.isSignedIn { self.connectWorkDrive() } else { AccountStore.shared.signIn() }
            })
        }
        if p == .notConnected || p == .reconnect { connection = .notConnected }
    }

    /// The Greenroom sign-out: nothing of the shared lists stays. Uploads stop and are kept for their owner (AM2).
    func accountSignedOut() {
        control.suspend()
        jobTask?.cancel()
        for (task, ctl) in renderTasks.values { ctl.suspend(); task.cancel() }
        // The service lists a clip as wanted again, so a stopped one is made again for its owner.
        for (task, ctl) in clipTasks.values { ctl.cancel(); task.cancel() }
        for (task, ctl) in downloadTasks.values { ctl.cancel(); task.cancel() }
        SharedVideoUpdater.shared.accountLeft()
        // Waiting and failed rows go; a running one ends itself.
        let uploads: Set<JobKind> = [.cloudUpload, .renderUpload, .versionUpload, .sectionClip]
        for item in JobCenter.shared.items where uploads.contains(item.kind) && (item.state == .queued || item.state == .failed) {
            JobCenter.shared.remove(item.id)
        }
        connectTask?.cancel(); connectTask = nil
        connection = .unknown; carrierStatus = nil; problem = nil
        shareProblems = [:]; directNotes = [:]; renderLists = [:]
        (client as? LiveWorkDriveClient)?.forgetAccount()
        Task { await carrier.forgetToken() }
        rows = []; entries = []; packageInfos = [:]; ownPackages = [:]; ownPeople = [:]
    }

    // MARK: sharing (sharer)

    func record(for folderPath: String) -> ShareRecord? {
        guard let record = records.first(where: { $0.folderPath == folderPath }),
              AccountRules.visible(owner: record.ownerID, current: owner?.id) else { return nil }
        let meta = SessionMetadata.load(in: URL(fileURLWithPath: folderPath))
        if LibrarySyncRules.ignoresDeletedShare(deletedLinkID: meta.deletedCloudLink?.id, recordID: record.sessionID) { return nil }
        return record
    }

    func share(_ request: ShareRequest, emails: [String], role: ShareRole, note: String, options: ShareOptions) {
        guard !refuseHeld(request.folder.path) else { return }
        var r = record(for: request.folder.path)
            ?? ShareRecord(folderPath: request.folder.path, title: request.title, recipients: [], role: role, note: note, options: options)
        for e in emails where !r.recipients.contains(where: { $0.caseInsensitiveCompare(e) == .orderedSame }) { r.recipients.append(e) }
        r.title = request.title; r.role = role; r.note = note; r.options = options
        lengths[r.folderPath] = request.lengthSeconds
        upsert(r)
        start(r, updating: r.lastUpdated != nil, asked: true)
    }

    /// The modal's Share: each person with their own Can view / Can edit (and, for Can view, a section limit; sections.md SC12).
    /// Uploads, then shares with the new people.
    func share(_ request: ShareRequest, people: [(email: String, role: ShareRole)], note: String, options: ShareOptions,
               scopes: [String: SharePersonScope] = [:]) {
        guard !refuseHeld(request.folder.path) else { return }
        var r = record(for: request.folder.path)
            ?? ShareRecord(folderPath: request.folder.path, title: request.title, recipients: [], role: .viewer, note: note, options: options)
        var roles = r.personRoles ?? [:]
        for p in people {
            if !r.recipients.contains(where: { $0.caseInsensitiveCompare(p.email) == .orderedSame }) { r.recipients.append(p.email) }
            roles[p.email.lowercased()] = p.role
        }
        r.personRoles = roles
        var limits = r.personScopes ?? [:]
        for p in people {
            let key = p.email.lowercased()
            if let scope = ShareScopeRules.effective(scopes[key], role: p.role) { limits[key] = scope } else { limits[key] = nil }
        }
        r.personScopes = limits.isEmpty ? nil : limits
        r.title = request.title; r.note = note; r.options = options
        lengths[r.folderPath] = request.lengthSeconds
        upsert(r)
        start(r, updating: r.lastUpdated != nil, asked: true)
    }

    /// Changes what a Can view person who already has the session sees (whole, or sections; SC14: the owner's). The share call replaces it.
    func setScope(_ scope: SharePersonScope?, for email: String, in record: ShareRecord) {
        guard let id = record.sessionID else { return }
        let role = ShareStatusRules.role(for: email, in: record)
        let limit = ShareScopeRules.effective(scope, role: role)
        Task {
            do {
                try await carrier.setScope(sessionID: id, email: email, role: role, scope: limit)
                var r = record
                var limits = r.personScopes ?? [:]
                limits[email.lowercased()] = limit
                r.personScopes = limits.isEmpty ? nil : limits
                store.save(r)
                records = store.load()
                await refreshOwn(r)
                await pollSectionClips()
            } catch {
                shareProblems[record.folderPath] = ShareProblemRules.map(error: error).message
            }
        }
    }

    /// Changes what someone who already has the session can do. UNVERIFIED: assumes the service's share call replaces a role.
    func setRole(_ role: ShareRole, for email: String, in record: ShareRecord) {
        guard let id = record.sessionID else { return }
        Task {
            do {
                try await carrier.share(sessionID: id, email: email, role: role)
                var r = record
                var roles = r.personRoles ?? [:]
                roles[email.lowercased()] = role
                r.personRoles = roles
                // A limit is for Can view only: Can edit drops it (sections.md SC12).
                if role == .editor, var limits = r.personScopes { limits[email.lowercased()] = nil; r.personScopes = limits.isEmpty ? nil : limits }
                store.save(r)
                records = store.load()
                await refreshOwn(r)
            } catch {
                shareProblems[record.folderPath] = ShareProblemRules.map(error: error).message
            }
        }
    }

    /// Share onward (Can edit on someone else's session): each address through the service, which checks the rule again.
    /// Returns nil, or a plain sentence for the first thing that failed.
    func shareOnward(sessionID: String, emails: [String], role: ShareRole, scope: SharePersonScope? = nil) async -> String? {
        var problem: String?
        for e in emails {
            do { try await carrier.share(sessionID: sessionID, email: e, role: role, scope: scope) }
            catch { problem = problem ?? ShareProblemRules.map(error: error).message }
        }
        return problem
    }

    private var lengths: [String: Double?] = [:]

    // MARK: connect when needed (docs/specs/connect-when-needed.md CM10 to CM20)

    /// Session folders whose upload or share stopped because the sign-in or WorkDrive ran out in the middle: they carry on by
    /// themselves when the person has signed in or connected again.
    private(set) var interrupted = Set<String>()
    /// Section clips that stopped for WorkDrive: made again when it is connected.
    var clipsWaiting: [(want: SectionClipRules.Want, sessionID: String, folder: String, owner: String?)] = []
    private var lastConnectionLook: Date?
    private var accountWatch: AnyCancellable?

    private func resumeInterrupted() {
        for path in interrupted {
            guard let r = record(for: path), mayRun(r) else { continue }
            interrupted.remove(path)
            start(r, updating: r.lastUpdated != nil)
        }
        let clips = clipsWaiting.filter { AccountRules.mayRun(owner: $0.owner, current: owner?.id) }
        clipsWaiting.removeAll { AccountRules.mayRun(owner: $0.owner, current: owner?.id) }
        for c in clips { startClip(c.want, sessionID: c.sessionID, folder: c.folder) }
    }

    private var ownerWatch: AnyCancellable?

    /// Looks at the sign-in again when it changes, so a sheet waiting for it carries on.
    func watchAccount() {
        guard accountWatch == nil else { return }
        ownerWatch = AccountStore.shared.$owner.map { $0?.id }.removeDuplicates().dropFirst().compactMap { $0 }.receive(on: DispatchQueue.main)
            .sink { [weak self] _ in Task { await self?.carryOnForAccount() } }
        accountWatch = AccountStore.shared.$state.map { if case .signedIn = $0 { return true }; return false }
            .removeDuplicates().dropFirst().receive(on: DispatchQueue.main)
            .sink { [weak self] signedIn in if signedIn { Task { await self?.refreshConnection() } } }
    }

    /// Settings and the Share sheet ask again every 30 s while visible and when the app comes to the front (CM19), so a change made on
    /// the web shows here. `activated`: the app just came to the front.
    func refreshConnectionIfDue(activated: Bool = false) async {
        guard ShareConnectRules.refreshDue(last: lastConnectionLook, now: Date(), activated: activated) else { return }
        lastConnectionLook = Date()
        await refreshConnection()
    }

    /// The invitations that left from Greenroom's address (or did not leave) go again from the sender's own, now that Zoho Mail is
    /// allowed (CM14). Quiet: what comes back updates the lines under the people.
    func resendFallbacks() async {
        for var r in records where AccountRules.visible(owner: r.ownerID, current: owner?.id) {
            guard let id = r.sessionID, let all = r.deliveries else { continue }
            // Only to people the service still lists; when it cannot say, nothing is sent.
            guard let listed = await LibraryClient.shared.people(id) else { continue }
            let todo = ShareConnectRules.fallbackResend(all, order: r.recipients.map { $0.lowercased() }, listed: Set(listed.map { $0.email.lowercased() }))
            guard !todo.isEmpty else { continue }
            var fresh = all
            for email in todo {
                let original = r.recipients.first { $0.lowercased() == email } ?? email
                let d = try? await carrier.shareReportingDelivery(sessionID: id, email: original, role: ShareStatusRules.role(for: original, in: r),
                                                                  scope: ShareStatusRules.scope(for: original, in: r), resend: true)
                if let d { fresh[email] = d }
            }
            r = store.load().first { $0.folderPath == r.folderPath } ?? r
            r.deliveries = fresh
            upsert(r)
        }
    }

    func update(_ record: ShareRecord) { start(record, updating: true, asked: true) }

    private func upsert(_ r: ShareRecord) {
        if let i = records.firstIndex(where: { $0.folderPath == r.folderPath }) { records[i] = r } else { records.append(r) }
        store.save(r)
    }

    static func jobID(_ folderPath: String) -> String { "cloud:\(folderPath)" }

    /// Greenroom Rooms only: a session folder that was moved or renamed takes its record (`RoomShareBackend.adopt`).
    /// Not while a copy of the old path is going. Everyday Greenroom never calls this.
    func moveRecord(from old: String, to folder: String) -> Bool {
        guard job?.folderPath != old, !JobCenter.shared.isActive(Self.jobID(old)),
              store.move(folderPath: old, to: folder) else { return false }
        // A failed row for the old path has nothing left to try again.
        JobCenter.shared.remove(Self.jobID(old))
        shareProblems[old] = nil
        records = store.load()
        return true
    }

    /// Asks for an upload: it joins the Activity centre, which starts it when no other upload runs (one big upload at a time).
    /// The record is marked open at once, so a queued upload survives a restart too (`resumeIfNeeded`).
    /// `asked`: a person pressed for it (only that gives an account a record from before stamps with no session, AM2).
    private func start(_ record: ShareRecord, updating: Bool, asked: Bool = false) {
        guard AccountStore.shared.isSignedIn else { problem = .signedOut; return }
        guard let owner else {
            if asked { shareProblems[record.folderPath] = "Still checking your account. Try again in a moment." }
            Task { await AccountStore.shared.refresh() }
            return
        }
        guard AccountRules.mayRun(owner: record.ownerID, current: owner.id, serverChecks: record.sessionID != nil, asked: asked) else { return }
        guard isConnected else { problem = connection == .notSetUp ? .notSetUp : .notConnected; return }
        guard !cloudGone(folder: record.folderPath) else {
            Self.uploadLog(record.folderPath, "not sent, its video was deleted from the cloud.")
            return
        }
        let folder = URL(fileURLWithPath: record.folderPath)
        // A session removed from this Mac (kept in the cloud) must never be "updated": an empty folder would read as every file deleted.
        guard FileManager.default.fileExists(atPath: folder.path) else {
            shareProblems[record.folderPath] = "This session is not on this Mac. Download it first."
            return
        }
        // Nothing recorded: there is no cloud copy to make (the session itself lives in the library without one).
        guard !Self.videoSizes(in: folder).isEmpty else {
            shareProblems[record.folderPath] = ShareModalRules.noRecordingLine
            return
        }
        let id = Self.jobID(record.folderPath)
        guard !JobCenter.shared.isActive(id) else { return }
        shareProblems[record.folderPath] = nil
        var open = record
        open.jobOpen = true; open.stopped = false; open.lastProblem = nil
        // One with a session is stamped once the service has accepted it (`finished`); one without belongs to whoever pressed.
        if open.ownerID == nil, open.sessionID == nil { open.ownerID = owner.id; open.ownerEmail = owner.email }
        upsert(open)
        let path = record.folderPath
        var item = JobItem(id: id, kind: .cloudUpload, title: record.title, state: .queued)
        item.sessionPath = path
        var controls = JobCenter.Controls()
        controls.pause = { [weak self] in self?.userPause.isSet = true }
        controls.resume = { [weak self] in self?.userPause.isSet = false }
        controls.cancel = { [weak self] in self?.cancelUpload(folder: path) }
        controls.retry = { [weak self] in
            guard let self, let r = self.record(for: path) else { return }
            self.start(r, updating: updating, asked: true)
        }
        controls.start = { [weak self] in
            guard let self else { return }
            self.begin(self.record(for: path) ?? open, updating: updating)
        }
        JobCenter.shared.add(item, controls: controls)
    }

    /// Cancel from the Activity row: a running upload stops; one still waiting is taken off the queue.
    private func cancelUpload(folder path: String) {
        if job?.folderPath == path { cancelJob(); return }
        guard var r = record(for: path) else { return }
        r.jobOpen = false; r.stopped = true
        guard r.lastUpdated == nil, let id = r.sessionID else { upsert(r); return }
        // A first upload that never ran: the service forgets the session too.
        upsert(r)
        let service = carrier
        Task { @MainActor in
            let removed = (try? await service.cancelUpload(sessionID: id)) ?? false
            if removed { store.remove(folderPath: path); records = store.load() }
            await LibraryClient.shared.refresh()
        }
    }

    /// The queue let this upload go: it is the only one running.
    private func begin(_ record: ShareRecord, updating: Bool) {
        // The account may have changed while this waited in the queue.
        guard AccountRules.mayRun(owner: record.ownerID, current: owner?.id, serverChecks: record.sessionID != nil) else {
            JobCenter.shared.remove(Self.jobID(record.folderPath)); return
        }
        guard job == nil else { return }
        // Deleted in WorkDrive while this waited.
        guard !cloudGone(folder: record.folderPath) else { JobCenter.shared.remove(Self.jobID(record.folderPath)); return }
        // Trashed, moved or unplugged while this waited: the cloud copy is left as it is.
        guard ShareEngine.hasFolder(record.folderPath) else {
            shareProblems[record.folderPath] = ShareEngine.folderGoneLine
            Self.uploadLog(record.folderPath, "failed. \(ShareEngine.folderGoneLine)")
            JobCenter.shared.fail(Self.jobID(record.folderPath), reason: ShareEngine.folderGoneLine)
            return
        }
        let folder = URL(fileURLWithPath: record.folderPath)
        let ctl = TransferControl()
        control = ctl
        job = Job(folderPath: record.folderPath, title: record.title,
                  progress: ShareProgress(doneBytes: 0, totalBytes: 0, currentName: ""), updating: updating)
        awake.begin()
        Self.uploadLog(record.folderPath, updating ? "updating the cloud copy." : "uploading.")
        watchRecording()
        let length = lengths[record.folderPath] ?? nil
        let identity = ShareIdentity(name: AccountStore.shared.profile?.name ?? "", zuid: "",
                                     greenroomVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
        let flag = pause
        let mine = userPause
        let jobID = Self.jobID(record.folderPath)
        let engine = ShareEngine(client: client, service: carrier, store: store)
        jobTask = Task { [weak self] in
            var scan = await Task.detached(priority: .utility) { ShareScanner.scan(folder: folder, options: record.options) }.value
            scan.lengthSeconds = length
            // Only the edited video goes: its length, not the recording's (and there is none on a carried-on upload).
            if scan.editedOnly, let file = scan.files.first(where: { $0.path.hasPrefix("shared edit/") }),
               case .file(let url)? = scan.sources[file.path],
               let seconds = try? await AVURLAsset(url: url).load(.duration).seconds, seconds.isFinite, seconds > 0 {
                scan.lengthSeconds = seconds
            }
            // A picture of the session goes in the package (a frame 10% in, about 640 px wide): the web lists show it.
            if let video = CloudCommitRules.mainVideo(in: scan.files), case .file(let url)? = scan.sources[video.path],
               !scan.files.contains(where: { $0.path == CloudCommitRules.posterName }), let jpeg = await SessionThumbnails.posterJPEG(for: url) {
                scan.addPoster(jpeg)
            }
            do {
                let done = try await engine.run(record: record, scan: scan, identity: identity, control: ctl,
                                                shouldPause: { flag.isSet || mine.isSet },
                                                progress: { p in Task { @MainActor in self?.setProgress(p) } })
                self?.finished(done, updating: updating)
            } catch is CancellationError {
                Self.uploadLog(record.folderPath, ctl.isSuspended ? "stopped, the account signed out. It goes on when they sign in."
                    : "canceled at \(Int((self?.job?.progress.fraction ?? 0) * 100))% (Cancel was pressed, or WorkDrive was disconnected).")
                self?.ended(folder: record.folderPath, message: nil)
                JobCenter.shared.remove(jobID)
                await LibraryClient.shared.refresh()   // the service forgot a canceled first upload: the list agrees
            } catch {
                let p = ShareProblemRules.map(error: error)
                Self.uploadLog(record.folderPath, "failed. \(p.message)")
                self?.note(p)
                if ShareConnectRules.interruptedByConnection(p) { self?.interrupted.insert(record.folderPath) }
                self?.ended(folder: record.folderPath, message: p.message)
                JobCenter.shared.fail(jobID, reason: p.message, network: p == .noNetwork)
            }
        }
    }

    private func setProgress(_ p: ShareProgress) {
        guard var j = job else { return }
        if abs(p.fraction - j.progress.fraction) < 0.002, p.paused == j.progress.paused, p.currentName == j.progress.currentName { return }
        j.progress = p
        job = j
        let userPaused = userPause.isSet
        let state: JobState? = p.paused ? .paused : (userPaused ? nil : .running)
        let detail: String??
        if p.paused { detail = .some(userPaused ? "Paused \u{B7} \(JobTextRules.percent(p.fraction))" : "Waiting for the recording to finish") }
        else { detail = userPaused ? nil : .some(nil) }
        JobCenter.shared.update(Self.jobID(j.folderPath), progress: p.fraction, bytesDone: p.doneBytes, bytesTotal: p.totalBytes,
                                state: state, detail: detail)
    }

    private func finished(_ record: ShareRecord, updating: Bool) {
        Self.uploadLog(record.folderPath, "done.")
        let folder = URL(fileURLWithPath: record.folderPath)
        var meta = SessionMetadata.load(in: folder)
        if meta.deletedFromCloud == true, let id = record.sessionID,
           !LibrarySyncRules.ignoresDeletedShare(deletedLinkID: meta.deletedCloudLink?.id, recordID: id) {
            meta.library = LibraryLink(id: id, key: CarrierRules.packageKey(folderName: folder.lastPathComponent), rev: nil)
            meta.deletedCloudLink = nil; meta.deletedFromCloud = nil; meta.localOnly = nil
            meta.save(in: folder)
        }
        // A record that is gone from the store was stopped while the job ran: it stays gone. Otherwise its people win.
        if let latest = store.load().first(where: { $0.folderPath == record.folderPath }) {
            var merged = record
            merged.takePeople(from: latest)
            if merged.ownerID == nil, let owner { merged.ownerID = owner.id; merged.ownerEmail = owner.email }
            upsert(merged)
        }
        changedFolders.remove(record.folderPath)
        if let id = record.sessionID { LibraryClient.shared.noteCopied(id: id) }
        Task {
            await refreshOwn(record); await LibraryClient.shared.refresh(); await pollSectionClips()
            if RoomShareEditedOnly.roomsOn { await flushPendingVersions(); await resumeRenders() }
            // SV2: versions saved before the session was in the cloud get their video now.
            if !updating { SharedVideoUpdater.shared.cloudCopyBecameReady(folder: record.folderPath) }
            // SV13: a recording that shows chat or reactions gets them in the video people see.
            SharedVideoUpdater.shared.recordingsMayNeedVideo(folder: record.folderPath)
        }
        ended(folder: record.folderPath, message: nil)
        var note: String?
        if !record.recipients.isEmpty {
            let who = record.recipients.count == 1 ? record.recipients[0] : ShareAgoRules.people(record.recipients.count)
            note = "Ready for \(who) in Greenroom."
        }
        JobCenter.shared.finish(Self.jobID(record.folderPath), note: note)
    }

    private func ended(folder: String, message: String?) {
        job = nil
        awake.end()
        recordingWatch = nil
        pause.isSet = false
        userPause.isSet = false
        records = store.load()
        if let message { shareProblems[folder] = message }
    }

    private func watchRecording() {
        guard let c = CoordinatorController.shared else { return }
        pause.isSet = c.isRecording
        recordingWatch = c.$isRecording.sink { [pause] in pause.isSet = $0 }
    }

    var isPausedForRecording: Bool { job?.progress.paused == true }

    func cancelJob() {
        control.cancel()
        jobTask?.cancel()
    }

    /// Ends the sharing. `deleteCopy` also removes the copy in the sharer's WorkDrive. The session on this Mac stays.
    func stopSharing(_ record: ShareRecord, deleteCopy: Bool) {
        Task {
            do {
                try await ShareEngine(client: client, service: carrier, store: store).stopSharing(record, deleteCopy: deleteCopy)
                records = store.load()
                changedFolders.remove(record.folderPath)
                if let id = record.sessionID { ownPackages[id] = nil; ownPeople[id] = nil }
            } catch {
                let p = ShareProblemRules.map(error: error)
                note(p)
                shareProblems[record.folderPath] = p.message
            }
        }
    }

    /// The service's view of one shared session: its versions and who has it. Quiet when it cannot be read.
    func refreshOwn(_ record: ShareRecord) async {
        guard let id = record.sessionID, AccountStore.shared.isSignedIn else { return }
        if let info = try? await carrier.packageInfo(sessionID: id) {
            ownPackages[id] = info
            if info.ready { queueUnsentVersions(folder: record.folderPath, sessionID: id, cloudNames: info.versions.map(\.name)) }
        }
        await correctMode(record, sessionID: id)
        if let people = await LibraryClient.shared.people(id) { ownPeople[id] = people }
    }

    /// Versions this folder has and the service does not list join the queue (`VersionRows.unsent`): the others only see what is registered.
    private func queueUnsentVersions(folder: String, sessionID: String, cloudNames: [String]) {
        let root = URL(fileURLWithPath: folder)
        let dirs = ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).filter { $0.hasSuffix(".versions") }.sorted()
        var pending = Self.loadPending(pendingURL)
        let before = pending.count
        for dir in dirs {
            let files = (try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(dir).path)) ?? []
            for name in VersionRows.unsent(files: files, cloudNames: cloudNames) {
                let path = dir + "/" + name
                if !pending.contains(where: { $0.folder == folder && $0.path == path }) {
                    var job = DirectVersionJob(sessionID: sessionID, folder: folder, path: path)
                    job.ownerID = owner?.id; job.ownerEmail = owner?.email
                    pending.append(job)
                }
            }
        }
        guard pending.count > before else { return }
        Self.savePending(pending, to: pendingURL)
        Task { await flushPendingVersions() }
    }

    /// A row the service labelled by guessing ("Recording" for a Stage saved to the cloud by an earlier version) is told what the folder is.
    private func correctMode(_ record: ShareRecord, sessionID: String) async {
        guard let mode = ShareEngine.folderMode(record.folderPath), !modesChecked.contains(sessionID),
              let row = LibraryClient.shared.rows.first(where: { $0.id == sessionID }), row.mine, let said = row.mode else { return }
        modesChecked.insert(sessionID)
        guard said.rawValue != mode else { return }
        let key = CarrierRules.packageKey(folderName: (record.folderPath as NSString).lastPathComponent)
        _ = try? await carrier.createPackage(key: key, title: row.title, lengthSeconds: nil, sessionID: sessionID, started: nil, mode: mode)
        await LibraryClient.shared.refresh()
    }

    /// Takes a person off a shared session (the host only; the service refuses anyone else).
    func removePerson(_ email: String, from record: ShareRecord) {
        guard let id = record.sessionID else { return }
        Task {
            do {
                try await carrier.unshare(sessionID: id, email: email)
                var r = record
                r.recipients.removeAll { $0.caseInsensitiveCompare(email) == .orderedSame }
                r.sharedWith.removeAll { $0.caseInsensitiveCompare(email) == .orderedSame }
                store.save(r)
                records = store.load()
                await refreshOwn(r)
            } catch {
                shareProblems[record.folderPath] = ShareProblemRules.map(error: error).message
            }
        }
    }

    /// Whether the session changed since the last upload (the "Update share" button). Hashes on a background thread.
    func refreshChangeState(folderPath: String) {
        guard let r = record(for: folderPath), job == nil, FileManager.default.fileExists(atPath: folderPath) else { return }
        Task {
            let plan = await Task.detached(priority: .utility) { () -> SharePlan in
                let scan = ShareScanner.scan(folder: URL(fileURLWithPath: folderPath), options: r.options)
                return ShareDiffRules.plan(uploaded: r.uploaded.filter { $0.path != ShareManifest.fileName }, current: scan.files)
            }.value
            if ShareStatusRules.canUpdate(plan) { changedFolders.insert(folderPath) } else { changedFolders.remove(folderPath) }
        }
    }

    // MARK: the cloud (a session kept without sharing it)

    /// What this account allows right now, for `CloudRules.actions`.
    var cloudContext: CloudContext {
        CloudContext(signedIn: AccountStore.shared.isSignedIn, connected: isConnected, notSetUp: connection == .notSetUp, busy: job != nil)
    }

    /// The library's row for a folder on this Mac (this Mac's own record first, then the folder's key), nil when none.
    func libraryRow(forFolder path: String, rows: [AccountRules.Row]) -> AccountRules.Row? {
        if SessionMetadata.load(in: URL(fileURLWithPath: path)).deletedFromCloud == true { return nil }
        // The id the folder stores (its session.json `library`) is the join; the guesses below are for folders that have none (one-truth Phase A).
        if let linked = SessionLibraryRules.row(for: SessionMetadata.load(in: URL(fileURLWithPath: path)).library, in: rows) { return linked }
        let infos = rows.map(AccountRules.info)
        let id = CloudMerge.row(forFolder: (path as NSString).lastPathComponent, recordSessionID: record(for: path)?.sessionID,
                                receivedSessionID: receivedRecord(forFolder: path)?.sessionID, in: infos)?.id
        return rows.first { $0.id == id }
    }

    /// Where a session folder on this Mac is kept, for its card and its page.
    func cloudStatus(forFolder path: String, rows: [AccountRules.Row], localVersions: Int = 0) -> CloudStatus {
        let removed = SessionMetadata.load(in: URL(fileURLWithPath: path)).deletedFromCloud == true
        let rec = removed ? nil : record(for: path)
        let row = libraryRow(forFolder: path, rows: rows)
        return CloudMerge.status(row: row.map(AccountRules.info), uploading: uploadFraction(for: path),
                                 problem: shareProblems[path] ?? rec?.lastProblem, changedSinceUpload: changedFolders.contains(path),
                                 localVersions: localVersions, published: rec?.sessionID != nil && rec?.lastUpdated != nil,
                                 shared: !removed && receivedRecord(forFolder: path) != nil, sharedCanEdit: !removed && (receivedRecord(forFolder: path)?.canEdit ?? false),
                                 libraryAnswered: LibraryClient.shared.loaded && LibraryClient.shared.listProblem == nil)
    }

    /// "Save to cloud": the same upload as sharing (the sharer's own WorkDrive, resumable, one file at a time, the pill shows
    /// progress), with nobody added. The library session is made at once, so the web shows it as soon as it is published.
    func saveToCloud(_ request: ShareRequest, asked: Bool = true) {
        guard AccountStore.shared.isSignedIn else { problem = .signedOut; return }
        guard !refuseHeld(request.folder.path) else { return }
        var r = record(for: request.folder.path)
            ?? ShareRecord(folderPath: request.folder.path, title: request.title, recipients: [], role: .viewer, note: "", options: ShareOptions())
        r.title = request.title
        lengths[r.folderPath] = request.lengthSeconds
        upsert(r)
        start(r, updating: r.lastUpdated != nil, asked: asked)
    }

    /// "Update the cloud copy" for a cloud-only or shared record.
    func updateCloud(folderPath: String) {
        guard let r = record(for: folderPath) else { return }
        start(r, updating: r.newCopy != true, asked: true)
    }

    /// 0...1 while this session's upload runs, else nil.
    func uploadFraction(for folderPath: String) -> Double? {
        guard job?.folderPath == folderPath else { return nil }
        return job?.progress.fraction ?? 0
    }

    /// The setting "Save new sessions to the cloud automatically" (on unless turned off).
    var autoSaveEnabled: Bool { LibrarySyncRules.autoUploadOn(stored: UserDefaults.standard.object(forKey: CloudRules.autoSaveKey) as? Bool) }

    private func installAutoSave() {
        guard finishedObserver == nil else { return }
        finishedObserver = NotificationCenter.default.addObserver(forName: .sessionFolderFinished, object: nil, queue: .main) { [weak self] n in
            guard let folder = n.object as? URL else { return }
            MainActor.assumeIsolated { self?.autoSave(folder) }
        }
    }

    // MARK: The waiting list on disk

    private func changeAutoQueue(_ change: (inout LibrarySyncRules.AutoUploadQueue) -> Void) {
        let old = (try? Data(contentsOf: autoQueueURL)).flatMap { try? JSONDecoder().decode(LibrarySyncRules.AutoUploadQueue.self, from: $0) }
            ?? .init()
        var queue = old
        change(&queue)
        guard queue != old, let data = try? JSONEncoder().encode(queue) else { return }
        try? data.write(to: autoQueueURL, options: .atomic)
    }

    /// At launch: what was still waiting when Greenroom quit goes on waiting, for the account it belongs to.
    private func resumeAutoSaves() {
        var waiting: [LibrarySyncRules.AutoUploadQueue.Item] = []
        changeAutoQueue { waiting = $0.items }
        for item in waiting {
            let owner = item.ownerID.map { AccountRules.Owner(id: $0, email: item.ownerEmail ?? "") }
            autoSave(URL(fileURLWithPath: item.folder), resumedFor: owner, resumed: true)
        }
    }

    private static func uploadLog(_ folder: String, _ what: String) {
        CoordinatorController.sessionLog("Cloud upload, \(URL(fileURLWithPath: folder).lastPathComponent): \(what)")
    }

    /// A session just ended: when the setting is on and the account is ready, it goes up on its own (`LibrarySyncRules.autoUpload`): never while a
    /// recording runs, only on Wi-Fi and with power or enough battery (else it waits and asks again each minute, also after a quit), after a look
    /// at WorkDrive's free space. A few seconds first, so the recorder has closed its files. Progress is the Activity centre's, like any upload.
    private func autoSave(_ folder: URL, resumedFor known: AccountRules.Owner? = nil, resumed: Bool = false) {
        let path = folder.path
        guard autoSaveEnabled, resumed || AccountStore.shared.isSignedIn, SessionMetadata.load(in: folder).deletedFromCloud != true else {
            if resumed { changeAutoQueue { $0.remove(path) } }
            // Signed out, on a Mac that was signed in: it used to stay here without a word.
            if autoSaveEnabled, !resumed, !AccountStore.shared.isSignedIn, AccountStore.shared.lastOwner != nil, !Self.videoSizes(in: folder).isEmpty {
                Self.uploadLog(path, "not uploaded, signed out of Greenroom.")
                ToastController.show(AccountRules.notUploadedTitle, detail: AccountRules.notUploadedDetail, kind: .failure, dismissAfter: nil)
            }
            return
        }
        // Whose session this is, taken now: it goes up for this account only (AM2).
        var wanted = known ?? (resumed ? nil : owner)
        let signOuts = AccountStore.shared.signOuts
        autoRemoved.remove(path)
        changeAutoQueue { $0.put(.init(folder: path, ownerID: wanted?.id, ownerEmail: wanted?.email)) }
        autoPending.insert(path)
        Task { @MainActor in
            defer { autoPending.remove(path) }
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            await refreshConnection()
            var keepForNextLaunch = false
            var said = ""
            @MainActor func say(_ what: String) { if said != what { said = what; Self.uploadLog(path, what) } }
            defer {
                autoOwners[path] = nil
                if autoWaiting.remove(path) != nil { shareProblems[path] = nil }
                if !keepForNextLaunch { changeAutoQueue { $0.remove(path) } }
            }
            while FileManager.default.fileExists(atPath: path), !autoRemoved.contains(path) {
                // Not known when the session ended: the first one known is it, unless somebody signed out in between.
                if wanted == nil {
                    guard AccountStore.shared.signOuts == signOuts else { return }
                    wanted = owner
                    if let wanted { changeAutoQueue { $0.put(.init(folder: path, ownerID: wanted.id, ownerEmail: wanted.email)) } }
                }
                guard let wanted, wanted.id == owner?.id else {
                    if let wanted {
                        autoOwners[path] = wanted; autoWaiting.insert(path); shareProblems[path] = AccountRules.waitingLine(wanted.email)
                    }
                    say("waiting for its account to sign in.")
                    try? await Task.sleep(nanoseconds: 60_000_000_000)
                    continue
                }
                autoOwners[path] = nil
                let files = Self.videoSizes(in: folder)
                let onWiFi = await AutoUploadConditions.onWiFi()
                let free = await freeWorkDriveBytes()
                let input = LibrarySyncRules.AutoUploadInput(
                    setting: autoSaveEnabled, signedIn: AccountStore.shared.isSignedIn, connected: cloudContext.connected && cloudContext.signedIn,
                    isOwnSession: true, alreadyInCloud: record(for: path)?.lastUpdated != nil, hasRecording: !files.isEmpty,
                    recording: CoordinatorController.shared?.isRecording == true,
                    onPower: AutoUploadConditions.onPower, batteryPercent: AutoUploadConditions.batteryPercent, onWiFi: onWiFi,
                    freeBytes: free, neededBytes: LibrarySyncRules.neededBytes(fileSizes: files))
                switch LibrarySyncRules.autoUpload(input) {
                case .never:
                    keepForNextLaunch = LibrarySyncRules.neverForNow(input)
                    if keepForNextLaunch { say("not now, WorkDrive is not connected. Tried again when Greenroom next opens.") }
                    return
                case .stop(let line):
                    autoWaiting.remove(path); shareProblems[path] = line
                    say("stopped, \(line)")
                    ToastController.show(line, detail: "The session stays on this Mac.", kind: .failure)
                    return
                case .wait(let why):
                    shareProblems[path] = why; autoWaiting.insert(path)
                    say(why + ".")
                    try? await Task.sleep(nanoseconds: 60_000_000_000)
                case .start:
                    shareProblems[path] = nil; autoWaiting.remove(path)
                    let title = SessionMetadata.load(in: folder).title ?? folder.lastPathComponent
                    let length = await Self.length(of: folder)
                    say("starting by itself.")
                    saveToCloud(ShareRequest(folder: folder, title: title, lengthSeconds: length), asked: true)
                    return
                }
            }
        }
    }

    /// Free bytes in this person's WorkDrive. The live client does not read it yet (the field is unverified), so this is nil there and a full
    /// WorkDrive is still caught by the upload's own refusal (`ShareProblem.storageFull`).
    private func freeWorkDriveBytes() async -> Int64? { try? await client.freeBytes() }

    static func videoSizes(in folder: URL) -> [Int64] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.filter { ["mov", "mp4", "m4v"].contains($0.pathExtension.lowercased()) }
            .compactMap { (try? $0.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init) }
    }

    /// The longest video in a session folder, in seconds (nil when none can be read).
    static func length(of folder: URL) async -> Double? {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var best: Double?
        for f in files where ["mov", "mp4", "m4v"].contains(f.pathExtension.lowercased()) {
            if let d = try? await AVURLAsset(url: f).load(.duration).seconds, d.isFinite, d > (best ?? 0) { best = d }
        }
        return best
    }

    /// "Stop sharing" that keeps the session in the cloud: everyone else loses access, the cloud copy stays.
    func stopSharingKeepCloud(_ record: ShareRecord) {
        guard let id = record.sessionID else { return }
        Task {
            do {
                var emails = Set(record.sharedWith.map { $0.lowercased() })
                for p in await LibraryClient.shared.people(id) ?? [] where !p.isOwner { emails.insert(p.email.lowercased()) }
                for e in emails { try await carrier.unshare(sessionID: id, email: e) }
                var r = record
                r.recipients = []; r.sharedWith = []
                store.save(r)
                records = store.load()
                ownPeople[id] = nil
                await refreshOwn(r)
                await LibraryClient.shared.refresh()
            } catch {
                let p = ShareProblemRules.map(error: error)
                note(p)
                shareProblems[record.folderPath] = p.message
            }
        }
    }

    /// The same stop for a delete that waits on it: throws unless everyone, those added on the web included, is off.
    func endSharing(_ record: ShareRecord) async throws {
        if let id = record.sessionID {
            guard let people = await LibraryClient.shared.people(id) else {
                throw ShareProblem.other("Who can watch could not be read. Check your connection.")
            }
            var emails = Set(record.sharedWith.map { $0.lowercased() })
            for p in people where !p.isOwner { emails.insert(p.email.lowercased()) }
            for e in emails { try await carrier.unshare(sessionID: id, email: e) }
            ownPeople[id] = nil
        }
        var r = record
        r.recipients = []; r.sharedWith = []
        store.save(r)
        records = store.load()
        await refreshOwn(r)
        await LibraryClient.shared.refresh()
    }

    /// The next upload names the copy as the session is now called.
    func retitle(folder: String, to title: String) {
        guard var r = record(for: folder) else { return }
        r.title = title
        store.save(r)
        records = store.load()
    }

    /// Stops sharing and deletes the cloud copy (through the service, with the owner's own WorkDrive token). The session stays in the list.
    /// The session on this Mac is never touched.
    func deleteEverywhere(sessionID: String, folderPath: String?) {
        Task {
            do {
                try await carrier.removePackage(sessionID: sessionID, deleteCopy: true)
                if let folderPath { store.remove(folderPath: folderPath); changedFolders.remove(folderPath); shareProblems[folderPath] = nil }
                records = store.load()
                ownPackages[sessionID] = nil; ownPeople[sessionID] = nil; packageInfos[sessionID] = nil
                await LibraryClient.shared.refresh()
                NotificationCenter.default.post(name: .sharedSessionsChanged, object: nil)
            } catch {
                let p = ShareProblemRules.map(error: error)
                note(p)
                if let folderPath { shareProblems[folderPath] = p.message } else { problem = p }
            }
        }
    }

    /// "Remove from this Mac": the folder goes to the Trash (never unlinked); the cloud copy stays. The caller has checked
    /// `CloudRules.actions` (the cloud copy is whole).
    func removeFromThisMac(folder: URL, deleting: Bool = false) {
        // Deleting is meant to lose it; only "remove here, keep it in the cloud" promises it can come back.
        if !deleting && RoomShareEditedOnly.applies(to: folder.path) {
            shareProblems[folder.path] = "The cloud copy holds only the edited video. Removing this one here would lose the recording."
            return
        }
        do {
            try FileManager.default.trashItem(at: folder, resultingItemURL: nil)
        } catch {
            shareProblems[folder.path] = "That could not be moved to the Trash."
            return
        }
        if var r = received.first(where: { $0.localFolder == folder.path }) { r.downloadedUpdated = nil; setReceived(r) }
        rebuildRows()
        NotificationCenter.default.post(name: .sharedSessionsChanged, object: nil)
    }

    /// The receiver's record for a folder on this Mac, when that folder was downloaded from a share.
    func receivedRecord(forFolder path: String) -> SharedRecord? { received.first { $0.localFolder == path && $0.downloadedUpdated != nil } }

    /// Sessions shared with you that were downloaded, by id: the folder each went to.
    var downloadedShares: [String: String] {
        received.reduce(into: [:]) { if $1.downloadedUpdated != nil { $0[$1.sessionID] = $1.localFolder } }
    }

    /// Downloads one library row that is shared with you. Nil once it has started, else why it did not.
    func downloadShared(_ row: AccountRules.Row) async -> String? {
        do {
            guard let info = try await carrier.packageInfo(sessionID: row.id), info.ready else {
                return "It is not ready to download yet. Ask whoever shared it."
            }
            let entry = SharedEntry(sessionID: row.id, title: info.title.isEmpty ? row.title : info.title,
                                    fromName: info.ownerName.isEmpty ? row.ownerName : info.ownerName,
                                    sharedAt: info.updated,
                                    updated: info.updated.map { String(Int64($0.timeIntervalSince1970 * 1000)) } ?? "",
                                    lengthSeconds: info.lengthSeconds, sizeBytes: info.size,
                                    canEdit: row.canEdit || info.canEdit)
            packageInfos[row.id] = info
            download(SharedRow(entry: entry, state: .notDownloaded, localFolder: nil))
            return nil
        } catch {
            let problem = ShareProblemRules.map(error: error)
            note(problem)
            return problem.message
        }
    }

    /// Library sessions the person hid from the Shared list.
    var hiddenSessionIDs: Set<String> { Set(received.filter(\.hidden).map(\.sessionID)) }

    /// "Download" of the owner's own cloud-only session: into the Sessions folder under its own name, then an ordinary local
    /// session that already knows its cloud copy (nothing is uploaded again).
    func downloadOwn(sessionID: String, title: String, cloud: CloudInfo, thenEditor: Bool = false) {
        guard downloadTasks[sessionID] == nil else { return }
        let name = cloud.key.isEmpty ? ShareDownloadRules.folderName(title: title, from: "", taken: []) : cloud.key
        let folder = SessionFolders.recordingsDirectory.appendingPathComponent(name, isDirectory: true)
        downloadFailures[sessionID] = nil
        downloadProgress[sessionID] = 0
        if thenEditor { openAfter[sessionID] = true }
        registerDownload(sessionID, title: title, folder: folder,
                         retry: { [weak self] in self?.downloadOwn(sessionID: sessionID, title: title, cloud: cloud, thenEditor: thenEditor) })
        let ctl = TransferControl()
        let rx = receiver
        let updated = cloud.updated.map { String(Int64($0.timeIntervalSince1970 * 1000)) } ?? ""
        let task = Task { [weak self] in
            do {
                let manifest = try await rx.download(sessionID: sessionID, updated: updated, into: folder, control: ctl) { f in
                    Task { @MainActor in self?.setDownloadProgress(sessionID, f) }
                }
                await self?.ownDownloadDone(sessionID, title: title, cloud: cloud, folder: folder, manifest: manifest)
            } catch is CancellationError {
                self?.downloadEnded(sessionID, failure: nil)
            } catch {
                let p = ShareProblemRules.map(error: error)
                self?.note(p)
                self?.downloadEnded(sessionID, failure: p.message)
            }
        }
        downloadTasks[sessionID] = (task, ctl)
    }

    private func ownDownloadDone(_ id: String, title: String, cloud: CloudInfo, folder: URL, manifest: ShareManifest) async {
        var r = record(for: folder.path) ?? ShareRecord(folderPath: folder.path, title: title, recipients: [], role: .viewer, note: "", options: ShareOptions())
        r.sessionID = id
        r.remoteFolderID = cloud.folderID.isEmpty ? nil : cloud.folderID
        r.uploaded = manifest.files
        r.created = manifest.created
        r.lastUpdated = Date()
        if r.ownerID == nil, let owner { r.ownerID = owner.id; r.ownerEmail = owner.email }
        if held(folder.path) == nil { upsert(r) }
        await installVersions(sessionID: id, into: folder)
        let open = openAfter.removeValue(forKey: id)
        JobCenter.shared.finish(Self.downloadJobID(id))
        downloadEnded(id, failure: nil)
        NotificationCenter.default.post(name: .sharedSessionsChanged, object: open == nil ? nil : folder.path,
                                        userInfo: open == true ? ["editor": true] : nil)
    }

    // MARK: the Shared list (receiver)

    /// Builds the list from the sessions the service says are shared with this account: for each one that has a package, what
    /// the package is (title, who, how big, when it last changed).
    func refreshShared(libraryRows: [AccountRules.Row], force: Bool = false) async {
        guard AccountStore.shared.isSignedIn, !isRefreshing else { return }
        guard force || ShareListRulesAccess.needs(lastRefresh) else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        var found: [SharedEntry] = []
        var firstProblem: ShareProblem?
        for row in libraryRows where row.hasPackage {
            do {
                guard let info = try await carrier.packageInfo(sessionID: row.id), info.ready else { continue }
                packageInfos[row.id] = info
                found.append(SharedEntry(sessionID: row.id, title: info.title.isEmpty ? row.title : info.title,
                                         fromName: info.ownerName.isEmpty ? row.ownerName : info.ownerName,
                                         sharedAt: info.updated, updated: info.updated.map { String(Int64($0.timeIntervalSince1970 * 1000)) } ?? "",
                                         lengthSeconds: info.lengthSeconds, sizeBytes: info.size, canEdit: row.canEdit || info.canEdit))
            } catch {
                firstProblem = firstProblem ?? ShareProblemRules.map(error: error)
            }
        }
        entries = found
        listProblem = firstProblem
        if let p = firstProblem { note(p) }
        lastRefresh = Date()
        rebuildRows()
    }

    private func rebuildRows() {
        rows = SharedListRules.rows(entries: entries, records: received, progress: downloadProgress, failures: downloadFailures)
    }

    /// The row of the Shared list for a library session, nil when it has no package on this account.
    func row(for sessionID: String) -> SharedRow? { rows.first { $0.entry.sessionID == sessionID } }

    static var sharedRoot: URL { SessionFolders.recordingsDirectory.appendingPathComponent("Shared", isDirectory: true) }

    func download(_ row: SharedRow, thenOpen: Bool = false, inEditor: Bool = false) {
        let id = row.entry.sessionID
        guard downloadTasks[id] == nil, !row.entry.needsNewerGreenroom else { return }
        let existing = received.first { $0.sessionID == id }
        let taken = Set((try? FileManager.default.contentsOfDirectory(atPath: Self.sharedRoot.path)) ?? [])
        let name = existing.map { ($0.localFolder as NSString).lastPathComponent }
            ?? ShareDownloadRules.folderName(title: row.entry.title, from: row.entry.fromName, taken: taken)
        let folder = Self.sharedRoot.appendingPathComponent(name, isDirectory: true)
        var record = existing ?? SharedRecord(sessionID: id, title: row.entry.title, fromName: row.entry.fromName,
                                              localFolder: folder.path, downloadedUpdated: nil)
        record.hidden = false
        record.canEdit = row.entry.canEdit
        setReceived(record)
        downloadFailures[id] = nil
        downloadProgress[id] = 0
        if thenOpen || inEditor { openAfter[id] = inEditor }
        registerDownload(id, title: row.entry.title, folder: folder,
                         retry: { [weak self] in self?.download(row, thenOpen: thenOpen, inEditor: inEditor) })
        rebuildRows()
        let ctl = TransferControl()
        let rx = receiver
        let updated = row.entry.updated
        let task = Task { [weak self] in
            do {
                _ = try await rx.download(sessionID: id, updated: updated, into: folder, control: ctl) { f in
                    Task { @MainActor in self?.setDownloadProgress(id, f) }
                }
                await self?.downloadDone(id, updated: updated, folder: folder)
            } catch is CancellationError {
                self?.downloadEnded(id, failure: nil)
            } catch {
                let p = ShareProblemRules.map(error: error)
                self?.note(p)
                self?.downloadEnded(id, failure: p.message)
            }
        }
        downloadTasks[id] = (task, ctl)
    }

    static func downloadJobID(_ sessionID: String) -> String { "download:\(sessionID)" }

    /// A download is a job too: it runs at once (it does not wait in a queue) and shows in the Activity centre.
    private func registerDownload(_ id: String, title: String, folder: URL, retry: @escaping () -> Void) {
        var item = JobItem(id: Self.downloadJobID(id), kind: .download, title: title, state: .running)
        item.sessionPath = folder.path
        var controls = JobCenter.Controls()
        controls.cancel = { [weak self] in self?.cancelDownload(id) }
        controls.retry = retry
        JobCenter.shared.add(item, controls: controls)
    }

    private func setDownloadProgress(_ id: String, _ f: Double) {
        guard downloadProgress[id] != nil else { return }
        JobCenter.shared.update(Self.downloadJobID(id), progress: f)
        downloadProgress[id] = f
        rebuildRows()
    }

    private func downloadDone(_ id: String, updated: String, folder: URL) async {
        if var r = received.first(where: { $0.sessionID == id }) {
            r.downloadedUpdated = updated
            r.downloadedAt = Date()
            r.localFolder = folder.path
            setReceived(r)
        }
        await installVersions(sessionID: id, into: folder)
        JobCenter.shared.finish(Self.downloadJobID(id))
        downloadEnded(id, failure: nil)
        let open = openAfter.removeValue(forKey: id)
        NotificationCenter.default.post(name: .sharedSessionsChanged, object: open == nil ? nil : folder.path,
                                        userInfo: open == true ? ["editor": true] : nil)
    }

    private func downloadEnded(_ id: String, failure: String?) {
        downloadTasks[id] = nil
        downloadProgress[id] = nil
        openAfter[id] = nil
        let jid = Self.downloadJobID(id)
        if let failure { JobCenter.shared.fail(jid, reason: failure) }
        else if JobCenter.shared.isActive(jid) { JobCenter.shared.remove(jid) }
        if let failure { downloadFailures[id] = failure }
        rebuildRows()
    }

    func cancelDownload(_ id: String) { downloadTasks[id]?.1.cancel(); downloadTasks[id]?.0.cancel() }

    /// "Open in editor": downloads the session first when it is not on this Mac, then opens it in the editor.
    func openInEditor(_ row: SharedRow) {
        if let folder = row.localFolder, row.state == .ready || row.state == .updated {
            let id = row.entry.sessionID
            Task {
                await installVersions(sessionID: id, into: URL(fileURLWithPath: folder))
                NotificationCenter.default.post(name: .sharedSessionsChanged, object: folder, userInfo: ["editor": true])
            }
        } else {
            download(row, inEditor: true)
        }
    }

    /// Opens a downloaded share in Watch, or downloads it first.
    func open(_ row: SharedRow) {
        if let folder = row.localFolder, row.state == .ready || row.state == .updated {
            NotificationCenter.default.post(name: .sharedSessionsChanged, object: folder)
        } else {
            download(row, thenOpen: true)
        }
    }

    /// Hides the share in this list. Nothing is deleted on the service or on this Mac.
    func removeFromShared(_ row: SharedRow) {
        var r = received.first { $0.sessionID == row.entry.sessionID }
            ?? SharedRecord(sessionID: row.entry.sessionID, title: row.entry.title, fromName: row.entry.fromName,
                            localFolder: "", downloadedUpdated: nil)
        r.hidden = true
        setReceived(r)
        rebuildRows()
    }

    private func setReceived(_ r: SharedRecord) {
        if let i = received.firstIndex(where: { $0.sessionID == r.sessionID }) { received[i] = r } else { received.append(r) }
        try? FileManager.default.createDirectory(at: receivedURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(received) { try? d.write(to: receivedURL, options: .atomic) }
    }

    private static func loadReceived(_ url: URL) -> [SharedRecord] {
        guard let d = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([SharedRecord].self, from: d)) ?? []
    }

    // MARK: saved versions (people editing the same session)

    /// Puts the versions other people saved into a local copy of the session, where the editor's history finds them.
    /// Returns how many files were new.
    @discardableResult
    func installVersions(sessionID: String, into folder: URL) async -> Int {
        guard let info = try? await carrier.packageInfo(sessionID: sessionID) else { return 0 }
        if records.contains(where: { $0.sessionID == sessionID }) { ownPackages[sessionID] = info } else { packageInfos[sessionID] = info }
        var added = 0
        for v in info.versions.prefix(50) {
            guard let file = try? await carrier.version(sessionID: sessionID, versionID: v.id) else { continue }
            if ShareVersionFiles.install(path: file.path, content: file.content, in: folder) { added += 1 }
        }
        return added
    }

    /// Brings every saved version into the folder, then opens the editor on it.
    func openVersions(sessionID: String, folder: URL) {
        Task {
            await installVersions(sessionID: sessionID, into: folder)
            NotificationCenter.default.post(name: .sharedSessionsChanged, object: folder.path, userInfo: ["editor": true])
        }
    }

    /// The editor kept a version: when the session is shared (by this Mac, or with this Mac as an editor), the version goes into the
    /// owner's WorkDrive folder with this Mac's own token and is registered with the service (W168), so the others see
    /// "Meera saved a new version". It is queued first, with the stage it reached, so a lost connection or a restart carries on.
    func versionSaved(take: URL, versionID: String) {
        let folder = take.deletingLastPathComponent()
        let path = CarrierRules.versionPath(takeFileName: take.lastPathComponent, versionID: versionID)
        let own = records.first { $0.folderPath == folder.path && $0.sessionID != nil }
        let copy = received.first { $0.localFolder == folder.path && !$0.hidden }
        guard let sessionID = own?.sessionID ?? copy?.sessionID,
              CarrierRules.shouldUploadSavedVersion(role: copy?.canEdit == true ? .editor : .viewer, ownsShare: own != nil) else { return }
        // Signed out it still joins the queue; `flushPendingVersions` sends it after the next sign-in.
        var pending = Self.loadPending(pendingURL)
        var job = DirectVersionJob(sessionID: sessionID, folder: folder.path, path: path)
        // Signed out: it is the account's whose record this is, else the last one's.
        let who = AccountStore.shared.owner
            ?? own.flatMap { r in r.ownerID.map { AccountRules.Owner(id: $0, email: r.ownerEmail ?? "") } } ?? AccountStore.shared.lastOwner
        job.ownerID = who?.id; job.ownerEmail = who?.email
        if !pending.contains(where: { $0.folder == job.folder && $0.path == job.path }) { pending.append(job) }
        Self.savePending(pending, to: pendingURL)
        Task { await flushPendingVersions() }
    }

    private var flushing = false
    /// Sessions whose label was compared with their folder since launch (`correctMode`).
    private var modesChecked = Set<String>()

    /// Sends every version that is waiting, from the stage each reached. One that cannot go for a reason that will pass (no network,
    /// WorkDrive not connected, access not active yet, access changed) stays with a line saying why; one that cannot be read is dropped.
    func flushPendingVersions() async {
        guard !flushing, AccountStore.shared.isSignedIn else { return }
        flushing = true
        defer { flushing = false }
        let url = pendingURL
        let byName = AccountStore.shared.profile?.name ?? AccountStore.shared.profile?.email ?? ""
        for p in Self.loadPending(url) {
            // Kept while the cloud copy is deleted: it goes if that is restored.
            guard AccountRules.mayRun(owner: p.ownerID, current: owner?.id, serverChecks: true), !holdsDirectWrites(folder: p.folder) else { continue }
            guard CarrierRules.isVersionPath(p.path), FileManager.default.fileExists(atPath: URL(fileURLWithPath: p.folder).appendingPathComponent(p.path).path) else {
                Self.removePending(p, at: url); continue
            }
            // Small beside a big upload: runs at once and never speaks (JobNotificationRules).
            let jid = "version:\(p.folder)/\(p.path)"
            JobCenter.shared.add(JobItem(id: jid, kind: .versionUpload, title: (p.folder as NSString).lastPathComponent, state: .running,
                                         progress: 0), controls: JobCenter.Controls())
            do {
                _ = try await direct.sendVersion(p, byName: byName, save: { Self.updatePending($0, at: url) })
                Self.removePending(p, at: url)
                directNotes[p.folder] = nil
                JobCenter.shared.finish(jid)
                if let sid = Optional(p.sessionID) { Task { await self.refreshVersions(sessionID: sid) } }
            } catch is CancellationError {
                JobCenter.shared.remove(jid)
            } catch let waiting as DirectNotActive {
                JobCenter.shared.remove(jid)
                let row = LibraryClient.shared.rows.first { $0.id == p.sessionID }
                directNotes[p.folder] = waiting.grant.flatMap { DirectEditRules.grantLine($0, owner: row?.ownerName ?? "", person: "", forOwner: false) }
                    ?? DirectEditRules.queuedLine
            } catch {
                JobCenter.shared.remove(jid)
                let problem = ShareProblemRules.map(error: error)
                switch DirectEditRules.afterFailure(problem) {
                case .keep(let note): directNotes[p.folder] = note
                case .drop where !AccountRules.dropsOnRefusal(owner: p.ownerID, current: owner?.id): directNotes[p.folder] = problem.message
                case .drop:
                    Self.removePending(p, at: url)
                    shareProblems[p.folder] = problem.message
                }
            }
        }
    }

    /// The versions list of a session read again after this Mac registered one.
    private func refreshVersions(sessionID: String) async {
        guard let info = try? await carrier.packageInfo(sessionID: sessionID) else { return }
        if records.contains(where: { $0.sessionID == sessionID }) { ownPackages[sessionID] = info } else { packageInfos[sessionID] = info }
    }

    nonisolated private static func loadPending(_ url: URL) -> [DirectVersionJob] {
        guard let d = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([DirectVersionJob].self, from: d)) ?? []
    }

    nonisolated private static let pendingLock = NSLock()

    nonisolated private static func updatePending(_ job: DirectVersionJob, at url: URL) {
        pendingLock.lock(); defer { pendingLock.unlock() }
        var list = loadPending(url)
        if let i = list.firstIndex(where: { $0.folder == job.folder && $0.path == job.path }) { list[i] = job }
        savePending(list, to: url)
    }

    nonisolated private static func removePending(_ job: DirectVersionJob, at url: URL) {
        pendingLock.lock(); defer { pendingLock.unlock() }
        savePending(loadPending(url).filter { !($0.folder == job.folder && $0.path == job.path) }, to: url)
    }

    nonisolated private static func savePending(_ list: [DirectVersionJob], to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if list.isEmpty { try? FileManager.default.removeItem(at: url) } else if let d = try? JSONEncoder().encode(list) { try? d.write(to: url, options: .atomic) }
    }

    // MARK: renders sent to the session (W169)

    /// What the Export sheet may offer for a session folder: the session it belongs to, when this account may send a render to it.
    func renderOffer(forFolder path: String) -> (sessionID: String, title: String)? {
        guard AccountStore.shared.isSignedIn, isConnected, !holdsDirectWrites(folder: path) else { return nil }
        let sid = records.first { $0.folderPath == path && $0.sessionID != nil }?.sessionID
            ?? received.first { $0.localFolder == path && !$0.hidden }?.sessionID
        guard let sid, let row = LibraryClient.shared.rows.first(where: { $0.id == sid }),
              DirectEditRules.canSendRender(isOwner: row.mine, canEdit: row.canEdit, grant: row.edit, copyReady: row.cloud?.ready == true) else { return nil }
        return (sid, row.title)
    }

    /// SV2: whether a video made from a saved edit in this folder may be sent, as far as this Mac knows now.
    func sharedVideoOffer(forFolder path: String) -> SharedVideoRules.Offer {
        // Deleted in WorkDrive: the video waits, it is not dropped.
        if holdsDirectWrites(folder: path) { return .unknown }
        let sid = records.first { $0.folderPath == path && $0.sessionID != nil }?.sessionID
            ?? received.first { $0.localFolder == path && !$0.hidden }?.sessionID
        let row = sid.flatMap { id in LibraryClient.shared.rows.first { $0.id == id } }
        let gone = SessionMetadata.load(in: URL(fileURLWithPath: path)).deletedFromCloud == true
        return SharedVideoRules.offer(.init(
            signedIn: AccountStore.shared.isSignedIn, hasSession: sid != nil && !gone, connection: connectionKind,
            libraryLoaded: LibraryClient.shared.loaded, rowFound: row != nil, isOwner: row?.mine == true, canEdit: row?.canEdit == true,
            grant: row?.edit, copyReady: row?.cloud?.ready == true))
    }

    /// The person's own edit-access line for a session, when it is not active (nil otherwise).
    func editLine(forSession id: String) -> String? {
        guard let row = LibraryClient.shared.rows.first(where: { $0.id == id }), !row.mine, row.canEdit, let g = row.edit else { return nil }
        return DirectEditRules.grantLine(g, owner: row.ownerName, person: "", forOwner: false)
    }

    func refreshRenders(sessionID: String) async {
        if let list = try? await carrier.renders(sessionID: sessionID) { renderLists[sessionID] = list }
    }

    /// "Use for preview and YouTube" (owner or Can edit): the service remembers the choice for the web preview and YouTube.
    func usePlay(sessionID: String, source: String) async {
        do { try await carrier.setPlay(sessionID: sessionID, source: source) }
        catch { problem = ShareProblemRules.map(error: error); return }
        await refreshRenders(sessionID: sessionID)
    }

    private func installRenderRelay() {
        guard renderObserver == nil else { return }
        renderObserver = NotificationCenter.default.addObserver(forName: .renderFinished, object: nil, queue: .main) { [weak self] n in
            guard let file = n.object as? URL, n.userInfo?["send"] as? Bool == true, let folder = n.userInfo?["folder"] as? String else { return }
            let seconds = n.userInfo?["seconds"] as? Double
            let version = n.userInfo?["versionId"] as? String
            MainActor.assumeIsolated { self?.sendRender(file: file, folder: folder, lengthSeconds: seconds, versionId: version) }
        }
    }

    /// Queues the exported video for the session's `renders/` folder as an Activity job; it survives a restart.
    /// False: it may not be sent (or the file cannot be read). `auto` marks a video made from a saved edit (SV8).
    @discardableResult
    func sendRender(file: URL, folder: String, lengthSeconds: Double?, versionId: String? = nil, auto: RenderAuto? = nil) -> Bool {
        guard let offer = renderOffer(forFolder: folder),
              let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber else { return false }
        var job = RenderUploadJob(sessionID: offer.sessionID, folder: folder, file: file.path, title: offer.title,
                                  remoteName: DirectEditRules.renderFileName(localName: file.lastPathComponent, at: Date()),
                                  size: size.int64Value, lengthSeconds: lengthSeconds, versionId: versionId, auto: auto)
        job.ownerID = owner?.id; job.ownerEmail = owner?.email
        Self.updateRender(job, at: rendersURL, insert: true)
        // SV1: the newer video follows after one already going, and takes the place of one that has not started or stopped.
        for old in Self.loadRenders(rendersURL) where !AccountRules.waits(owner: old.ownerID, current: job.ownerID)
            && SharedVideoRules.replaced(old, by: job, running: renderTasks[old.jobID] != nil) {
            cancelRenderUpload(file: old.file)
            JobCenter.shared.remove(old.jobID)
        }
        startRender(job)
        return true
    }

    /// SV5: files in `SharedVideo/` that no upload wants go (a quit in the middle of a render leaves one).
    func sweepSharedVideos() {
        let dir = SharedVideoUpdater.folder
        let names = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
        let wanted = Set(Self.loadRenders(rendersURL).map { URL(fileURLWithPath: $0.file).lastPathComponent })
        for name in SharedVideoRules.leftovers(names: names, wanted: wanted) { try? FileManager.default.removeItem(at: dir.appendingPathComponent(name)) }
    }

    /// At launch and after WorkDrive connects: renders that were on their way carry on.
    func resumeRenders() async {
        guard AccountStore.shared.isSignedIn else { return }
        let waiting = Self.loadRenders(rendersURL).filter { AccountRules.mayRun(owner: $0.ownerID, current: owner?.id, serverChecks: true) }
        guard !waiting.isEmpty else { return }
        if !isConnected { await refreshConnection() }
        guard isConnected else { return }
        for j in waiting where FileManager.default.fileExists(atPath: j.file) { startRender(j) }
        for j in waiting where !FileManager.default.fileExists(atPath: j.file) { Self.removeRender(j, at: rendersURL) }
    }

    private func startRender(_ job: RenderUploadJob) {
        let id = job.jobID
        guard AccountRules.mayRun(owner: job.ownerID, current: owner?.id, serverChecks: true), !JobCenter.shared.isActive(id),
              !holdsDirectWrites(folder: job.folder) else { return }
        var item = JobItem(id: id, kind: .renderUpload, title: job.title, state: .queued)
        item.sessionPath = job.folder
        // An automatic video is Greenroom's own file: nothing to show in Finder, and success says nothing (SV7).
        item.outputPath = job.auto == nil ? job.file : nil
        item.quietSuccess = job.auto != nil
        var controls = JobCenter.Controls()
        controls.cancel = { [weak self] in self?.cancelRenderUpload(file: job.file) }
        controls.retry = { [weak self] in
            guard let self else { return }
            if let j = Self.loadRenders(self.rendersURL).first(where: { $0.file == job.file }) { self.startRender(j) }
            // A dropped automatic upload has no file any more: the video is made again.
            else if job.auto != nil { SharedVideoUpdater.shared.again(folder: job.folder, takeFile: job.auto?.takeFile ?? "") }
        }
        controls.start = { [weak self] in self?.runRender(file: job.file) }
        JobCenter.shared.add(item, controls: controls)
    }

    private func runRender(file: String) {
        let url = rendersURL
        guard let job = Self.loadRenders(url).first(where: { $0.file == file }),
              AccountRules.mayRun(owner: job.ownerID, current: owner?.id, serverChecks: true),
              !holdsDirectWrites(folder: job.folder) else { JobCenter.shared.remove("render-up:" + file); return }
        let id = job.jobID
        let ctl = TransferControl()
        let task = Task { [weak self] in
            guard let self else { return }
            defer { renderTasks[id] = nil }
            do {
                _ = try await DirectEditor.sendQueued(job, client: client, service: carrier, control: ctl, save: { Self.updateRender($0, at: url) },
                                                      progress: { done, total in
                    Task { @MainActor in JobCenter.shared.update(id, progress: total > 0 ? Double(done) / Double(total) : 0, bytesDone: done, bytesTotal: total) }
                })
                Self.removeRender(job, at: url)
                JobCenter.shared.finish(id, note: "People with the session can play it and publish it.")
                await LibraryClient.shared.refresh()
            } catch _ where ctl.isSuspended {
                // The account left: the job stays for its owner, as far as it got.
                JobCenter.shared.remove(id)
            } catch is CancellationError {
                let latest = Self.loadRenders(url).first { $0.file == file } ?? job
                await direct.cancelRender(latest)
                Self.removeRender(job, at: url)
                JobCenter.shared.remove(id)
            } catch let waiting as DirectNotActive {
                let row = LibraryClient.shared.rows.first { $0.id == job.sessionID }
                let why = waiting.grant.flatMap { DirectEditRules.grantLine($0, owner: row?.ownerName ?? "", person: "", forOwner: false) } ?? DirectEditRules.queuedLine
                JobCenter.shared.fail(id, reason: why)
            } catch is QueuedVideoHeld {
                // Greenroom Rooms: the recording was edited. What had gone up is taken out. A video Greenroom made by
                // itself goes; one the person sent stays in the list with the reason, until they cancel it.
                var latest = Self.loadRenders(url).first { $0.file == file } ?? job
                await direct.cancelRender(latest)
                if job.auto != nil {
                    Self.removeRender(job, at: url)
                    JobCenter.shared.remove(id)
                } else {
                    latest.renderID = nil; latest.fileID = nil; latest.stage = .start
                    Self.updateRender(latest, at: url)
                    if let item = JobCenter.shared.item(id) {
                        refusedForGood(item, reason: DirectEditor.queuedHeldLine, file: job.file)
                    }
                }
            } catch {
                let problem = ShareProblemRules.map(error: error)
                if DirectEditRules.afterFailure(problem) == .drop, AccountRules.dropsOnRefusal(owner: job.ownerID, current: owner?.id) { Self.removeRender(job, at: url) }
                JobCenter.shared.fail(id, reason: problem.message, network: problem == .noNetwork)
            }
        }
        renderTasks[id] = (task, ctl)
    }

    /// A failed row with no "Try again": the same video would be refused again.
    private func refusedForGood(_ item: JobItem, reason: String, file: String) {
        var row = item
        row.state = .running
        var controls = JobCenter.Controls()
        controls.cancel = { [weak self] in
            self?.cancelRenderUpload(file: file)
            JobCenter.shared.remove(item.id)
        }
        JobCenter.shared.remove(item.id)
        JobCenter.shared.add(row, controls: controls)
        JobCenter.shared.fail(item.id, reason: reason)
    }

    /// Cancel from the Activity row: a running send stops (its task trashes the partial file); one that waits or failed is cleaned up now.
    private func cancelRenderUpload(file: String) {
        let id = "render-up:" + file
        if let (task, ctl) = renderTasks[id] { ctl.cancel(); task.cancel(); return }
        let url = rendersURL
        guard let job = Self.loadRenders(url).first(where: { $0.file == file }) else { return }
        Self.removeRender(job, at: url)
        Task { await direct.cancelRender(job) }
    }

    nonisolated private static let rendersLock = NSLock()

    nonisolated private static func loadRenders(_ url: URL) -> [RenderUploadJob] {
        guard let d = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([RenderUploadJob].self, from: d)) ?? []
    }

    nonisolated private static func updateRender(_ job: RenderUploadJob, at url: URL, insert: Bool = false) {
        rendersLock.lock(); defer { rendersLock.unlock() }
        var list = loadRenders(url)
        if let i = list.firstIndex(where: { $0.file == job.file }) { list[i] = job } else if insert { list.append(job) }
        saveRenders(list, to: url)
    }

    nonisolated private static func removeRender(_ job: RenderUploadJob, at url: URL) {
        rendersLock.lock(); defer { rendersLock.unlock() }
        saveRenders(loadRenders(url).filter { $0.file != job.file }, to: url)
        // SV5: the automatic video goes with its upload. Never a file the person exported.
        if job.auto != nil {
            let file = URL(fileURLWithPath: job.file)
            try? FileManager.default.removeItem(at: file)
            try? FileManager.default.removeItem(at: TimeMapRules.sidecarURL(forVideo: file))
        }
    }

    nonisolated private static func saveRenders(_ list: [RenderUploadJob], to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if list.isEmpty { try? FileManager.default.removeItem(at: url) } else if let d = try? JSONEncoder().encode(list) { try? d.write(to: url, options: .atomic) }
    }

    private func installVersionRelay() {
        guard versionObserver == nil else { return }
        versionObserver = NotificationCenter.default.addObserver(forName: .takeVersionSaved, object: nil, queue: .main) { [weak self] n in
            guard let take = n.object as? URL, let id = n.userInfo?["id"] as? String else { return }
            MainActor.assumeIsolated { self?.versionSaved(take: take, versionID: id) }
        }
    }
}

/// Keeps `SharedListRules` (which also compiles in the tests) out of the main-actor class body.
enum ShareListRulesAccess {
    static func needs(_ last: Date?) -> Bool { SharedListRules.needsRefresh(last: last, now: Date()) }
}
