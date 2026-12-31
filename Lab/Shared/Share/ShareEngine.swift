//
//  ShareEngine.swift
//
//  Lab's copy of App/Share/ShareEngine.swift: scan a session folder into a package, work out what has to go, and upload it
//  file by file to the owner's own WorkDrive, resuming where an earlier run stopped, the manifest last, then commit.
//  It talks to `WorkDriveClient` and `PackageService` only, so the tests run it against in-memory fakes. Cut from the
//  original: sharing with people during the upload (Lab shares from its own sheet), edited rooms recordings, reactions,
//  posters from memory, media outside the folder, renders. Foundation only.
//
import Foundation

// MARK: - Where records live

protocol ShareRecordStore: AnyObject {
    func load() -> [ShareRecord]
    func save(_ record: ShareRecord)
    func remove(folderPath: String)
}

/// One account's records (`Application Support/Greenroom Lab/Sharing/shares-<account>.json`), replaced atomically; a
/// damaged file reads as empty.
final class FileShareStore: ShareRecordStore {
    private let url: URL
    private let lock = NSLock()
    init(url: URL) { self.url = url }

    func load() -> [ShareRecord] {
        lock.lock(); defer { lock.unlock() }
        return read()
    }

    private func read() -> [ShareRecord] {
        guard let d = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([ShareRecord].self, from: d)) ?? []
    }

    private func write(_ list: [ShareRecord]) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let e = JSONEncoder(); e.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let d = try? e.encode(list) { try? d.write(to: url, options: .atomic) }
    }

    func save(_ record: ShareRecord) {
        lock.lock(); defer { lock.unlock() }
        var list = read()
        if let i = list.firstIndex(where: { $0.folderPath == record.folderPath }) { list[i] = record } else { list.append(record) }
        write(list)
    }

    func remove(folderPath: String) {
        lock.lock(); defer { lock.unlock() }
        write(read().filter { $0.folderPath != folderPath })
    }
}

// MARK: - Scan

/// A session folder as a package: every file with its size and hash, and where its bytes are.
struct ShareScan {
    var files: [ShareFile] = []
    var sources: [String: URL] = [:]
    var lengthSeconds: Double?
    /// The session folder was not there when it was read: the list says nothing about what was deleted.
    var folderGone = false
    var totalBytes: Int64 { files.reduce(0) { $0 + $1.size } }
}

enum ShareScanner {
    /// The files that go, by their path from the folder, with their sizes.
    private static func walk(_ folder: URL, skip: Set<String>, fm: FileManager) -> [(path: String, url: URL, size: Int64)] {
        let base = folder.standardizedFileURL.resolvingSymlinksInPath()
        guard let walker = fm.enumerator(at: base, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                                         options: [.skipsHiddenFiles]) else { return [] }
        var out: [(String, URL, Int64)] = []
        for case let url as URL in walker {
            let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard v?.isRegularFile == true else { continue }
            let rel = url.standardizedFileURL.resolvingSymlinksInPath().pathComponents.dropFirst(base.pathComponents.count).joined(separator: "/")
            guard ShareIncludeRules.decide(rel) == .include, !skip.contains(rel) else { continue }
            out.append((rel, url, Int64(v?.fileSize ?? 0)))
        }
        return out
    }

    /// `skip` is what must not be sent (hidden layers: `LabWebCopies.pathsNotToUpload`).
    static func scan(folder: URL, skip: Set<String> = [], fm: FileManager = .default) -> ShareScan {
        var scan = ShareScan()
        scan.folderGone = !ShareEngine.hasFolder(folder.path)
        for f in walk(folder, skip: skip, fm: fm) {
            scan.files.append(ShareFile(path: f.path, size: f.size, hash: hash(f.url, size: f.size)))
            scan.sources[f.path] = f.url
        }
        scan.files.sort { $0.path < $1.path }
        return scan
    }

    /// A quick size for the Upload sheet: no hashing, no reading. Copies made for the web are not there yet and not counted.
    static func estimate(folder: URL, skip: Set<String> = [], fm: FileManager = .default) -> Int64 {
        walk(folder, skip: skip, fm: fm).filter { !ShareIncludeRules.isMadeForWeb($0.path) }.reduce(0) { $0 + $1.size }
    }

    /// Whether the recording is not what `uploaded` holds: something new, changed or gone. The copies made for the web and
    /// the manifest are left out, except that a copy which may no longer be sent, or is no longer here, is a change.
    static func changed(folder: URL, since uploaded: [ShareFile], skip: Set<String> = [], fm: FileManager = .default) -> Bool {
        guard ShareEngine.hasFolder(folder.path) else { return false }
        if uploaded.contains(where: { f in
            skip.contains(f.path) || (ShareIncludeRules.isMadeForWeb(f.path) && !fm.fileExists(atPath: folder.appendingPathComponent(f.path).path))
        }) { return true }
        let own = { (path: String) in path != ShareManifest.fileName && !ShareIncludeRules.isMadeForWeb(path) }
        let now = walk(folder, skip: skip, fm: fm).filter { own($0.path) }
        let then = Dictionary(uploaded.filter { own($0.path) }.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        if now.count != then.count { return true }
        return now.contains { f in
            guard let old = then[f.path], old.size == f.size else { return true }
            return old.hash != hash(f.url, size: f.size)
        }
    }

    static func hash(_ url: URL, size: Int64) -> String {
        guard let h = try? FileHandle(forReadingFrom: url) else { return "unreadable" }
        defer { try? h.close() }
        var chunks: [Data] = []
        for r in ShareHash.ranges(size: size) {
            try? h.seek(toOffset: UInt64(r.lowerBound))
            chunks.append((try? h.read(upToCount: Int(r.count))) ?? Data())
        }
        return ShareHash.digest(size: size, chunks: chunks)
    }
}

// MARK: - Upload

struct ShareProgress: Equatable {
    var doneBytes: Int64
    var totalBytes: Int64
    var currentName: String
    var fraction: Double { ShareProgressRules.fraction(done: doneBytes, total: totalBytes) }
}

struct ShareIdentity: Equatable {
    var name: String
    var zuid: String
    var version: String
}

final class ShareEngine {
    private let client: WorkDriveClient
    private let service: PackageService
    private let store: ShareRecordStore
    private let now: () -> Date
    private let sleep: (TimeInterval) async -> Void

    init(client: WorkDriveClient, service: PackageService, store: ShareRecordStore, now: @escaping () -> Date = Date.init,
         sleep: @escaping (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }) {
        self.client = client; self.service = service; self.store = store; self.now = now; self.sleep = sleep
    }

    /// Lab's own folder in My Folders, beside Greenroom's "Greenroom", never inside it (LW1).
    static let rootFolderName = "Greenroom Lab"
    static let folderGoneLine = "This recording is not on this Mac now, so its copy in WorkDrive was left as it is."

    /// False for a folder trashed or moved away, or on a drive that is not connected.
    static func hasFolder(_ path: String) -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) && isFolder.boolValue
    }

    /// Before anything is removed: a folder that is gone is not a folder whose files were deleted.
    private func needFolder(_ record: ShareRecord, _ scan: ShareScan) throws {
        if scan.folderGone || !Self.hasFolder(record.folderPath) { throw ShareProblem.other(Self.folderGoneLine) }
    }

    /// Uploads what is new or changed, writes the manifest last, then commits the package to the service.
    /// Throws `ShareProblem` (the record keeps what was done, so the next call carries on) or `CancellationError`.
    /// `skip` is what `scan` left out because it is hidden. `stillCurrent` is asked before each file, the manifest and
    /// the commit: false (something was hidden or shown since the scan) puts the job aside, to be scanned again.
    func run(record start: ShareRecord, scan: ShareScan, identity: ShareIdentity, control: TransferControl,
             skip: Set<String> = [], stillCurrent: @escaping () -> Bool = { true },
             progress: @escaping @Sendable (ShareProgress) -> Void) async throws -> ShareRecord {
        var record = start
        record.jobOpen = true
        record.lastProblem = nil
        record.stopped = false
        store.save(record)
        // `begun`: the service knows this upload started, so a cancel or failure must be told to it.
        var begun = false
        let reporter = ProgressReporter(service: service, now: now)
        do {
            try needFolder(record, scan)
            let sessionID = try await ensureSession(&record, length: scan.lengthSeconds)
            try Task.checkCancellation()
            let folderID = try await ensureFolder(&record)
            let cloud = try await cloudManifest(folderID: folderID, control: control)
            let plan = ShareDiffRules.plan(uploaded: ShareDiffRules.base(cloud: cloud?.files, record: record.uploaded), current: scan.files)
            // What the cloud already holds as it is now counts as uploaded (the commit names the manifest, video and poster).
            for f in plan.unchanged where !record.uploaded.contains(where: { $0.path == f.path }) { record.uploaded.append(f) }
            let total = plan.uploadBytes
            try Task.checkCancellation()
            do { try await service.beginUpload(sessionID: sessionID, folderID: folderID, totalBytes: total) }
            catch { throw ShareProblemRules.map(error: error) }
            begun = true
            func checkCurrent() throws {
                guard stillCurrent() else { control.suspend(); throw CancellationError() }
            }
            try await removeWithheld(record, scan: scan, skip: skip, root: folderID)
            reporter.start(sessionID: sessionID, total: total)
            progress(ShareProgress(doneBytes: 0, totalBytes: total, currentName: ""))
            var done: Int64 = 0
            for file in plan.upload {
                if control.isCancelled { throw CancellationError() }
                try Task.checkCancellation()
                try checkCurrent()
                let parent = try await ensureSubfolders(&record, path: file.path, root: folderID)
                let base = done
                let item = try await uploadWithRetry(file, scan: scan, parent: parent, record: record, control: control) { sent in
                    progress(ShareProgress(doneBytes: base + min(sent, file.size), totalBytes: total, currentName: file.path))
                    reporter.report(done: base + min(sent, file.size))
                }
                done += file.size
                reporter.report(done: done)
                record.uploaded.removeAll { $0.path == file.path }
                record.uploaded.append(file)
                if !item.id.isEmpty { record.remoteFileIDs[file.path] = item.id }
                persist(&record)
                progress(ShareProgress(doneBytes: done, totalBytes: total, currentName: file.path))
            }
            try needFolder(record, scan)
            for path in plan.remove {
                if let id = record.remoteFileIDs[path] { try? await client.trash(id: id) }
                record.uploaded.removeAll { $0.path == path }
                record.remoteFileIDs[path] = nil
            }
            let first = !record.uploaded.contains { $0.path == ShareManifest.fileName }
            if !plan.isEmpty || first || cloud?.title != record.title
                || cloud?.files.sorted(by: { $0.path < $1.path }) != scan.files.sorted(by: { $0.path < $1.path }) {
                try checkCurrent()
                try await writeManifest(&record, scan: scan, identity: identity, parent: folderID)
            }
            // Ready is only ever set by this call, after everything is in WorkDrive; the service checks WorkDrive first.
            let commit = CloudCommitRules.make(uploaded: record.uploaded, ids: record.remoteFileIDs, folderID: folderID,
                                               lengthSeconds: scan.lengthSeconds, title: record.title)
            if control.isCancelled { throw CancellationError() }
            try Task.checkCancellation()
            try checkCurrent()
            do { try await service.commitUpload(sessionID: sessionID, commit: commit) }
            catch { throw ShareProblemRules.map(error: error) }
            record.jobOpen = false
            record.lastUpdated = now()
            persist(&record)
            return record
        } catch is CancellationError {
            await canceled(&record, begun: begun, control: control)
            throw CancellationError()
        } catch {
            let problem = ShareProblemRules.map(error: error)
            if control.isCancelled || Task.isCancelled { await canceled(&record, begun: begun, control: control); throw CancellationError() }
            if begun, let id = record.sessionID, !problem.isRetryable, problem != .signedOut { await reporter.fail(sessionID: id) }
            // Signed out is not the upload's fault: it goes on once its account is back.
            record.lastProblem = problem == .signedOut ? nil : problem.message
            persist(&record)
            throw problem
        }
    }

    /// The person canceled: tell the service (it forgets a first upload and trashes its partial folder, or keeps the previous
    /// version live for an update), and make this Mac's record agree. Runs apart from the canceled task, so the call is not cut off.
    private func canceled(_ record: inout ShareRecord, begun: Bool, control: TransferControl) async {
        // Suspended (paused, a recording started, the account left, the app is stopping it): nothing is told to the service
        // and the job stays open.
        if control.isSuspended { record.jobOpen = true; record.stopped = false; persist(&record); return }
        record.jobOpen = false
        record.stopped = true
        if let id = record.sessionID, record.lastUpdated == nil || begun {
            let service = self.service
            let removed = await Task.detached { (try? await service.cancelUpload(sessionID: id)) ?? false }.value
            if removed {
                // Nothing finished was ever there: forget the upload entirely.
                store.remove(folderPath: record.folderPath)
                record.forgetCopy()
                return
            }
        }
        persist(&record)
    }

    /// Saves the job's progress. A record that was removed meanwhile stays removed; a pause pressed meanwhile stands.
    private func persist(_ record: inout ShareRecord) {
        guard let latest = store.load().first(where: { $0.folderPath == record.folderPath }) else { return }
        record.paused = latest.paused
        store.save(record)
    }

    // MARK: pieces

    /// Takes out of WorkDrive what may no longer be there: a hidden file, and any copy made for the web that the package
    /// does not list. It goes by what WorkDrive holds, not by the record, so that a send that was cut off is caught too.
    /// A removal that fails stops the upload.
    private func removeWithheld(_ record: ShareRecord, scan: ShareScan, skip: Set<String>, root: String) async throws {
        let keep = Set(scan.files.map(\.path))
        let folders = [("", root)] + record.remoteFolders.sorted { $0.key < $1.key }.map { ($0.key + "/", $0.value) }
        for (prefix, id) in folders {
            let web = prefix.hasPrefix("web/")
            guard web || prefix.isEmpty || skip.contains(where: { $0.hasPrefix(prefix) }) else { continue }
            do {
                for item in try await client.listChildren(folderID: id) where !item.isFolder {
                    let path = prefix + item.name
                    guard !keep.contains(path), skip.contains(path) || (ShareIncludeRules.isMadeForWeb(path)) else { continue }
                    try await client.trash(id: item.id)
                }
            } catch {
                let problem = ShareProblemRules.map(error: error)
                if problem != .accessRemoved { throw problem }
            }
        }
    }

    /// The manifest the cloud copy holds now; nil when there is none or it cannot be read (then it is written again).
    private func cloudManifest(folderID: String, control: TransferControl) async throws -> ShareManifest? {
        do {
            guard let item = try await client.listChildren(folderID: folderID).first(where: { !$0.isFolder && $0.name == ShareManifest.fileName }) else { return nil }
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent("manifest-\(UUID().uuidString).json")
            defer { try? FileManager.default.removeItem(at: temp) }
            _ = try await client.download(id: item.id, to: temp, resumeFrom: 0, control: control, progress: { _ in })
            return (try? Data(contentsOf: temp)).flatMap(ShareManifestCoding.decode)
        } catch is CancellationError { throw CancellationError() }
        catch { throw ShareProblemRules.map(error: error) }
    }

    /// The session on the service for this local recording: found or made once, then remembered.
    private func ensureSession(_ record: inout ShareRecord, length: Double?) async throws -> String {
        if let id = record.sessionID { return id }
        let key = CarrierRules.packageKey(folderName: (record.folderPath as NSString).lastPathComponent)
        let started = (try? URL(fileURLWithPath: record.folderPath).resourceValues(forKeys: [.creationDateKey]))?.creationDate
        let id: String
        do { id = try await service.createPackage(key: key, title: record.title, lengthSeconds: length, started: started) }
        catch { throw ShareProblemRules.map(error: error) }
        record.sessionID = id
        persist(&record)
        return id
    }

    private func ensureFolder(_ record: inout ShareRecord) async throws -> String {
        if let id = record.remoteFolderID { return id }
        let mine = try await client.myFoldersID()
        let root: String
        if let existing = try await client.listChildren(folderID: mine).first(where: { $0.isFolder && $0.name == Self.rootFolderName }) {
            root = existing.id
        } else {
            root = try await client.createFolder(name: Self.rootFolderName, parentID: mine).id
        }
        let name = ShareSizeRules.shareName(title: (record.folderPath as NSString).lastPathComponent)
        let id: String
        if let existing = try await client.listChildren(folderID: root).first(where: { $0.isFolder && $0.name == name }) {
            id = existing.id
        } else {
            id = try await client.createFolder(name: name, parentID: root).id
        }
        record.remoteFolderID = id
        persist(&record)
        return id
    }

    private func ensureSubfolders(_ record: inout ShareRecord, path: String, root: String) async throws -> String {
        var parent = root
        var built = ""
        for part in path.split(separator: "/").dropLast() {
            built += (built.isEmpty ? "" : "/") + part
            if let id = record.remoteFolders[built] { parent = id; continue }
            let existing = try await client.listChildren(folderID: parent).first { $0.isFolder && $0.name == String(part) }
            let id: String
            if let existing { id = existing.id } else { id = try await client.createFolder(name: String(part), parentID: parent).id }
            record.remoteFolders[built] = id
            persist(&record)
            parent = id
        }
        return parent
    }

    private func uploadWithRetry(_ file: ShareFile, scan: ShareScan, parent: String, record: ShareRecord, control: TransferControl,
                                 progress: @escaping @Sendable (Int64) -> Void) async throws -> WDItem {
        var overwrite = record.remoteFileIDs[file.path] != nil || record.uploaded.contains { $0.path == file.path }
        let name = (file.path as NSString).lastPathComponent
        var attempt = 0
        while true {
            try Task.checkCancellation()
            if control.isCancelled { throw CancellationError() }
            do {
                guard let url = scan.sources[file.path], FileManager.default.fileExists(atPath: url.path) else {
                    throw ShareProblem.other("A file went missing during the upload: \(name).")
                }
                return try await client.upload(fileURL: url, name: name, parentID: parent, overwrite: overwrite, control: control, progress: progress)
            } catch {
                if control.isCancelled || error is CancellationError { throw CancellationError() }
                let problem = ShareProblemRules.map(error: error)
                if problem == .nameExists, !overwrite { overwrite = true; continue }
                guard problem.isRetryable, attempt < ShareProblemRules.maxAttempts else { throw problem }
                attempt += 1
                await sleep(ShareProblemRules.backoff(attempt: attempt))
            }
        }
    }

    private func writeManifest(_ record: inout ShareRecord, scan: ShareScan, identity: ShareIdentity, parent: String) async throws {
        let stamp = ShareManifestCoding.iso(now())
        if record.created.isEmpty { record.created = stamp }
        let manifest = ShareManifest(greenroomVersion: identity.version, title: record.title, sharerName: identity.name,
                                     sharerZuid: identity.zuid, created: record.created, updated: stamp,
                                     lengthSeconds: scan.lengthSeconds, files: scan.files)
        let data = try ShareManifestCoding.encode(manifest)
        var overwrite = record.remoteFileIDs[ShareManifest.fileName] != nil
        var attempt = 0
        while true {
            do {
                let item = try await client.upload(data: data, name: ShareManifest.fileName, parentID: parent, overwrite: overwrite)
                if !item.id.isEmpty { record.remoteFileIDs[ShareManifest.fileName] = item.id }
                record.uploaded.removeAll { $0.path == ShareManifest.fileName }
                record.uploaded.append(ShareFile(path: ShareManifest.fileName, size: Int64(data.count), hash: ShareHash.digest(of: data)))
                persist(&record)
                return
            } catch {
                let p = ShareProblemRules.map(error: error)
                // A manifest of an earlier, interrupted run is in the way: put a new top version over it.
                if p == .nameExists, !overwrite { overwrite = true; continue }
                guard p.isRetryable, attempt < ShareProblemRules.maxAttempts else { throw p }
                attempt += 1
                await sleep(ShareProblemRules.backoff(attempt: attempt))
            }
        }
    }
}

extension ShareManifest {
    /// The manifest as listed in a record: what the package contains.
    init(greenroomVersion: String, title: String, sharerName: String, sharerZuid: String, created: String, updated: String,
         lengthSeconds: Double?, files: [ShareFile]) {
        self.init()
        self.greenroomVersion = greenroomVersion; self.title = title; self.sharerName = sharerName; self.sharerZuid = sharerZuid
        self.created = created; self.updated = updated; self.lengthSeconds = lengthSeconds; self.files = files
    }
}

/// Tells the service how far an upload got: at most every few seconds and only when the percent moved (`CloudProgressRules`).
/// Best effort: a failed call is ignored (a silent upload simply reads as stale on the service after ten minutes).
final class ProgressReporter: @unchecked Sendable {
    private let service: PackageService
    private let now: () -> Date
    private let lock = NSLock()
    private var sessionID: String?
    private var total: Int64 = 0
    private var lastAt: Date?
    private var lastPercent: Int?

    init(service: PackageService, now: @escaping () -> Date) { self.service = service; self.now = now }

    func start(sessionID: String, total: Int64) {
        lock.lock(); self.sessionID = sessionID; self.total = total; lastAt = now(); lastPercent = 0; lock.unlock()
    }

    func report(done: Int64) {
        lock.lock()
        guard let id = sessionID, total > 0 else { lock.unlock(); return }
        let pct = CloudProgressRules.percent(done: done, total: total)
        let t = now()
        guard CloudProgressRules.shouldSend(lastAt: lastAt, lastPercent: lastPercent, now: t, percent: pct) else { lock.unlock(); return }
        lastAt = t; lastPercent = pct
        let total = self.total
        lock.unlock()
        let service = self.service
        Task.detached { try? await service.reportProgress(sessionID: id, doneBytes: done, totalBytes: total) }
    }

    func fail(sessionID id: String) async {
        let service = self.service
        await Task.detached { try? await service.failUpload(sessionID: id) }.value
    }
}
