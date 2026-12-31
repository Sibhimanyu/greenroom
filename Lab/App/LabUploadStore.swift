//
//  LabUploadStore.swift
//
//  Lab's uploads (docs/specs/lab-web.md LW3). An upload starts only with a press; one that was started carries on after a
//  quit. One at a time, never while something records. Records are kept per account
//  (`Sharing/shares-<account>.json`), so an upload belongs to the account that started it. Making the web copies comes
//  first (`LabWebCopying`), then `ShareEngine` puts the files in the person's WorkDrive.
//
import Foundation

@MainActor
final class LabUploadStore: ObservableObject {
    /// The signed-in account's uploads; signed out, the last account's (only to say they are waiting).
    @Published private(set) var records: [ShareRecord] = []
    @Published private(set) var active: LabActiveUpload?
    @Published private(set) var recording = false
    /// False while there is no Lab server: nothing is uploaded and nothing is asked of it.
    var available = true
    /// Uploaded recordings whose folder is no longer what was uploaded.
    @Published private(set) var changedFolders = Set<String>()

    /// WorkDrive refused as not connected: the connectors look again.
    var needsConnection: () -> Void = {}

    private let account: LabAccountStore
    private let service: PackageService & ZohoTokenProviding
    private let listMine: () async throws -> Set<String>?
    private let drive: WorkDriveClient
    private let webCopies: LabWebCopying
    private let directory: URL
    /// The Mac stays awake while a job runs.
    private let wake: LabWakeHolding
    private let sleep: @Sendable (TimeInterval) async -> Void
    private var store: ShareRecordStore?
    private var storeAccount: String?
    private var task: Task<Void, Never>?
    private var control: TransferControl?

    init(account: LabAccountStore, carrier: CarrierClient, drive: WorkDriveClient, webCopies: LabWebCopying, directory: URL,
         wake: LabWakeHolding = LabSystemWakeHold(), sleep: @escaping @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }) {
        self.account = account; self.service = carrier; self.drive = drive; self.webCopies = webCopies
        self.directory = directory; self.wake = wake; self.sleep = sleep
        self.listMine = { try await carrier.mine() }
    }

    static func recordsURL(account: String, in directory: URL) -> URL {
        let safe = account.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
        return directory.appendingPathComponent("shares-\(safe.isEmpty ? "account" : safe).json")
    }

    // MARK: Reading

    private var signedOutOwner: String? { account.signedIn ? nil : account.lastOwner?.email }

    func record(_ folderPath: String) -> ShareRecord? { records.first { $0.folderPath == folderPath } }

    func state(_ folderPath: String) -> LabUploadState {
        LabCloudRules.state(record: record(folderPath), active: active, recording: recording,
                            waitingFor: signedOutOwner, changed: changedFolders.contains(folderPath))
    }

    /// A finished copy of the signed-in account's.
    func hasCopy(_ folderPath: String) -> Bool { account.signedIn && LabCloudRules.hasCopy(record(folderPath)) }

    private func reload() { records = store?.load() ?? [] }

    // MARK: The account

    /// The signed-in account came, went or changed. A running upload of another account's stops and keeps its job.
    func accountChanged() {
        let id = account.userID
        if let id, id == storeAccount { pump(); return }
        stopRunning()
        if let id {
            storeAccount = id
        } else if account.signedIn {
            storeAccount = nil          // signed in, and the service has not said who yet
        } else {
            storeAccount = nil
            store = account.lastOwner.map { FileShareStore(url: Self.recordsURL(account: $0.id, in: directory)) }
            changedFolders = []
            reload()
            return
        }
        store = storeAccount.map { FileShareStore(url: Self.recordsURL(account: $0, in: directory)) }
        (drive as? LiveWorkDriveClient)?.forgetAccount()
        changedFolders = []
        reload()
        pump()
    }

    /// WorkDrive is connected: what stopped for want of it goes on.
    func workDriveConnected() {
        guard let store else { return }
        for var r in store.load() where r.jobOpen && r.lastProblem.map(LabCloudRules.needsConnect) == true {
            r.lastProblem = nil
            store.save(r)
        }
        reload()
        pump()
    }

    /// A copy removed on the web is forgotten here. Nothing changes when the service cannot say.
    func reconcile() async {
        guard available, let id = account.userID, id == storeAccount, let mine = try? await listMine(), account.userID == id, let store else { return }
        for r in store.load() where !r.jobOpen && r.lastUpdated != nil && r.sessionID.map({ !mine.contains($0) }) == true {
            store.remove(folderPath: r.folderPath)
        }
        reload()
    }

    /// The service says this copy is gone.
    func forgetCopy(_ folderPath: String) {
        store?.remove(folderPath: folderPath)
        reload()
    }

    // MARK: What the person presses

    /// Upload, Upload again and Try again.
    func press(folder: URL, title: String) {
        guard available, let store, account.userID != nil, account.userID == storeAccount else { return }
        var r = store.load().first { $0.folderPath == folder.path } ?? ShareRecord(folderPath: folder.path, title: title)
        r.title = title
        r.jobOpen = true
        r.paused = nil
        r.lastProblem = nil
        r.stopped = false
        store.save(r)
        changedFolders.remove(folder.path)
        reload()
        pump()
    }

    func pause(_ folderPath: String) {
        update(folderPath) { $0.paused = true }
        if active?.folderPath == folderPath { stopRunning() }
    }

    func resume(_ folderPath: String) {
        update(folderPath) { $0.paused = nil; $0.lastProblem = nil }
        pump()
    }

    /// A first upload is dropped (WorkDrive's partial folder goes to its Trash); an update leaves the last copy as it was.
    func cancel(_ folderPath: String) {
        if active?.folderPath == folderPath, active?.preparing == nil {
            control?.cancel()           // `ShareEngine` tells the service and settles the record
            task?.cancel()
            wake.release()
            return
        }
        if active?.folderPath == folderPath { stopRunning() }
        guard let store, var r = store.load().first(where: { $0.folderPath == folderPath }) else { return }
        r.jobOpen = false
        r.paused = nil
        r.lastProblem = nil
        r.stopped = true
        if r.lastUpdated == nil { store.remove(folderPath: folderPath) } else { store.save(r) }
        reload()
        if let id = r.sessionID, account.signedIn {
            let service = self.service
            Task { _ = try? await service.cancelUpload(sessionID: id) }
        }
    }

    private func update(_ folderPath: String, _ change: (inout ShareRecord) -> Void) {
        guard let store, var r = store.load().first(where: { $0.folderPath == folderPath }) else { return }
        change(&r)
        store.save(r)
        reload()
    }

    // MARK: Recording comes first

    func setRecording(_ on: Bool) {
        guard on != recording else { return }
        recording = on
        if on { stopRunning() } else { pump() }
    }

    /// The recording was moved to the Trash: its upload waits.
    func sessionTrashed(_ folderPath: String) {
        if record(folderPath)?.jobOpen == true { pause(folderPath) }
    }

    /// Stops the running job without telling the service: it is carried on later.
    private func stopRunning() {
        control?.suspend()
        task?.cancel()
        wake.release()
    }

    // MARK: Hiding

    /// A camera or screen was hidden or shown: a running upload of it starts over, so that nothing hidden goes up.
    func hiddenChanged(_ folderPath: String) {
        if active?.folderPath == folderPath { stopRunning() }
        Task { await checkChanged(folderPath) }
    }

    // MARK: Changed since upload

    func checkChanged(_ folderPath: String) async {
        guard let r = record(folderPath), !r.jobOpen, r.lastUpdated != nil else { changedFolders.remove(folderPath); return }
        let uploaded = r.uploaded
        let changed = await Task.detached(priority: .utility) {
            let folder = URL(fileURLWithPath: folderPath)
            return ShareScanner.changed(folder: folder, since: uploaded, skip: Set(LabWebCopies.pathsNotToUpload(session: folder)))
        }.value
        if changed { changedFolders.insert(folderPath) } else { changedFolders.remove(folderPath) }
    }

    // MARK: Running

    /// Starts the next job, if one may go.
    private func pump() {
        guard available, task == nil, !recording, let id = account.userID, id == storeAccount, let store,
              let next = store.load().first(where: { $0.jobOpen && !$0.stopped && $0.paused != true && $0.lastProblem == nil }) else { return }
        let control = TransferControl()
        self.control = control
        active = LabActiveUpload(folderPath: next.folderPath, preparing: 0)
        let profile = account.profile
        let identity = ShareIdentity(name: profile?.name ?? "", zuid: id, version: LabService.appVersion)
        wake.hold()
        task = Task { [weak self] in
            await self?.run(next.folderPath, store: store, control: control, identity: identity)
            guard let self else { return }
            self.wake.release()
            self.task = nil
            self.control = nil
            self.active = nil
            self.reload()
            self.pump()
        }
    }

    private func run(_ folderPath: String, store: ShareRecordStore, control: TransferControl, identity: ShareIdentity) async {
        let folder = URL(fileURLWithPath: folderPath)
        do {
            guard ShareEngine.hasFolder(folderPath) else { throw ShareProblem.other(ShareEngine.folderGoneLine) }
            // What is hidden as this run begins: a choice made during it puts the run aside.
            let views: @Sendable () -> [String: LabTakeView]? = {
                LabSessionStore(root: folder.deletingLastPathComponent()).file(in: folder.lastPathComponent)?.takeViews
            }
            let hidden = views()
            try await webCopies.prepare(session: folder) { [weak self] fraction in
                Task { @MainActor in
                    if self?.active?.folderPath == folderPath, self?.active?.preparing != nil { self?.active?.preparing = fraction }
                }
            }
            try Task.checkCancellation()
            var (scan, skip) = await Task.detached(priority: .utility) {
                let skip = Set(LabWebCopies.pathsNotToUpload(session: folder))
                return (ShareScanner.scan(folder: folder, skip: skip), skip)
            }.value
            scan.lengthSeconds = Self.lengthSeconds(folder: folder)
            try Task.checkCancellation()
            guard let record = store.load().first(where: { $0.folderPath == folderPath }), record.jobOpen, record.paused != true else { return }
            active = LabActiveUpload(folderPath: folderPath, total: scan.totalBytes)
            let engine = ShareEngine(client: drive, service: service, store: store, sleep: sleep)
            _ = try await engine.run(record: record, scan: scan, identity: identity, control: control, skip: skip,
                                     stillCurrent: { views() == hidden }) { [weak self] p in
                Task { @MainActor in
                    guard let self, self.active?.folderPath == folderPath, self.active?.preparing == nil else { return }
                    self.active?.done = max(self.active?.done ?? 0, p.doneBytes)
                    self.active?.total = p.totalBytes
                }
            }
            changedFolders.remove(folderPath)
        } catch is CancellationError {
            // Paused, canceled or put aside: the record already says which.
        } catch {
            failed(folderPath, ShareProblemRules.map(error: error), store: store, stopped: control.isCancelled)
        }
    }

    private func failed(_ folderPath: String, _ problem: ShareProblem, store: ShareRecordStore, stopped: Bool) {
        if stopped { return }
        guard var r = store.load().first(where: { $0.folderPath == folderPath }) else { return }
        switch problem {
        case .signedOut:
            r.lastProblem = nil         // it goes on once its account is back
        case .accessRemoved:
            // The copy or its session is gone: the next try starts a new one.
            r.forgetCopy()
            r.lastProblem = "The copy in WorkDrive is gone. Try again to upload it anew."
        default:
            r.lastProblem = problem.message
        }
        store.save(r)
        if problem == .notConnected || problem == .reconnect { needsConnection() }
    }

    /// The longest take, from `lab-web.json` (nil when it is not there).
    nonisolated static func lengthSeconds(folder: URL) -> Double? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("lab-web.json")),
              let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let takes = o["takes"] as? [[String: Any]] else { return nil }
        return takes.compactMap { ($0["seconds"] as? NSNumber)?.doubleValue }.max()
    }
}
