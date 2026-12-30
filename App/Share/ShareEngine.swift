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
    /// A record follows its moved folder in one step, so nothing saved at the same moment is lost.
    func move(folderPath: String, to: String) -> Bool
}

extension ShareRecordStore {
    func move(folderPath: String, to: String) -> Bool {
        guard let list = ShareStatusRules.moved(load(), from: folderPath, to: to),
              let record = list.first(where: { $0.folderPath == to }) else { return false }
        save(record)
        remove(folderPath: folderPath)
        return true
    }
}

/// `Application Support/Greenroom/Sharing/shares.json`, replaced atomically; a damaged file reads as empty.
final class FileShareStore: ShareRecordStore {
    private let url: URL
    private let lock = NSLock()
    init(url: URL) { self.url = url }

    static var standardURL: URL {
        return AppIdentity.supportFolder.appendingPathComponent("Sharing/shares.json")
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

    func move(folderPath: String, to: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard let list = ShareStatusRules.moved(read(), from: folderPath, to: to) else { return false }
        write(list)
        return true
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
    /// An edited rooms recording: the cloud copy is to hold `files` and nothing else (`RoomShareEditedOnly`).
    var editedOnly = false
    /// The session folder was not there when it was read: the list says nothing about what was deleted.
    var folderGone = false
    /// Why nothing of this folder may be sent for now (`RoomShareEditedOnly.hold`): the run stops before it changes anything.
    var held: String?
    /// An edit or version file that is damaged, in words: the media it names can't be told, so a copy already in the
    /// cloud is not updated.
    var damaged: String?
    var totalBytes: Int64 { files.reduce(0) { $0 + $1.size } }

    /// The session's picture (`poster.jpg` at the package root): not a file of the folder, so it comes from memory.
    mutating func addPoster(_ jpeg: Data) {
        let path = CloudCommitRules.posterName
        files.removeAll { $0.path == path }
        files.append(ShareFile(path: path, size: Int64(jpeg.count), hash: ShareHash.digest(of: jpeg)))
        files.sort { $0.path < $1.path }
        sources[path] = .data(jpeg)
    }
}

enum ShareScanner {
    /// Files whose JSON may name media: saved versions and the edit document.
    static func mayNameMedia(_ path: String) -> Bool { path.hasSuffix(".version.json") || path.hasSuffix(".edit.json") }

    static func damagedLine(_ name: String) -> String {
        "\u{201C}\(name)\u{201D} is damaged, so the cloud copy was left as it is. "
            + "Move that file out of the session\u{2019}s folder to update without it; any recordings or music only it uses leave the cloud copy too."
    }

    static func scan(folder: URL, options: ShareOptions, fm: FileManager = .default) -> ShareScan {
        var scan = ShareScan()
        let base = folder.standardizedFileURL
        scan.folderGone = !ShareEngine.hasFolder(base.path)
        scan.held = RoomShareEditedOnly.hold(in: base)
        if let videos = RoomShareEditedOnly.videos(in: base) {
            scan.editedOnly = true
            for url in videos {
                let file = listed(url, in: base)
                scan.files.append(file)
                scan.sources[file.path] = .file(url)
            }
            return scan
        }
        guard let walker = fm.enumerator(at: base, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                                         options: [.skipsHiddenFiles]) else { return scan }
        var copyPaths: [MediaCopy] = []
        for case let url as URL in walker {
            let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
            guard v?.isRegularFile == true else { continue }
            let rel = url.standardizedFileURL.pathComponents.dropFirst(base.pathComponents.count).joined(separator: "/")
            guard ShareIncludeRules.decide(rel, options: options) == .include,
                  !(RoomShareEditedOnly.roomsOn && RoomPrivateLines.holds(url)) else { continue }
            let size = Int64(v?.fileSize ?? 0)
            // Greenroom Rooms: who reacted and whose hand was up stay on this Mac.
            if rel.hasSuffix(".reactions.json"), let data = try? Data(contentsOf: url),
               let list = ReactionLogStore.decodeList(data), let shared = ReactionLogRules.forSharing(list),
               let clean = ReactionLogStore.encodeList(shared) {
                scan.files.append(ShareFile(path: rel, size: Int64(clean.count), hash: ShareHash.digest(of: clean)))
                scan.sources[rel] = .data(clean)
                continue
            }
            // One that cannot be read is not sent as it is: it may hold names.
            if RoomShareEditedOnly.roomsOn, rel.hasSuffix(".reactions.json"),
               (try? Data(contentsOf: url)).flatMap(ReactionLogStore.decodeList) == nil { continue }
            let named = mayNameMedia(rel) && size < 8 << 20
            let data = named ? try? Data(contentsOf: url) : nil
            if named, data.flatMap({ try? JSONSerialization.jsonObject(with: $0) }) == nil {
                scan.damaged = damagedLine(url.lastPathComponent)
            }
            if let data, let r = SharePathRules.rewrite(data, sessionFolder: base), r.changed {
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

    private static func listed(_ url: URL, in base: URL) -> ShareFile {
        let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        let rel = url.standardizedFileURL.pathComponents.dropFirst(base.pathComponents.count).joined(separator: "/")
        return ShareFile(path: rel, size: size, hash: hash(url, size: size))
    }

    /// Greenroom Rooms: whether what may go has changed since the folder was listed. With the rooms interface off this
    /// is false, unless the cloud copy is already an edited one (`RoomShareEditedOnly.videos`).
    static func editedSince(_ scan: ShareScan, folder: URL) -> Bool {
        let base = folder.standardizedFileURL
        if RoomShareEditedOnly.hold(in: base) != nil { return true }
        guard let videos = RoomShareEditedOnly.videos(in: base) else { return false }
        return !scan.editedOnly || videos.map { listed($0, in: base) } != scan.files.filter { $0.path != CloudCommitRules.posterName }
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

    static let rootFolderName = AppIdentity.workDriveFolderName
    static let editedWhileUploadingLine = "This recording was edited while it was uploading, so this upload was not published "
        + "and nobody new was invited. Your edit goes once its video is ready; you can also try again then."
    static let editedBeforeInvitingLine = "This recording was edited while it was uploading, so not everyone was invited. "
        + "The others are invited once your edit is up. Until then, people already invited may see the earlier version."
    static let editNotReadyLine = "The edited video is not ready, so nobody new was invited. They are invited once your edit is up."
    static let editIsElsewhereLine = "The cloud copy holds only an edited video, and this folder does not have that edit, so "
        + "nothing was sent and the cloud copy was left as it is. Send it from the Mac or folder that has the edit."
    static let noVideoYetLine = "The edited video is not ready, so your cloud has no video of this yet."
    static let folderGoneLine = "This session is not on this Mac now, so its cloud copy was left as it is."

    /// False for a folder trashed or moved away, or on a drive that is not connected.
    static func hasFolder(_ path: String) -> Bool {
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) && isFolder.boolValue
    }

    /// Before anything is removed: a folder that is gone is not a folder whose files were deleted.
    private func needFolder(_ record: ShareRecord, _ scan: ShareScan) throws {
        if scan.folderGone || !Self.hasFolder(record.folderPath) { throw ShareProblem.other(Self.folderGoneLine) }
    }

    /// Stops a run whose list is out of date: an edit made since may have removed or hidden what was listed. The edit
    /// is marked as owed (`RoomSender.owedMark`), so it is made and sent.
    private func stopIfEdited(_ scan: ShareScan, _ record: ShareRecord, _ line: String) throws {
        let folder = URL(fileURLWithPath: record.folderPath)
        guard ShareScanner.editedSince(scan, folder: folder) else { return }
        let takes = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                                   options: [.skipsHiddenFiles])) ?? []).filter(RoomShareEditedOnly.isRecording)
        // Only when there is no edited video as the edit is now.
        let meant = takes.count > 1
            ? takes.filter { FileManager.default.fileExists(atPath: RoomSender.editedFile(of: $0).path) } : takes
        if meant.count == 1, let take = meant.first, RoomShareEditedOnly.videos(in: folder)?.isEmpty == true {
            let mark = RoomSender.owedMark(of: take)
            try? FileManager.default.createDirectory(at: mark.deletingLastPathComponent(), withIntermediateDirectories: false)
            if !FileManager.default.fileExists(atPath: mark.path) { try? Data().write(to: mark) }
        }
        throw ShareProblem.other(line)
    }

    /// Uploads what is new or changed, writes the manifest last, publishes the package to the service, then shares with
    /// anyone not yet shared with (by email, in Greenroom).
    /// Throws `ShareProblem` (the record keeps what was done, so the next call carries on) or `CancellationError`.
    func run(record start: ShareRecord, scan listed: ShareScan, identity: ShareIdentity, control: TransferControl,
             shouldPause: @escaping () -> Bool, progress: @escaping @Sendable (ShareProgress) -> Void) async throws -> ShareRecord {
        var record = start
        var scan = listed
        record.jobOpen = true
        record.lastProblem = nil
        record.stopped = false
        if let latest = latest(record) { record.takePeople(from: latest) }
        store.save(record)
        // The service's copy moves pending -> uploading -> ready (package-state.js). `begun`: it knows this upload started, so a
        // cancel or failure must be told to it.
        var begun = false
        let reporter = ProgressReporter(service: service, now: now)
        do {
            try needFolder(record, scan)
            if let why = scan.held { throw ShareProblem.other(RoomShareEditedOnly.said(why, sent: record.lastUpdated != nil)) }
            if !scan.missing.isEmpty { throw ShareProblem.other(SharePathRules.missingLine(scan.missing)) }
            let sessionID = try await ensureSession(&record, length: scan.lengthSeconds)
            let folderID = try await ensureFolder(&record)
            let cloud = try await cloudManifest(folderID: folderID, control: control)
            var held = ShareDiffRules.base(cloud: cloud?.files, record: record.uploaded)
            // Greenroom Rooms: the recording an edited copy was made of has been deleted. Its video comes off first;
            // only then is the folder listed as any other.
            var released = false
            let folderURL = URL(fileURLWithPath: record.folderPath)
            if scan.editedOnly, RoomShareEditedOnly.mayRelease(folderURL) {
                try needFolder(record, scan)
                try await sweep(&record, folder: folderID, under: "", keep: [])
                RoomShareEditedOnly.release(folderURL)
                scan = ShareScanner.scan(folder: folderURL, options: record.options)
                scan.lengthSeconds = nil
                held = []
                released = true
            }
            // Greenroom Rooms: the cloud copy is an edited one and this folder has no such edit (another Mac, or a copy
            // of the folder): the recording would go up beside the edited video.
            if RoomShareEditedOnly.roomsOn, !scan.editedOnly, !released, let cloud,
               cloud.files.allSatisfy({ $0.path == CloudCommitRules.posterName || $0.path.hasPrefix("shared edit/") }) {
                throw ShareProblem.other(Self.editIsElsewhereLine)
            }
            // Before anything changes. A first share has nothing to lose, and goes as it always has.
            if let why = scan.damaged, !held.isEmpty { throw ShareProblem.other(why) }
            // A run that takes a video off has done its work; a copy that never had one is not finished.
            let hadVideo = held.contains(where: RoomSender.isVideo) || record.uploaded.contains(where: RoomSender.isVideo)
            if scan.editedOnly {
                // Out before anything goes up: whatever may not be there, known to the manifest or not.
                let keep = Set(ShareDiffRules.plan(uploaded: held, current: scan.files).unchanged.map(\.path))
                try needFolder(record, scan)
                try await sweep(&record, folder: folderID, under: "", keep: keep)
                RoomShareEditedOnly.noteCloudIsEditedOnly(URL(fileURLWithPath: record.folderPath))
                held = held.filter { keep.contains($0.path) }
            }
            let plan = ShareDiffRules.plan(uploaded: held, current: scan.files)
            // What the cloud already holds as it is now counts as uploaded (the commit names the manifest, the video and the poster).
            for f in plan.unchanged where !record.uploaded.contains(where: { $0.path == f.path }) { record.uploaded.append(f) }
            let total = plan.uploadBytes
            do { try await service.beginUpload(sessionID: sessionID, folderID: folderID, totalBytes: total) }
            catch { throw ShareProblemRules.map(error: error) }
            begun = true
            reporter.start(sessionID: sessionID, total: total)
            var done: Int64 = 0
            for file in plan.upload {
                try await waitWhilePaused(shouldPause, control: control, progress: progress, done: done, total: total, name: file.path)
                try Task.checkCancellation()
                let parent = try await ensureSubfolders(&record, path: file.path, root: folderID)
                let base = done
                let item = try await uploadWithRetry(file, scan: scan, parent: parent, record: record, control: control) { sent in
                    progress(ShareProgress(doneBytes: base + sent, totalBytes: total, currentName: file.path))
                    reporter.report(done: base + sent)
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
            let first = record.lastUpdated == nil && !record.uploaded.contains { $0.path == ShareManifest.fileName }
            // An edited copy holds only the video, so a new name shows nowhere unless the manifest is written for it.
            if !plan.isEmpty || first || record.sharedWith.isEmpty || (scan.editedOnly && cloud?.title != record.title)
                || cloud?.files.sorted(by: { $0.path < $1.path }) != scan.files.sorted(by: { $0.path < $1.path }) {
                try await writeManifest(&record, scan: scan, identity: identity, parent: folderID)
            }
            // Ready is only ever set by this call, after everything is in WorkDrive; the service checks WorkDrive before it agrees.
            let commit = CloudCommitRules.make(uploaded: record.uploaded, ids: record.remoteFileIDs, folderID: folderID,
                                               lengthSeconds: scan.lengthSeconds, title: record.title)
            try stopIfEdited(scan, record, Self.editedWhileUploadingLine)
            do { try await service.commitUpload(sessionID: sessionID, commit: commit) }
            catch { throw ShareProblemRules.map(error: error) }
            // Greenroom Rooms: what the reactions add up to goes with an upload, for the owner\u{2019}s graph.
            if RoomShareEditedOnly.roomsOn, let carrier = service as? CarrierClient {
                await carrier.sendReactionCounts(sessionID: sessionID, folder: folderURL)
            }
            // Who is new is read from the store again just before each share: somebody removed during the upload is not added back.
            if let latest = latest(record) { record.takePeople(from: latest) } else { record.recipients = [] }
            let newcomers = record.recipients.filter { r in !record.sharedWith.contains { $0.caseInsensitiveCompare(r) == .orderedSame } }
            // Nobody is invited to an edited copy while it holds no video.
            if scan.editedOnly, !newcomers.isEmpty, !scan.files.contains(where: { $0.path.hasPrefix("shared edit/") }) {
                record.lastUpdated = now()
                begun = false
                throw ShareProblem.other(RoomShareEditedOnly.ownerIsGone(folderURL) ? RoomShareEditedOnly.goneLine
                                         : Self.editNotReadyLine)
            }
            for email in newcomers {
                if ShareScanner.editedSince(scan, folder: URL(fileURLWithPath: record.folderPath)) {
                    record.lastUpdated = now() // the copy is up
                    begun = false
                    try stopIfEdited(scan, record, Self.editedBeforeInvitingLine)
                }
                guard let now = latest(record), now.recipients.contains(where: { $0.caseInsensitiveCompare(email) == .orderedSame }) else { continue }
                record.takePeople(from: now)
                do {
                    let d = try await service.shareReportingDelivery(sessionID: sessionID, email: email, role: ShareStatusRules.role(for: email, in: record),
                                                                     scope: ShareStatusRules.scope(for: email, in: record), resend: false)
                    if let d { var all = record.deliveries ?? [:]; all[email.lowercased()] = d; record.deliveries = all }
                } catch { throw ShareProblemRules.map(error: error) }
                guard let after = latest(record) else { break }
                let deliveries = record.deliveries
                record.takePeople(from: after); record.deliveries = deliveries
                if !record.sharedWith.contains(where: { $0.caseInsensitiveCompare(email) == .orderedSame }) { record.sharedWith.append(email) }
                store.save(record)
            }
            // A copy that never had a video is published (the web lists it) and is not a finished one.
            if scan.editedOnly, !hadVideo, !scan.files.contains(where: { $0.path.hasPrefix("shared edit/") }) {
                record.lastUpdated = now()
                begun = false
                throw ShareProblem.other(RoomShareEditedOnly.ownerIsGone(folderURL) ? RoomShareEditedOnly.goneLine
                                         : Self.noVideoYetLine)
            }
            record.jobOpen = false
            record.newCopy = nil
            record.lastUpdated = now()
            persist(&record)
            return record
        } catch is CancellationError {
            await canceled(&record, begun: begun, control: control)
            throw CancellationError()
        } catch {
            let problem = ShareProblemRules.map(error: error)
            if control.isCancelled { await canceled(&record, begun: begun, control: control); throw CancellationError() }
            if begun, let id = record.sessionID, !problem.isRetryable { await reporter.fail(sessionID: id) }
            record.lastProblem = problem.message
            persist(&record)
            throw problem
        }
    }

    /// Trashes every file of the cloud folder but the manifest and `keep`. A file that cannot be trashed stops the
    /// run: the copy must not be published as if it were gone.
    private func sweep(_ record: inout ShareRecord, folder: String, under: String, keep: Set<String>) async throws {
        let wanted = Set(keep.map(\.precomposedStringWithCanonicalMapping))
        for item in try await client.listChildren(folderID: folder) {
            let path = under + item.name
            if item.isFolder {
                try await sweep(&record, folder: item.id, under: path + "/", keep: keep)
            } else if path != ShareManifest.fileName && !wanted.contains(path.precomposedStringWithCanonicalMapping) {
                try await client.trash(id: item.id)
                record.uploaded.removeAll { $0.path == path }
                record.remoteFileIDs[path] = nil
                persist(&record)
            }
        }
    }

    /// The person canceled: tell the service (it forgets a first upload and trashes its partial folder, or keeps the previous
    /// version live for an update), and make this Mac's record agree. Runs apart from the canceled task, so the call is not cut off.
    private func canceled(_ record: inout ShareRecord, begun: Bool, control: TransferControl) async {
        // The account left (AM2): nothing is told to the service and the job stays open for its owner.
        if control.isSuspended { record.jobOpen = true; record.stopped = false; persist(&record); return }
        record.jobOpen = false
        record.stopped = true
        if let id = record.sessionID, record.lastUpdated == nil || begun {
            let service = self.service
            let removed = await Task.detached { (try? await service.cancelUpload(sessionID: id)) ?? false }.value
            if removed {
                // Nothing finished was ever there: forget the upload entirely, so the session reads as "on this Mac only".
                store.remove(folderPath: record.folderPath)
                record.sessionID = nil; record.remoteFolderID = nil; record.remoteFolders = [:]; record.uploaded = []; record.remoteFileIDs = [:]
                return
            }
        }
        persist(&record)
    }

    private func latest(_ record: ShareRecord) -> ShareRecord? { store.load().first { $0.folderPath == record.folderPath } }

    /// Saves the job's progress without undoing what was changed about people meanwhile.
    private func persist(_ record: inout ShareRecord) {
        guard let latest = latest(record) else { return } // sharing was stopped meanwhile: it stays stopped
        record.takePeople(from: latest)
        store.save(record)
    }

    // MARK: pieces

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

    /// The library session on the service for this local session: found or made once, then remembered.
    private func ensureSession(_ record: inout ShareRecord, length: Double?) async throws -> String {
        if let id = record.sessionID { return id }
        let key = CarrierRules.packageKey(folderName: (record.folderPath as NSString).lastPathComponent)
        let id: String
        // The folder's library id, read straight from session.json (`library.id`), so the cloud copy attaches to that row.
        let libraryID = (try? Data(contentsOf: URL(fileURLWithPath: record.folderPath).appendingPathComponent("session.json")))
            .flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }.flatMap { ($0["library"] as? [String: Any])?["id"] as? String }
        let started = (try? URL(fileURLWithPath: record.folderPath).resourceValues(forKeys: [.creationDateKey]))?.creationDate
        let mode = Self.folderMode(record.folderPath)
        do { id = try await service.createPackage(key: key, title: record.title, lengthSeconds: length, sessionID: libraryID, started: started, mode: mode) }
        catch { throw ShareProblemRules.map(error: error) }
        record.sessionID = id
        persist(&record)
        return id
    }

    /// What the folder says it is ("stage", "meeting", "record"), read straight from session.json like the library id; nil when it says nothing.
    static func folderMode(_ path: String) -> String? {
        guard let d = try? Data(contentsOf: URL(fileURLWithPath: path).appendingPathComponent("session.json")),
              let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] else { return nil }
        return CarrierRules.folderMode(mode: o["mode"] as? String, kind: o["kind"] as? String)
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
        let there = try await client.listChildren(folderID: root)
        if record.newCopy == true {
            // Never into the folder whose video was deleted, and nothing in it is touched.
            id = try await client.createFolder(name: Self.freeName(name, taken: there.map(\.name)), parentID: root).id
        } else if let existing = there.first(where: { $0.isFolder && $0.name == name }) {
            id = existing.id
        } else {
            id = try await client.createFolder(name: name, parentID: root).id
        }
        record.remoteFolderID = id
        persist(&record)
        return id
    }

    /// `name`, or `name (2)` and so on when it is taken.
    static func freeName(_ name: String, taken: [String]) -> String {
        var free = name, n = 2
        while taken.contains(free) { free = "\(name) (\(n))"; n += 1 }
        return free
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
            guard ShareIncludeRules.decide(rel, options: options) == .include,
                  !(RoomShareEditedOnly.roomsOn && RoomPrivateLines.holds(url)) else { continue }
            bytes += Int64(v?.fileSize ?? 0); count += 1
        }
        return (bytes, count)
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

// MARK: - A video already on its way (Greenroom Rooms)

/// A queued video is not sent: its recording has an edit the video was not made from.
struct QueuedVideoHeld: Error, Equatable {}

extension DirectEditor {
    /// True whenever it was made: an exported video is not added to an edited recording's link.
    static let queuedHeldLine = "Not sent: this recording has an edit, and exported videos are not added to its link. "
        + "Send your edit from the recording instead."

    /// `sendRender` for a video that waited in the queue: it was made before whatever was edited since. Asked before
    /// anything goes and again before it is published. With the rooms interface off nothing is asked of a folder
    /// whose cloud copy is not an edited one (`RoomShareEditedOnly`).
    static func sendQueued(_ job: RenderUploadJob, client: WorkDriveClient, service: DirectService, control: TransferControl = TransferControl(),
                           save: @Sendable (RenderUploadJob) -> Void = { _ in },
                           progress: @escaping @Sendable (Int64, Int64) -> Void = { _, _ in }) async throws -> RenderUploadJob {
        let asking = AskingService(service, folder: job.folder)
        if job.stage != .committed, asking.holds { throw QueuedVideoHeld() }
        do {
            return try await DirectEditor(client: client, service: asking).sendRender(job, control: control, save: save, progress: progress)
        } catch where asking.refused {
            throw QueuedVideoHeld()
        }
    }
}

/// The direct-edit service, asking about the folder before a render is published.
private final class AskingService: DirectService, @unchecked Sendable {
    private let inner: DirectService
    private let folder: String
    /// Set once a publish was refused; the editor turns the error into its own.
    private(set) var refused = false

    init(_ inner: DirectService, folder: String) { self.inner = inner; self.folder = folder }

    var holds: Bool { RoomShareEditedOnly.applies(to: folder) || RoomShareEditedOnly.hold(in: URL(fileURLWithPath: folder)) != nil }

    func commitRender(sessionID: String, renderID: String, fileID: String, size: Int64, lengthSeconds: Double?, extras: RenderExtras) async throws {
        if holds { refused = true; throw QueuedVideoHeld() }
        try await inner.commitRender(sessionID: sessionID, renderID: renderID, fileID: fileID, size: size, lengthSeconds: lengthSeconds, extras: extras)
    }
    func direct(sessionID: String, recheck: Bool) async throws -> DirectInfo { try await inner.direct(sessionID: sessionID, recheck: recheck) }
    func registerVersion(sessionID: String, fileID: String, name: String, size: Int64, media: [DirectFileRef]) async throws {
        try await inner.registerVersion(sessionID: sessionID, fileID: fileID, name: name, size: size, media: media)
    }
    func createRender(sessionID: String, name: String, size: Int64, lengthSeconds: Double?, extras: RenderExtras) async throws -> RenderStart {
        try await inner.createRender(sessionID: sessionID, name: name, size: size, lengthSeconds: lengthSeconds, extras: extras)
    }
    func renderProgress(sessionID: String, renderID: String, doneBytes: Int64, fileID: String?) async throws {
        try await inner.renderProgress(sessionID: sessionID, renderID: renderID, doneBytes: doneBytes, fileID: fileID)
    }
    func cancelRender(sessionID: String, renderID: String, fileID: String?) async throws {
        try await inner.cancelRender(sessionID: sessionID, renderID: renderID, fileID: fileID)
    }
    func renders(sessionID: String) async throws -> RenderList { try await inner.renders(sessionID: sessionID) }
    func setPlay(sessionID: String, source: String) async throws { try await inner.setPlay(sessionID: sessionID, source: source) }
}
