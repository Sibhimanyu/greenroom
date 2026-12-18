//
//  ShareEngine.swift
//  Greenroom
//
//  Sharer side, without any UI (docs/specs/workdrive-sharing.md W10 to W27, W70 to W79): scan a session folder into a
//  package, work out what an update has to upload, and upload it file by file to the sharer's own WorkDrive, resuming where
//  an earlier run stopped. The people it is shared with are told to the Greenroom service (`PackageService`), never to
//  WorkDrive. It talks to `WorkDriveClient` and `PackageService` only, so the tests run it against in-memory fakes.
//  Foundation only.
//
import Foundation

// MARK: - Where records live

protocol ShareRecordStore: AnyObject {
    func load() -> [ShareRecord]
    func save(_ record: ShareRecord)
    func remove(folderPath: String)
}

/// `Application Support/Greenroom/Sharing/shares.json`, replaced atomically; a damaged file reads as empty.
final class FileShareStore: ShareRecordStore {
    private let url: URL
    private let lock = NSLock()
    init(url: URL) { self.url = url }

    static var standardURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Greenroom/Sharing/shares.json")
    }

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

/// A session folder as a package: every file with its size and hash, and where its bytes come from.
struct ShareScan {
    enum Source { case file(URL), data(Data) }
    var files: [ShareFile] = []
    var sources: [String: Source] = [:]
    var copies: [MediaCopy] = []
    /// Files the edit uses that are no longer on this Mac.
    var missing: [String] = []
    var lengthSeconds: Double?
    var totalBytes: Int64 { files.reduce(0) { $0 + $1.size } }
}

enum ShareScanner {
    /// Files whose JSON may name media: saved versions and the edit document.
    static func mayNameMedia(_ path: String) -> Bool { path.hasSuffix(".version.json") || path.hasSuffix(".edit.json") }

    static func scan(folder: URL, options: ShareOptions, fm: FileManager = .default) -> ShareScan {
        var scan = ShareScan()
        let base = folder.standardizedFileURL
        guard let walker = fm.enumerator(at: base, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                                         options: [.skipsHiddenFiles]) else { return scan }
        var copyPaths: [MediaCopy] = []
        for case let url as URL in walker {
            let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard v?.isRegularFile == true else { continue }
            let rel = url.standardizedFileURL.pathComponents.dropFirst(base.pathComponents.count).joined(separator: "/")
            guard ShareIncludeRules.decide(rel, options: options) == .include else { continue }
            let size = Int64(v?.fileSize ?? 0)
            if mayNameMedia(rel), size < 8 << 20, let data = try? Data(contentsOf: url),
               let r = SharePathRules.rewrite(data, sessionFolder: base), r.changed {
                scan.files.append(ShareFile(path: rel, size: Int64(r.data.count), hash: ShareHash.digest(of: r.data)))
                scan.sources[rel] = .data(r.data)
                for c in r.copies where !copyPaths.contains(c) { copyPaths.append(c) }
                continue
            }
            scan.files.append(ShareFile(path: rel, size: size, hash: hash(url, size: size)))
            scan.sources[rel] = .file(url)
        }
        for c in copyPaths {
            let url = URL(fileURLWithPath: c.original)
            guard let a = try? fm.attributesOfItem(atPath: url.path), let size = (a[.size] as? NSNumber)?.int64Value else {
                scan.missing.append((c.original as NSString).lastPathComponent)
                continue
            }
            scan.copies.append(c)
            scan.files.append(ShareFile(path: c.shared, size: size, hash: hash(url, size: size)))
            scan.sources[c.shared] = .file(url)
        }
        scan.files.sort { $0.path < $1.path }
        return scan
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
    var paused = false
    var fraction: Double { ShareProgressRules.fraction(done: doneBytes, total: totalBytes) }
}

struct ShareIdentity: Equatable {
    var name: String
    var zuid: String
    var greenroomVersion: String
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

    static let rootFolderName = "Greenroom"

    /// Uploads what is new or changed, writes the manifest last, publishes the package to the service, then shares with
    /// anyone not yet shared with (by email, in Greenroom).
    /// Throws `ShareProblem` (the record keeps what was done, so the next call carries on) or `CancellationError`.
    func run(record start: ShareRecord, scan: ShareScan, identity: ShareIdentity, control: TransferControl,
             shouldPause: @escaping () -> Bool, progress: @escaping @Sendable (ShareProgress) -> Void) async throws -> ShareRecord {
        var record = start
        record.jobOpen = true
        record.lastProblem = nil
        record.stopped = false
        store.save(record)
        do {
            if !scan.missing.isEmpty { throw ShareProblem.other(SharePathRules.missingLine(scan.missing)) }
            let sessionID = try await ensureSession(&record, length: scan.lengthSeconds)
            let folderID = try await ensureFolder(&record)
            let plan = ShareDiffRules.plan(uploaded: record.uploaded.filter { $0.path != ShareManifest.fileName }, current: scan.files)
            let total = plan.uploadBytes
            var done: Int64 = 0
            for file in plan.upload {
                try await waitWhilePaused(shouldPause, control: control, progress: progress, done: done, total: total, name: file.path)
                try Task.checkCancellation()
                let parent = try await ensureSubfolders(&record, path: file.path, root: folderID)
                let base = done
                let item = try await uploadWithRetry(file, scan: scan, parent: parent, record: record, control: control) { sent in
                    progress(ShareProgress(doneBytes: base + sent, totalBytes: total, currentName: file.path))
                }
                done += file.size
                record.uploaded.removeAll { $0.path == file.path }
                record.uploaded.append(file)
                if !item.id.isEmpty { record.remoteFileIDs[file.path] = item.id }
                store.save(record)
                progress(ShareProgress(doneBytes: done, totalBytes: total, currentName: file.path))
            }
            for path in plan.remove {
                if let id = record.remoteFileIDs[path] { try? await client.trash(id: id) }
                record.uploaded.removeAll { $0.path == path }
                record.remoteFileIDs[path] = nil
            }
            let first = record.lastUpdated == nil && !record.uploaded.contains { $0.path == ShareManifest.fileName }
            if !plan.isEmpty || first || record.sharedWith.isEmpty {
                try await writeManifest(&record, scan: scan, identity: identity, parent: folderID)
            }
            let publishedBytes = record.uploaded.reduce(Int64(0)) { $0 + $1.size }
            do { try await service.publish(sessionID: sessionID, folderID: folderID, size: publishedBytes, lengthSeconds: scan.lengthSeconds, title: record.title) }
            catch { throw ShareProblemRules.map(error: error) }
            let newcomers = record.recipients.filter { r in !record.sharedWith.contains { $0.caseInsensitiveCompare(r) == .orderedSame } }
            for email in newcomers {
                do { try await service.share(sessionID: sessionID, email: email, role: ShareStatusRules.role(for: email, in: record)) }
                catch { throw ShareProblemRules.map(error: error) }
                record.sharedWith.append(email)
                store.save(record)
            }
            record.jobOpen = false
            record.lastUpdated = now()
            store.save(record)
            return record
        } catch is CancellationError {
            record.jobOpen = false
            record.stopped = true
            store.save(record)
            throw CancellationError()
        } catch {
            let problem = ShareProblemRules.map(error: error)
            if control.isCancelled { record.jobOpen = false; record.stopped = true; store.save(record); throw CancellationError() }
            record.lastProblem = problem.message
            store.save(record)
            throw problem
        }
    }

    // MARK: pieces

    /// The library session on the service for this local session: found or made once, then remembered.
    private func ensureSession(_ record: inout ShareRecord, length: Double?) async throws -> String {
        if let id = record.sessionID { return id }
        let key = CarrierRules.packageKey(folderName: (record.folderPath as NSString).lastPathComponent)
        let id: String
        do { id = try await service.createPackage(key: key, title: record.title, lengthSeconds: length) }
        catch { throw ShareProblemRules.map(error: error) }
        record.sessionID = id
        store.save(record)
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
        store.save(record)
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
            store.save(record)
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
                switch scan.sources[file.path] {
                case .data(let d)?: return try await client.upload(data: d, name: name, parentID: parent, overwrite: overwrite)
                case .file(let url)?:
                    return try await client.upload(fileURL: url, name: name, parentID: parent, overwrite: overwrite, control: control, progress: progress)
                case nil: throw ShareProblem.other("A file went missing while sharing: \(name).")
                }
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

    private func waitWhilePaused(_ shouldPause: () -> Bool, control: TransferControl, progress: @Sendable (ShareProgress) -> Void,
                                 done: Int64, total: Int64, name: String) async throws {
        while shouldPause() {
            if control.isCancelled { throw CancellationError() }
            progress(ShareProgress(doneBytes: done, totalBytes: total, currentName: name, paused: true))
            await sleep(2)
        }
    }

    private func writeManifest(_ record: inout ShareRecord, scan: ShareScan, identity: ShareIdentity, parent: String) async throws {
        let stamp = ShareManifestCoding.iso(now())
        if record.created.isEmpty { record.created = stamp }
        let manifest = ShareManifest(greenroomVersion: identity.greenroomVersion, title: record.title, sharerName: identity.name,
                                     sharerZuid: identity.zuid, created: record.created, updated: stamp,
                                     includesChat: record.options.includeChat, includesQuestions: record.options.includeQuestions,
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
                store.save(record)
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

    /// Stop sharing: the service ends everyone's access (and, when asked, trashes the copy in the sharer's WorkDrive), and the
    /// record is forgotten. The session folder on this Mac is never touched.
    func stopSharing(_ record: ShareRecord, deleteCopy: Bool) async throws {
        if let id = record.sessionID {
            do { try await service.removePackage(sessionID: id, deleteCopy: deleteCopy) }
            catch { throw ShareProblemRules.map(error: error) }
        } else if deleteCopy, let folder = record.remoteFolderID {
            try await client.trash(id: folder)
        }
        store.remove(folderPath: record.folderPath)
    }
}

extension ShareManifest {
    /// The manifest as listed in a record: what the package contains.
    init(greenroomVersion: String, title: String, sharerName: String, sharerZuid: String, created: String, updated: String,
         includesChat: Bool, includesQuestions: Bool, lengthSeconds: Double?, files: [ShareFile]) {
        self.init()
        self.greenroomVersion = greenroomVersion; self.title = title; self.sharerName = sharerName; self.sharerZuid = sharerZuid
        self.created = created; self.updated = updated; self.includesChat = includesChat; self.includesQuestions = includesQuestions
        self.lengthSeconds = lengthSeconds; self.files = files
    }
}

extension ShareScanner {
    /// A quick size for the Share sheet: no hashing, no reading. Includes `shared-media` copies named by the edits is
    /// not attempted here (they are added at share time), so the number can be a little low.
    static func estimate(folder: URL, options: ShareOptions, fm: FileManager = .default) -> (bytes: Int64, files: Int) {
        let base = folder.standardizedFileURL
        guard let walker = fm.enumerator(at: base, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                                         options: [.skipsHiddenFiles]) else { return (0, 0) }
        var bytes: Int64 = 0, count = 0
        for case let url as URL in walker {
            let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard v?.isRegularFile == true else { continue }
            let rel = url.standardizedFileURL.pathComponents.dropFirst(base.pathComponents.count).joined(separator: "/")
            guard ShareIncludeRules.decide(rel, options: options) == .include else { continue }
            bytes += Int64(v?.fileSize ?? 0); count += 1
        }
        return (bytes, count)
    }
}
