//
//  ShareController.swift
//  Greenroom
//
//  The app-side owner of sharing (docs/specs/workdrive-sharing.md): the Zoho sign-in, the sharer's records and running
//  upload, and the Shared list with its downloads. Views read it; the work is done by `ShareEngine`,
//  `ShareReceiver` and `ZohoSession`, which know nothing of the UI. One upload at a time; it waits while a recording
//  runs (W24), keeps the Mac awake (W23) and says when it is done with a banner (W25).
//
import AppKit
import Combine
import Foundation

extension Notification.Name {
    /// Something landed in `Documents/Greenroom/Shared`: the Sessions page scans again (object: a folder path to open, or nil).
    static let shareControllerLoaded = Notification.Name("GreenroomShareControllerLoaded")
    static let sharedSessionsChanged = Notification.Name("GreenroomSharedSessionsChanged")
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

    enum SignInState: Equatable { case signedOut, signingIn, signedIn }

    struct Job: Equatable {
        var folderPath: String
        var title: String
        var progress: ShareProgress
        var updating: Bool
    }

    // Sign-in
    @Published private(set) var signIn: SignInState = .signedOut
    @Published private(set) var account: ZohoAccount?
    @Published var problem: ShareProblem?
    /// The sign-in window closed without finishing: a line under the button about the admin block.
    @Published private(set) var cancelledSignIn = false

    // Sharing
    @Published private(set) var records: [ShareRecord] = []
    @Published private(set) var job: Job?
    @Published private(set) var changedFolders: Set<String> = []
    @Published private(set) var shareProblems: [String: String] = [:]

    // Shared list
    @Published private(set) var rows: [SharedRow] = []
    @Published private(set) var isRefreshing = false
    @Published private(set) var listProblem: ShareProblem?
    @Published private(set) var lastRefresh: Date?
    @Published private(set) var downloadProgress: [String: Double] = [:]
    @Published private(set) var downloadFailures: [String: String] = [:]

    private let session: ZohoSession
    private let tokenStore: ZohoTokenStore
    let client: WorkDriveClient
    private let store: ShareRecordStore
    private let receiver: ShareReceiver
    private var entries: [SharedEntry] = []
    private var received: [SharedRecord] = []
    private let receivedURL: URL
    private var control = TransferControl()
    private var jobTask: Task<Void, Never>?
    private var downloadTasks: [String: (Task<Void, Never>, TransferControl)] = [:]
    private var openAfter: Set<String> = []
    private let awake = StayAwake(hold: .shareUpload, log: { CoordinatorController.sessionLog($0) },
                                  beginLine: "Keeping the Mac awake while uploading a shared session.",
                                  endLine: "The Mac may sleep again (the share upload ended).")
    private let pause = PauseFlag()
    private var recordingWatch: AnyCancellable?
    private let signInHelper = ZohoSignIn()

    /// Built the first time sharing is touched, which is when the Keychain is first read.
    private init() {
        tokenStore = ZohoTokenStore(keychain: SystemKeychain())
        session = ZohoSession(store: tokenStore, clientID: ZohoCredentials.clientID, secret: ZohoCredentials.clientSecret)
        let live = LiveWorkDriveClient(tokens: session)
        client = live
        store = FileShareStore(url: FileShareStore.standardURL)
        receiver = ShareReceiver(client: live)
        receivedURL = FileShareStore.standardURL.deletingLastPathComponent().appendingPathComponent("received.json")
        records = store.load()
        received = Self.loadReceived(receivedURL)
        Task { await refreshAccount() }
    }

    // MARK: launch

    /// At launch: a share upload that was running when the app quit carries on. Reads only the small records file,
    /// so nothing touches the Keychain unless there is a job to resume.
    static func resumeIfNeeded() {
        let open = FileShareStore(url: FileShareStore.standardURL).load().filter { $0.jobOpen && !$0.stopped }
        guard !open.isEmpty else { return }
        let c = ShareController.shared
        Task { @MainActor in
            await c.refreshAccount()
            guard c.signIn == .signedIn else { return }
            for r in open { c.start(r, updating: r.lastUpdated != nil) }
        }
    }

    // MARK: sign in

    func refreshAccount() async {
        account = await session.current
        signIn = account == nil ? .signedOut : .signedIn
    }

    var isSignedIn: Bool { signIn == .signedIn }

    func signInWithZoho() async {
        guard signIn != .signingIn else { return }
        signIn = .signingIn
        problem = nil
        cancelledSignIn = false
        let result = await signInHelper.authenticate(clientID: ZohoCredentials.clientID)
        switch result.callback {
        case .code(let code, let server, let location):
            do {
                try await session.complete(code: code, verifier: result.verifier, accountsServer: server, location: location)
                let user = try await client.currentUser()
                await session.setProfile(name: user.name, email: user.email, zuid: user.zuid)
                await refreshAccount()
                CoordinatorController.sessionLog("Zoho: signed in (\(account?.tokens.region.rawValue ?? "?")).")
            } catch {
                problem = ShareProblemRules.map(error: error)
                signIn = .signedOut
            }
        case .cancelled:
            cancelledSignIn = true
            signIn = .signedOut
        case .adminBlocked:
            problem = .adminBlock
            signIn = .signedOut
        case .failed(let text):
            problem = .other(text)
            signIn = .signedOut
        }
    }

    func signOut() async {
        cancelJob()
        let confirmed = await session.signOut()
        CoordinatorController.sessionLog(confirmed ? "Zoho: signed out and revoked." : "Zoho: signed out (Zoho was not reached to revoke).")
        account = nil
        signIn = .signedOut
        rows = []; entries = []
    }

    /// An API call said the sign-in is over or blocked: show it where the person looks.
    private func note(_ p: ShareProblem) {
        if p.needsSignIn { problem = p; Task { await refreshAccount() } }
    }

    // MARK: sharing (sharer)

    func record(for folderPath: String) -> ShareRecord? { records.first { $0.folderPath == folderPath } }

    func share(_ request: ShareRequest, emails: [String], role: ShareRole, note: String, options: ShareOptions) {
        var r = record(for: request.folder.path)
            ?? ShareRecord(folderPath: request.folder.path, title: request.title, recipients: [], role: role, note: note, options: options)
        for e in emails where !r.recipients.contains(where: { $0.caseInsensitiveCompare(e) == .orderedSame }) { r.recipients.append(e) }
        r.title = request.title; r.role = role; r.note = note; r.options = options
        lengths[r.folderPath] = request.lengthSeconds
        upsert(r)
        start(r, updating: r.lastUpdated != nil)
    }

    private var lengths: [String: Double?] = [:]

    func update(_ record: ShareRecord) { start(record, updating: true) }

    private func upsert(_ r: ShareRecord) {
        if let i = records.firstIndex(where: { $0.folderPath == r.folderPath }) { records[i] = r } else { records.append(r) }
        store.save(r)
    }

    private func start(_ record: ShareRecord, updating: Bool) {
        guard job == nil, signIn == .signedIn else {
            if signIn != .signedIn { problem = .signedOut }
            return
        }
        let folder = URL(fileURLWithPath: record.folderPath)
        let ctl = TransferControl()
        control = ctl
        shareProblems[record.folderPath] = nil
        job = Job(folderPath: record.folderPath, title: record.title,
                  progress: ShareProgress(doneBytes: 0, totalBytes: 0, currentName: ""), updating: updating)
        awake.begin()
        watchRecording()
        let length = lengths[record.folderPath] ?? nil
        let identity = ShareIdentity(name: account?.name ?? "", zuid: account?.zuid ?? "",
                                     greenroomVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
        let flag = pause
        let engine = ShareEngine(client: client, store: store)
        jobTask = Task { [weak self] in
            var scan = await Task.detached(priority: .utility) { ShareScanner.scan(folder: folder, options: record.options) }.value
            scan.lengthSeconds = length
            do {
                let done = try await engine.run(record: record, scan: scan, identity: identity, control: ctl,
                                                shouldPause: { flag.isSet },
                                                progress: { p in Task { @MainActor in self?.setProgress(p) } })
                self?.finished(done, updating: updating)
            } catch is CancellationError {
                self?.ended(folder: record.folderPath, message: nil)
            } catch {
                let p = ShareProblemRules.map(error: error)
                self?.note(p)
                self?.ended(folder: record.folderPath, message: p.message)
            }
        }
    }

    private func setProgress(_ p: ShareProgress) {
        guard var j = job else { return }
        if abs(p.fraction - j.progress.fraction) < 0.002, p.paused == j.progress.paused, p.currentName == j.progress.currentName { return }
        j.progress = p
        job = j
    }

    private func finished(_ record: ShareRecord, updating: Bool) {
        upsert(record)
        changedFolders.remove(record.folderPath)
        let who = record.recipients.count == 1 ? record.recipients[0] : ShareAgoRules.people(record.recipients.count)
        Notifier.post(title: updating ? "Share updated" : "Shared", body: "\(record.title) is ready for \(who) in WorkDrive.")
        ended(folder: record.folderPath, message: nil)
    }

    private func ended(folder: String, message: String?) {
        job = nil
        awake.end()
        recordingWatch = nil
        pause.isSet = false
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

    func stopSharing(_ record: ShareRecord) {
        Task {
            do {
                try await ShareEngine(client: client, store: store).stopSharing(record)
                records = store.load()
                changedFolders.remove(record.folderPath)
            } catch {
                let p = ShareProblemRules.map(error: error)
                note(p)
                shareProblems[record.folderPath] = p.message
            }
        }
    }

    /// Whether the session changed since the last upload (the "Update share" button). Hashes on a background thread.
    func refreshChangeState(folderPath: String) {
        guard let r = record(for: folderPath), job == nil else { return }
        Task {
            let plan = await Task.detached(priority: .utility) { () -> SharePlan in
                let scan = ShareScanner.scan(folder: URL(fileURLWithPath: folderPath), options: r.options)
                return ShareDiffRules.plan(uploaded: r.uploaded.filter { $0.path != ShareManifest.fileName }, current: scan.files)
            }.value
            if ShareStatusRules.canUpdate(plan) { changedFolders.insert(folderPath) } else { changedFolders.remove(folderPath) }
        }
    }

    // MARK: the Shared list (receiver)

    func refreshShared(force: Bool = false) async {
        guard isSignedIn, !isRefreshing else { return }
        guard force || ShareListRulesAccess.needs(lastRefresh) else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        do {
            let items = try await client.sharedWithMe().filter(\.isFolder)
            var found: [SharedEntry] = []
            for item in items {
                if let e = try? await receiver.entry(for: item) { found.append(e) }
            }
            entries = found
            listProblem = nil
            lastRefresh = Date()
            rebuildRows()
        } catch {
            let p = ShareProblemRules.map(error: error)
            listProblem = p
            note(p)
        }
    }

    private func rebuildRows() {
        rows = SharedListRules.rows(entries: entries, records: received, progress: downloadProgress, failures: downloadFailures)
    }

    static var sharedRoot: URL { SessionFolders.recordingsDirectory.appendingPathComponent("Shared", isDirectory: true) }

    func download(_ row: SharedRow, thenOpen: Bool = false) {
        let id = row.entry.remoteFolderID
        guard downloadTasks[id] == nil, !row.entry.needsNewerGreenroom else { return }
        let existing = received.first { $0.remoteFolderID == id }
        let taken = Set((try? FileManager.default.contentsOfDirectory(atPath: Self.sharedRoot.path)) ?? [])
        let name = existing.map { ($0.localFolder as NSString).lastPathComponent }
            ?? ShareDownloadRules.folderName(title: row.entry.title, from: row.entry.fromName, taken: taken)
        let folder = Self.sharedRoot.appendingPathComponent(name, isDirectory: true)
        var record = existing ?? SharedRecord(remoteFolderID: id, title: row.entry.title, fromName: row.entry.fromName,
                                              localFolder: folder.path, downloadedUpdated: nil)
        record.hidden = false
        setReceived(record)
        downloadFailures[id] = nil
        downloadProgress[id] = 0
        if thenOpen { openAfter.insert(id) }
        rebuildRows()
        let ctl = TransferControl()
        let rx = receiver
        let task = Task { [weak self] in
            do {
                let manifest = try await rx.download(remoteFolderID: id, into: folder, control: ctl) { f in
                    Task { @MainActor in self?.setDownloadProgress(id, f) }
                }
                self?.downloadDone(id, manifest: manifest, folder: folder)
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

    private func setDownloadProgress(_ id: String, _ f: Double) {
        guard downloadProgress[id] != nil else { return }
        downloadProgress[id] = f
        rebuildRows()
    }

    private func downloadDone(_ id: String, manifest: ShareManifest, folder: URL) {
        if var r = received.first(where: { $0.remoteFolderID == id }) {
            r.downloadedUpdated = manifest.updated
            r.downloadedAt = Date()
            r.localFolder = folder.path
            setReceived(r)
        }
        downloadEnded(id, failure: nil)
        let open = openAfter.remove(id) != nil
        NotificationCenter.default.post(name: .sharedSessionsChanged, object: open ? folder.path : nil)
    }

    private func downloadEnded(_ id: String, failure: String?) {
        downloadTasks[id] = nil
        downloadProgress[id] = nil
        openAfter.remove(id)
        if let failure { downloadFailures[id] = failure }
        rebuildRows()
    }

    func cancelDownload(_ id: String) { downloadTasks[id]?.1.cancel(); downloadTasks[id]?.0.cancel() }

    /// Opens a downloaded share in Watch, or downloads it first.
    func open(_ row: SharedRow) {
        if let folder = row.localFolder, row.state == .ready || row.state == .updated {
            NotificationCenter.default.post(name: .sharedSessionsChanged, object: folder)
        } else {
            download(row, thenOpen: true)
        }
    }

    /// Hides the share in this list. Nothing is deleted in WorkDrive or on this Mac.
    func removeFromShared(_ row: SharedRow) {
        var r = received.first { $0.remoteFolderID == row.entry.remoteFolderID }
            ?? SharedRecord(remoteFolderID: row.entry.remoteFolderID, title: row.entry.title, fromName: row.entry.fromName,
                            localFolder: "", downloadedUpdated: nil)
        r.hidden = true
        setReceived(r)
        rebuildRows()
    }

    private func setReceived(_ r: SharedRecord) {
        if let i = received.firstIndex(where: { $0.remoteFolderID == r.remoteFolderID }) { received[i] = r } else { received.append(r) }
        try? FileManager.default.createDirectory(at: receivedURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(received) { try? d.write(to: receivedURL, options: .atomic) }
    }

    private static func loadReceived(_ url: URL) -> [SharedRecord] {
        guard let d = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([SharedRecord].self, from: d)) ?? []
    }
}

/// Keeps `SharedListRules` (which also compiles in the tests) out of the main-actor class body.
enum ShareListRulesAccess {
    static func needs(_ last: Date?) -> Bool { SharedListRules.needsRefresh(last: last, now: Date()) }
}
