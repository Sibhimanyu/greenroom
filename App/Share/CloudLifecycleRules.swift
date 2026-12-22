//
//  CloudLifecycleRules.swift
//  Greenroom
//
//  The Mac's side of the cloud copy's life (docs/specs/workdrive-sharing.md "Source of truth", W140 on). The server's package
//  row is the one truth (server/questions/appsail/package-state.js: pending, uploading, ready, canceled, failed, and stale
//  computed on read). This file holds what the Mac reads from it and what it sends:
//    - `RemoteCloudState`: the server's state for one session, and its plain words.
//    - `CloudCommit`: the "everything is uploaded" call with the files the server checks in WorkDrive (the manifest, the
//      main video, the poster), built from what the engine uploaded.
//    - `CloudProgressRules`: how often progress is told to the server (no flood).
//    - `ShareReconcileRules`: this Mac's `ShareRecord`s are a cache; the library rows correct them.
//  Foundation only (Tests/CloudLifecycleTests.swift).
//
import Foundation

enum RemoteCloudState: String, Equatable {
    case ready, uploading, canceled, failed, stale, pending

    /// The server's `cloud.state`; an older server sends none, then `ready` decides.
    static func parse(_ raw: String?, ready: Bool) -> RemoteCloudState {
        if let raw, let s = RemoteCloudState(rawValue: raw) { return s }
        return ready ? .ready : .pending
    }

    /// An attempt that stopped (canceled, failed, or quiet for too long).
    var isStopped: Bool { self == .canceled || self == .failed || self == .stale }
}

/// The words for a stopped or running attempt. `hasLiveCopy`: a ready version exists, so this is an update.
enum RemoteCloudWords {
    static func line(_ state: RemoteCloudState, percent: Int?, hasLiveCopy: Bool) -> String? {
        switch state {
        case .ready: return nil
        case .uploading:
            let base = hasLiveCopy ? "Updating the cloud copy" : "Uploading to the cloud"
            return percent.map { base + " \u{B7} \(min(max($0, 0), 100))%" } ?? base
        case .pending: return hasLiveCopy ? nil : "Waiting to upload"
        case .canceled: return hasLiveCopy ? "Update canceled" : "Upload canceled"
        case .failed, .stale: return hasLiveCopy ? "Update didn\u{2019}t finish" : "Upload didn\u{2019}t finish"
        }
    }

    /// What to do about a stopped attempt, in the Mac app's own words.
    static func advice(_ state: RemoteCloudState) -> String? {
        state.isStopped ? "Choose Save to cloud again to try again." : nil
    }
}

// MARK: - The commit

struct CloudCommitFile: Equatable {
    var path: String
    var id: String
    var size: Int64
    var poster = false
}

/// What `POST .../package/commit` carries. The server checks WorkDrive for each file (same size) before it says ready.
struct CloudCommit: Equatable {
    var folderID: String
    var size: Int64
    var lengthSeconds: Double?
    var title: String
    var fileCount: Int
    var files: [CloudCommitFile]
}

enum CloudCommitRules {
    static let posterName = "poster.jpg"
    private static let videoExts: Set<String> = ["mp4", "m4v", "webm", "mov"]
    private static let pieceFiles: Set<String> = ["screen", "camera", "camera2", "mask", "mask2"]
    private static let pieceDirs = ["layers", "voices", "frames", "versions"]

    private static func ext(_ path: String) -> String { (path as NSString).pathExtension.lowercased() }

    /// The files that play as the session: video only, never the editor's pieces (layers, voices, screen, camera, masks).
    /// An export (named or foldered edited, export or render) wins over the recording; a format browsers play before .mov,
    /// then the shallowest path, then the biggest, then the name. The same choice the server makes for the web preview.
    static func mainVideo(in files: [ShareFile]) -> ShareFile? {
        func isPiece(_ path: String) -> Bool {
            let parts = path.split(separator: "/").map(String.init)
            let base = ((parts.last ?? "") as NSString).deletingPathExtension.lowercased()
            if pieceFiles.contains(base) { return true }
            return parts.dropLast().contains { dir in
                let d = dir.lowercased()
                return pieceDirs.contains { d == $0 || d.hasSuffix(" " + $0) }
            }
        }
        let vids = files.filter { videoExts.contains(ext($0.path)) && !isPiece($0.path) }
        guard !vids.isEmpty else { return nil }
        let exports = vids.filter { f in ["edited", "export", "render"].contains { f.path.lowercased().contains($0) } }
        let pool = exports.isEmpty ? vids : exports
        return pool.sorted { a, b in
            let ka = (ext(a.path) == "mov" ? 1 : 0, a.path.split(separator: "/").count)
            let kb = (ext(b.path) == "mov" ? 1 : 0, b.path.split(separator: "/").count)
            if ka != kb { return ka < kb }
            if a.size != b.size { return a.size > b.size }
            return a.path < b.path
        }.first
    }

    /// The commit for a finished upload: the manifest, the main video and the poster, with the ids WorkDrive gave them.
    static func make(uploaded: [ShareFile], ids: [String: String], folderID: String, lengthSeconds: Double?, title: String) -> CloudCommit {
        func file(_ f: ShareFile, poster: Bool = false) -> CloudCommitFile { CloudCommitFile(path: f.path, id: ids[f.path] ?? "", size: f.size, poster: poster) }
        var files: [CloudCommitFile] = []
        if let m = uploaded.first(where: { $0.path == ShareManifest.fileName }) { files.append(file(m)) }
        if let v = mainVideo(in: uploaded) { files.append(file(v)) }
        if let p = uploaded.first(where: { $0.path == posterName }) { files.append(file(p, poster: true)) }
        let bytes = uploaded.reduce(Int64(0)) { $0 + $1.size }
        return CloudCommit(folderID: folderID, size: bytes, lengthSeconds: lengthSeconds, title: title, fileCount: uploaded.count, files: files)
    }
}

// MARK: - Telling the server how far it got

enum CloudProgressRules {
    static let minGap: TimeInterval = 5

    /// Tell the server at most every five seconds, and only when the percent moved.
    static func shouldSend(lastAt: Date?, lastPercent: Int?, now: Date, percent: Int) -> Bool {
        guard let lastAt, let lastPercent else { return true }
        return percent != lastPercent && now.timeIntervalSince(lastAt) >= minGap
    }

    static func percent(done: Int64, total: Int64) -> Int {
        guard total > 0 else { return 0 }
        return min(100, max(0, Int(Double(done) / Double(total) * 100)))
    }
}

/// Render and section clip progress: at most every five seconds, and always the last one (like the package upload).
final class ProgressThrottle: @unchecked Sendable {
    private let now: () -> Date
    private let lock = NSLock()
    private var lastAt: Date?
    private var lastPercent: Int?

    init(now: @escaping () -> Date = Date.init) { self.now = now }

    func shouldSend(done: Int64, total: Int64) -> Bool {
        lock.lock(); defer { lock.unlock() }
        let percent = CloudProgressRules.percent(done: done, total: total)
        let t = now()
        let last = total > 0 && done >= total && lastPercent != 100
        guard last || CloudProgressRules.shouldSend(lastAt: lastAt, lastPercent: lastPercent, now: t, percent: percent) else { return false }
        lastAt = t; lastPercent = percent
        return true
    }
}

// MARK: - The record is a cache

enum ShareReconcileRules {
    /// This Mac's records against the library rows (nil rows: not loaded, change nothing).
    ///  - The service no longer has the session (deleted on the web or from another Mac): forget everything this Mac believed about
    ///    the cloud copy, so the next upload starts clean instead of "updating" a copy that is not there.
    ///  - The service has the session but no committed copy (canceled or failed first upload) while this Mac thinks it finished:
    ///    the Mac's "published" belief goes.
    /// `skipping`: folders with an upload running or queued now (its session may be newer than the rows). A record with a job open
    /// keeps it (the upload carries on and re-begins).
    static func reconcile(_ records: [ShareRecord], rows: [LibraryRowInfo]?, skipping: Set<String> = []) -> [ShareRecord] {
        guard let rows else { return records }
        return records.map { r in
            guard let id = r.sessionID, !skipping.contains(r.folderPath) else { return r }
            var r = r
            guard let row = rows.first(where: { $0.id == id }) else {
                r.sessionID = nil; r.remoteFolderID = nil; r.remoteFolders = [:]; r.uploaded = []; r.remoteFileIDs = [:]
                r.sharedWith = []; r.lastUpdated = nil; r.created = ""
                return r
            }
            if let c = row.cloud, !c.ready, r.lastUpdated != nil { r.lastUpdated = nil }
            return r
        }
    }

    /// Records from before stamps whose session the signed-in account owns become its own (AM2).
    static func adopted(_ records: [ShareRecord], rows: [LibraryRowInfo], account: AccountRules.Owner) -> [ShareRecord] {
        records.map { r in
            guard r.ownerID == nil, let id = r.sessionID, rows.contains(where: { $0.id == id && $0.mine }) else { return r }
            var r = r
            r.ownerID = account.id; r.ownerEmail = account.email
            return r
        }
    }

    /// Records this account's rows must not correct: another account's, and a queued one from before stamps that they do not list.
    static func leaves(_ r: ShareRecord, rows: [LibraryRowInfo], account: String?) -> Bool {
        if AccountRules.waits(owner: r.ownerID, current: account) { return true }
        return r.ownerID == nil && r.jobOpen && !rows.contains { $0.id == r.sessionID }
    }

    /// Records the Mac believes are still uploading that the service says are finished, canceled or gone need no resume.
    static func needsResume(_ r: ShareRecord, rows: [LibraryRowInfo]?) -> Bool {
        guard r.jobOpen, !r.stopped else { return false }
        guard let rows, let id = r.sessionID, let row = rows.first(where: { $0.id == id }), let c = row.cloud else { return true }
        // Canceled from elsewhere (the service forgot the attempt): not this Mac's to carry on unasked.
        return !(c.state == .canceled && !c.ready)
    }
}
