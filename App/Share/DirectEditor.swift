//
//  DirectEditor.swift
//  Greenroom
//
//  Editing in the owner's WorkDrive folder directly (docs/specs/workdrive-sharing.md W167 to W169), no UI. A saved version goes
//  media first (named by content, skipped when already there), then the version envelope into `versions/`, then it is registered
//  with the service; a render goes to `renders/` with the service told of its start, progress and end. Each job keeps the stage it
//  reached, so a restart or a lost connection carries on from there. A write WorkDrive refuses with the person's own token (401,
//  403, R004) asks the service to check the grant again and waits. It talks to `WorkDriveClient` and `DirectService` only, so the
//  tests run it against fakes. Foundation only.
//
import Foundation

// MARK: - Jobs kept between launches

enum DirectStage: String, Codable, Equatable { case start, media, envelope, registered }

/// A saved version on its way to the owner's folder.
struct DirectVersionJob: Codable, Equatable {
    var sessionID: String
    /// The session folder on this Mac.
    var folder: String
    /// `<take>.versions/<id>.version.json`.
    var path: String
    var stage: DirectStage = .start
    /// The media the version names, once they are in the package.
    var media: [DirectFileRef] = []
    var envelopeName: String?
    var envelope: DirectFileRef?
    /// The account that saved it (AM2). Nil: from before stamps.
    var ownerID: String?
    var ownerEmail: String?

    init(sessionID: String, folder: String, path: String) { self.sessionID = sessionID; self.folder = folder; self.path = path }

    // Older `pending-versions.json` entries have only the first three keys.
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: Key.self)
        sessionID = try c.decode(String.self, forKey: .sessionID)
        folder = try c.decode(String.self, forKey: .folder)
        path = try c.decode(String.self, forKey: .path)
        stage = try c.decodeIfPresent(DirectStage.self, forKey: .stage) ?? .start
        media = try c.decodeIfPresent([DirectFileRef].self, forKey: .media) ?? []
        envelopeName = try c.decodeIfPresent(String.self, forKey: .envelopeName)
        envelope = try c.decodeIfPresent(DirectFileRef.self, forKey: .envelope)
        ownerID = try c.decodeIfPresent(String.self, forKey: .ownerID)
        ownerEmail = try c.decodeIfPresent(String.self, forKey: .ownerEmail)
    }
    private enum Key: String, CodingKey { case sessionID, folder, path, stage, media, envelopeName, envelope, ownerID, ownerEmail }
}

enum RenderStage: String, Codable, Equatable { case start, created, uploaded, committed }

/// An exported video on its way to `renders/`.
struct RenderUploadJob: Codable, Equatable {
    var sessionID: String
    /// The session folder on this Mac (for Open in the Activity row).
    var folder: String
    /// The exported file on this Mac.
    var file: String
    var title: String
    var remoteName: String
    var size: Int64
    var lengthSeconds: Double?
    var renderID: String?
    var fileID: String?
    var stage: RenderStage = .start
    /// The saved version this render was made from (docs/specs/time-maps.md TM9); nil for an older job or an unsaved draft.
    var versionId: String?
    /// Set on a video made by itself from a saved edit (SV8): its file is Greenroom's own and goes once the upload is over.
    var auto: RenderAuto?
    /// The account that asked for the upload (AM2). Nil: from before stamps.
    var ownerID: String?
    var ownerEmail: String?

    var jobID: String { "render-up:" + file }
}

extension DirectVersionJob {
    /// From the start, with no id of anything in a package folder: the folder it was going into is not used again.
    func restarted() -> DirectVersionJob {
        var job = DirectVersionJob(sessionID: sessionID, folder: folder, path: path)
        job.ownerID = ownerID; job.ownerEmail = ownerEmail
        return job
    }
}

extension RenderUploadJob {
    func restarted() -> RenderUploadJob {
        var job = self
        job.renderID = nil; job.fileID = nil; job.stage = .start
        return job
    }
}

/// The job cannot go yet because the person's edit access is not active.
struct DirectNotActive: Error, Equatable { var grant: EditGrant? }

// MARK: - The editor

final class DirectEditor {
    private let client: WorkDriveClient
    private let service: DirectService
    private let now: () -> Date
    private let sleep: (TimeInterval) async -> Void

    init(client: WorkDriveClient, service: DirectService, now: @escaping () -> Date = Date.init,
         sleep: @escaping (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }) {
        self.client = client; self.service = service; self.now = now; self.sleep = sleep
    }

    // MARK: pieces

    /// A call that writes into the owner's folder (or registers what was written): a refusal asks the service to look at the grant
    /// again and says `editAccessChanged`; the job waits.
    private func guarded<T>(_ sessionID: String, _ op: () async throws -> T) async throws -> T {
        do { return try await op() }
        catch {
            if error is CancellationError { throw error }
            let p = ShareProblemRules.map(error: error)
            if ShareProblemRules.isDirectRefusal(p) {
                _ = try? await service.direct(sessionID: sessionID, recheck: true)
                throw ShareProblem.editAccessChanged
            }
            throw p
        }
    }

    private func writable(_ sessionID: String) async throws -> DirectInfo {
        let info: DirectInfo
        do { info = try await service.direct(sessionID: sessionID, recheck: false) }
        catch { if error is CancellationError { throw error }; throw ShareProblemRules.map(error: error) }
        guard info.canWrite else { throw DirectNotActive(grant: info.grant) }
        return info
    }

    private func retrying<T>(_ op: () async throws -> T) async throws -> T {
        var attempt = 0
        while true {
            try Task.checkCancellation()
            do { return try await op() }
            catch {
                if error is CancellationError { throw error }
                let p = ShareProblemRules.map(error: error)
                guard p.isRetryable, attempt < ShareProblemRules.maxAttempts else { throw error }
                attempt += 1
                await sleep(ShareProblemRules.backoff(attempt: attempt))
            }
        }
    }

    /// Puts a file in a folder. A name that is already there with the same size is that very file (a restart, or two Macs sending the
    /// same media): done, 409 or not. The same name with another size is a half-written file: a new top version goes over it.
    private func put(name: String, size: Int64, parent: String,
                     upload: (Bool) async throws -> WDItem) async throws -> WDItem {
        do { return try await retrying { try await upload(false) } }
        catch {
            guard ShareProblemRules.map(error: error) == .nameExists else { throw error }
            if let same = try await client.listChildren(folderID: parent).first(where: { !$0.isFolder && $0.name == name }), same.size == size {
                return same
            }
            return try await retrying { try await upload(true) }
        }
    }

    // MARK: a saved version

    /// Sends one saved version. Throws `ShareProblem` (a refusal as `.editAccessChanged`), `DirectNotActive` or `CancellationError`;
    /// `save` is told after every stage so a restart carries on from there. Answers the job at `.registered`.
    func sendVersion(_ start: DirectVersionJob, byName: String, control: TransferControl = TransferControl(),
                     save: @Sendable (DirectVersionJob) -> Void = { _ in }) async throws -> DirectVersionJob {
        var job = start
        if job.stage == .registered { return job }
        let info = try await writable(job.sessionID)
        guard let versions = info.versionsFolder, let mediaFolder = info.mediaFolder else {
            throw ShareProblem.other("Greenroom could not find this session\u{2019}s folders in WorkDrive. Try again in a moment.")
        }
        let folder = URL(fileURLWithPath: job.folder)

        if job.stage == .start || job.stage == .media {
            guard CarrierRules.isVersionPath(job.path),
                  let data = try? Data(contentsOf: folder.appendingPathComponent(job.path)) else {
                throw ShareProblem.other("A saved version could not be read, so it was not sent.")
            }
            // First pass: which files outside the folder the version names. Then each is named by what it holds.
            let first = SharePathRules.rewrite(data, sessionFolder: folder)
            var candidates: [DirectEditRules.MediaCandidate] = []
            var missing: [String] = []
            for c in first?.copies ?? [] {
                let url = URL(fileURLWithPath: c.original)
                guard let a = try? FileManager.default.attributesOfItem(atPath: url.path), let size = (a[.size] as? NSNumber)?.int64Value else {
                    missing.append((c.original as NSString).lastPathComponent); continue
                }
                candidates.append(.init(original: c.original, size: size, digest: ShareScanner.hash(url, size: size)))
            }
            if !missing.isEmpty { throw ShareProblem.other(SharePathRules.missingLine(missing)) }
            var named: [String: String] = [:]
            for c in candidates { named[c.original] = SharePathRules.contentName(original: c.original, digest: c.digest) }

            if job.stage == .start {
                var refs: [DirectFileRef] = []
                for step in DirectEditRules.mediaPlan(candidates, existing: info.files) {
                    try Task.checkCancellation()
                    if control.isCancelled { throw CancellationError() }
                    if let there = step.existing { refs.append(there); continue }
                    let url = URL(fileURLWithPath: step.original)
                    let name = (step.shared as NSString).lastPathComponent
                    let item = try await guarded(job.sessionID) {
                        try await put(name: name, size: step.size, parent: mediaFolder) { overwrite in
                            try await client.upload(fileURL: url, name: name, parentID: mediaFolder, overwrite: overwrite, control: control, progress: { _ in })
                        }
                    }
                    refs.append(DirectFileRef(path: step.shared, id: item.id, size: step.size))
                }
                job.media = refs
                job.stage = .media
                save(job)
            }

            // The envelope is the version with its media paths rewritten to the package's.
            let rewritten = SharePathRules.rewrite(data, sessionFolder: folder, naming: { named[$0] ?? SharePathRules.sharedName(for: $0) })?.data ?? data
            let content = String(decoding: rewritten, as: UTF8.self)
            let text = CarrierRules.versionEnvelope(path: job.path, content: content)
            let name = job.envelopeName ?? CarrierRules.versionFileName(at: now(), byName: byName, name: (job.path as NSString).lastPathComponent)
            job.envelopeName = name
            save(job)
            let body = Data(text.utf8)
            let item = try await guarded(job.sessionID) {
                try await put(name: name, size: Int64(body.count), parent: versions) { overwrite in
                    try await client.upload(data: body, name: name, parentID: versions, overwrite: overwrite)
                }
            }
            job.envelope = DirectFileRef(path: name, id: item.id, size: Int64(body.count))
            job.stage = .envelope
            save(job)
        }

        if job.stage == .media || job.stage == .envelope {
            guard let env = job.envelope, let name = job.envelopeName else {
                job.stage = .start; save(job)
                throw ShareProblem.other("A saved version was not sent. It will be tried again.")
            }
            try await guarded(job.sessionID) {
                try await service.registerVersion(sessionID: job.sessionID, fileID: env.id, name: name, size: env.size, media: job.media)
            }
            job.stage = .registered
            save(job)
        }
        return job
    }

    // MARK: a render

    /// Sends one exported video to `renders/`. `progress` gets the bytes sent. Resumes: a render already created is not created again,
    /// and a file already in the folder with the right size is not sent again.
    func sendRender(_ start: RenderUploadJob, control: TransferControl = TransferControl(),
                    save: @Sendable (RenderUploadJob) -> Void = { _ in },
                    progress: @escaping @Sendable (Int64, Int64) -> Void = { _, _ in }) async throws -> RenderUploadJob {
        var job = start
        if job.stage == .committed { return job }
        let info = try await writable(job.sessionID)
        guard let renders = info.rendersFolder else {
            throw ShareProblem.other("Greenroom could not find this session\u{2019}s renders folder in WorkDrive. Try again in a moment.")
        }
        let url = URL(fileURLWithPath: job.file)
        guard let a = try? FileManager.default.attributesOfItem(atPath: url.path), let size = (a[.size] as? NSNumber)?.int64Value, size > 0 else {
            throw ShareProblem.other("The exported video is not on this Mac any more, so it was not sent.")
        }
        job.size = size
        // The time map sits beside the exported file (`<name>.timemap.json`). Without one the render still goes, with no map.
        let map = Self.mapBeside(url)
        let extras = RenderExtras(timeMap: map, versionId: job.versionId, auto: job.auto)

        if job.renderID == nil {
            do {
                let start = try await service.createRender(sessionID: job.sessionID, name: job.remoteName, size: size, lengthSeconds: job.lengthSeconds, extras: extras)
                job.renderID = start.id
                // A send the service already knew (same name and size) may have its file in `renders/` already.
                if job.fileID == nil { job.fileID = start.fileID }
            } catch { if error is CancellationError { throw error }; throw ShareProblemRules.map(error: error) }
            job.stage = .created
            save(job)
        }
        guard let rid = job.renderID else { throw ShareProblem.other("Greenroom did not start the render.") }

        if job.stage != .uploaded {
            try Task.checkCancellation()
            if control.isCancelled { throw CancellationError() }
            let sessionID = job.sessionID
            let service = self.service
            let total = size
            let throttle = ProgressThrottle(now: now)
            let item = try await guarded(sessionID) {
                try await put(name: job.remoteName, size: size, parent: renders) { overwrite in
                    try await client.upload(fileURL: url, name: job.remoteName, parentID: renders, overwrite: overwrite, control: control, progress: { sent in
                        progress(sent, total)
                        guard throttle.shouldSend(done: sent, total: total) else { return }
                        Task.detached { try? await service.renderProgress(sessionID: sessionID, renderID: rid, doneBytes: sent, fileID: nil) }
                    })
                }
            }
            job.fileID = item.id
            job.stage = .uploaded
            save(job)
            // The map's own file goes beside the video, so a map too long for the service's column is still found (TM10). Best effort.
            if let map, let body = TimeMapRules.encode(map) {
                let side = TimeMapRules.sidecarURL(forVideo: URL(fileURLWithPath: job.remoteName)).lastPathComponent
                _ = try? await put(name: side, size: Int64(body.count), parent: renders) { overwrite in
                    try await client.upload(data: body, name: side, parentID: renders, overwrite: overwrite)
                }
            }
        }
        guard let fileID = job.fileID else { throw ShareProblem.other("The video did not reach WorkDrive.") }
        try await guarded(job.sessionID) {
            try await service.commitRender(sessionID: job.sessionID, renderID: rid, fileID: fileID, size: size, lengthSeconds: job.lengthSeconds, extras: extras)
        }
        progress(size, size)
        job.stage = .committed
        save(job)
        return job
    }

    /// The map beside an exported video, when there is one and it reads.
    static func mapBeside(_ video: URL) -> TimeMap? {
        (try? Data(contentsOf: TimeMapRules.sidecarURL(forVideo: video))).flatMap(TimeMapRules.decode)
    }

    /// The person canceled a render: the service forgets it and the partial file in `renders/` goes to the trash. Best effort on each
    /// call; it does not matter that the task that was sending is canceled.
    func cancelRender(_ job: RenderUploadJob) async {
        let service = self.service, client = self.client
        await Task.detached {
            if let rid = job.renderID { try? await service.cancelRender(sessionID: job.sessionID, renderID: rid, fileID: job.fileID) }
            if let id = job.fileID { try? await client.trash(id: id); return }
            // The upload may have been cut off before its file id was known: find the half-written file by name.
            if let info = try? await service.direct(sessionID: job.sessionID, recheck: false), let folder = info.rendersFolder,
               let part = try? await client.listChildren(folderID: folder).first(where: { !$0.isFolder && $0.name == job.remoteName }) {
                try? await client.trash(id: part.id)
            }
        }.value
    }
}
