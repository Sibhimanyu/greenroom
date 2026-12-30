//
//  SharedVideoUpdater.swift
//  Greenroom
//
//  Keeps the video people with a session see up to date with the saved edit (docs/specs/workdrive-sharing.md SV1 to SV12): after a
//  save it waits for more saves, renders the take's newest version in the background (its own "Updating the shared video" row, in
//  the one render lane) and hands the file to `ShareController.sendRender`. Every decision is `SharedVideoRules`'; the editor's own
//  export state and the player are never touched.
//
import AVFoundation
import Combine
import Foundation

@MainActor
final class SharedVideoUpdater {
    static let shared = SharedVideoUpdater()

    /// SV5: Greenroom's own files, never in the session folder or in Exports.
    nonisolated static var folder: URL {
        AppIdentity.supportFolder
            .appendingPathComponent(SharedVideoRules.folderName, isDirectory: true)
    }

    private let queueURL = FileShareStore.standardURL.deletingLastPathComponent().appendingPathComponent("pending-shared-videos.json")
    private var queue = SharedVideoRules.Queue()
    private var waits: [String: Task<Void, Never>] = [:]
    /// The one render going. `run` tells a canceled one, which may still be winding down, that it no longer speaks for the take.
    private var running: (take: String, run: UUID, task: Task<Void, Never>)?
    /// The last render started, canceled or not: the next one waits for it, so there is never a second one beside it.
    private var lastRender: Task<Void, Never>?
    private var observer: NSObjectProtocol?
    private var libraryWatch: AnyCancellable?
    private var busyWatch: AnyCancellable?
    private var heldCheck: Task<Void, Never>?

    private var share: ShareController { ShareController.shared }

    private init() {
        if let d = try? Data(contentsOf: queueURL), let q = try? JSONDecoder().decode(SharedVideoRules.Queue.self, from: d) { queue = q }
    }

    // MARK: what starts it

    func install() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: .takeVersionSaved, object: nil, queue: .main) { [weak self] n in
            guard let take = n.object as? URL, let id = n.userInfo?["id"] as? String else { return }
            MainActor.assumeIsolated { self?.saved(take: take, versionID: id) }
        }
        // What waited for the library to answer is looked at again when it does.
        libraryWatch = LibraryClient.shared.$rows.dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.carryOn() }
        }
    }

    /// At launch (SV6), and whenever something that was unknown may have been answered.
    func carryOn() {
        for o in queue.items where waits[o.take] == nil && o.stopped != true && mayRun(o) { wait(o.take) }
    }

    // MARK: whose it is (account-safety.md AM2)

    private func mayRun(_ o: SharedVideoRules.Owed) -> Bool {
        AccountRules.mayRun(owner: o.ownerID, current: AccountStore.shared.owner?.id, serverChecks: true)
    }

    /// Signed out: waits, rows and the render stop; what is owed stays.
    func accountLeft() {
        for o in queue.items { stop(o.take) }
    }

    /// An owed video of this folder that belongs to an account that is not signed in.
    func waiting(folder: String, current: String?) -> SharedVideoRules.Owed? {
        queue.items.first { $0.folder == folder && AccountRules.waits(owner: $0.ownerID, current: current) }
    }

    func removeWaiting(folder: String, current: String?) {
        while let o = waiting(folder: folder, current: current) { cancel(o.take) }
    }

    /// SV1, SV2: a version was saved on this Mac.
    func saved(take: URL, versionID: String) {
        watchBusy()
        let path = take.path
        let folder = take.deletingLastPathComponent().path
        guard Self.settingOn(for: versionID),
              share.sharedVideoOffer(forFolder: folder) != .no,
              Self.takeNumber(of: take) != nil else { return }
        stop(path)
        queue.saved(folder: folder, take: path, versionID: versionID, now: Date(), owner: AccountStore.shared.queueOwner)
        persist()
        wait(path)
    }

    /// SV2: the first upload of a session finished; the takes that already have saved versions get their video.
    func cloudCopyBecameReady(folder: String) {
        let root = URL(fileURLWithPath: folder)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        for name in names.sorted() where EditorTakesLoader.playable.contains((name as NSString).pathExtension.lowercased()) {
            again(folder: folder, takeFile: name, in: root)
        }
    }

    /// SV13: after any upload of the session, and when a message was taken out: each take without a saved edit that shows chat or
    /// reactions gets a finished video, because its own file has neither.
    func recordingsMayNeedVideo(folder: String) {
        let root = URL(fileURLWithPath: folder)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        for name in names.sorted() where EditorTakesLoader.playable.contains((name as NSString).pathExtension.lowercased()) {
            let take = root.appendingPathComponent(name)
            guard queue.owed(take.path) == nil else { continue }
            oweRecording(take)
        }
    }

    /// Restarts the wait when several messages are taken out one after another.
    func removalsChanged(take: URL) {
        if let owed = queue.owed(take.path), owed.versionID != SharedVideoRules.recordingID { return }
        oweRecording(take)
    }

    private func oweRecording(_ take: URL) {
        let removed = TakeFolder.removals(of: take)
        let shows = FinishedVideoRules.overlaysShow(timeline: TakeFolder.layout(of: take), edits: removed, range: nil,
                                                    floats: OverlayBurnIn.forTake(take)?.floats ?? RoomFloats())
        guard SharedVideoRules.recordingNeedsVideo(overlaysShow: shows, hasSavedEdit: VersionRules.latest(TakeVersionStore.scan(take: take)) != nil,
                                                   stamp: SharedVideoRules.stamp(removed), sent: queue.recorded?[take.path]) else { return }
        saved(take: take, versionID: SharedVideoRules.recordingID)
    }

    private static func settingOn(for versionID: String) -> Bool {
        !SharedVideoRules.settingApplies(versionID: versionID)
            || SharedVideoRules.isOn(stored: UserDefaults.standard.object(forKey: SharedVideoRules.settingKey) as? Bool)
    }

    /// Owes the take's newest version once more (also "Try again" on an upload whose file is gone).
    func again(folder: String, takeFile: String, in root: URL? = nil) {
        let take = (root ?? URL(fileURLWithPath: folder)).appendingPathComponent(takeFile)
        guard !takeFile.isEmpty else { return }
        guard let latest = VersionRules.latest(TakeVersionStore.scan(take: take)) else {
            // The finished recording whose file is gone (SV13): made again.
            if queue.recorded?[take.path] != nil { queue.recorded?[take.path] = nil; oweRecording(take) }
            return
        }
        saved(take: take, versionID: latest.id)
    }

    // MARK: waiting

    private func id(_ take: String) -> String { "shared-video:" + take }

    private func wait(_ take: String) {
        waits[take]?.cancel()
        guard let left = queue.waitLeft(take, now: Date()) else { return }
        waits[take] = Task { [weak self] in
            if left > 0 { try? await Task.sleep(nanoseconds: UInt64(left * 1_000_000_000)) }
            guard !Task.isCancelled, let self else { return }
            waits[take] = nil
            await consider(take)
        }
    }

    /// Shows the row for what is owed, unless it has one already (running, waiting, or failed and waiting for Try again).
    private func consider(_ take: String) async {
        watchBusy()
        guard let owed = queue.owed(take), mayRun(owed), queue.waitLeft(take, now: Date()) == 0, running?.take != take,
              JobCenter.shared.item(id(take)) == nil else { return }
        if share.connectionKind == .unknown { await share.refreshConnection() }
        guard queue.owed(take) == owed, running?.take != take, JobCenter.shared.item(id(take)) == nil else { return }
        switch step(owed) {
        // One from before stamps may be another account's: a "no" from this one does not forget it.
        case .drop: if owed.ownerID != nil || !Self.settingOn(for: owed.versionID) { forget(take) }
        case .later: break
        case .hold(let line): show(owed, held: line)
        case .render: show(owed, held: nil)
        }
    }

    private func step(_ owed: SharedVideoRules.Owed) -> SharedVideoRules.Step {
        // A recording edited in rooms sends its own edited video; one made here would be of the recording without it.
        if RoomShareEditedOnly.applies(to: owed.folder) || RoomShareEditedOnly.hold(in: URL(fileURLWithPath: owed.folder)) != nil {
            return .drop
        }
        return SharedVideoRules.step(settingOn: Self.settingOn(for: owed.versionID),
                              offer: share.sharedVideoOffer(forFolder: owed.folder), busy: busy)
    }

    private func show(_ owed: SharedVideoRules.Owed, held: String?) {
        let take = owed.take
        let title = share.renderOffer(forFolder: owed.folder)?.title
            ?? SessionMetadata.load(in: URL(fileURLWithPath: owed.folder)).title ?? (owed.folder as NSString).lastPathComponent
        var item = JobItem(id: id(take), kind: .sharedVideo, title: title, state: .queued)
        item.sessionPath = owed.folder
        item.quietSuccess = true
        item.held = held != nil
        item.detail = held
        var controls = JobCenter.Controls()
        controls.cancel = { [weak self] in self?.cancel(take) }
        controls.retry = { [weak self] in
            self?.queue.setStopped(take, false)
            self?.persist()
            Task { await self?.consider(take) }
        }
        controls.start = { [weak self] in self?.run(take) }
        JobCenter.shared.add(item, controls: controls)
        if held != nil { checkHeldLater() }
    }

    // MARK: recording always wins (SV3)

    private var busy: SharedVideoRules.Busy? {
        guard let phase = CoordinatorController.shared?.phase else { return nil }
        return SharedVideoRules.busy(recording: phase.isRecording || phase.isSavingRecording, meeting: phase.isInMeeting,
                                     session: phase.hasSessionOrTakeOnScreen)
    }

    private func watchBusy() {
        guard busyWatch == nil, let c = CoordinatorController.shared else { return }
        busyWatch = Publishers.CombineLatest4(c.$isRunning, c.$stageLive, c.$recordOnlyActive, c.$isRecording)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.busyChanged() }
    }

    private func busyChanged() {
        if let busy {
            // The render stops now and starts again from the beginning afterwards.
            if let now = running, let owed = queue.owed(now.take) {
                now.task.cancel()
                running = nil
                show(owed, held: busy.line)
            }
            return
        }
        for owed in queue.items where JobCenter.shared.item(id(owed.take))?.held == true {
            JobCenter.shared.remove(id(owed.take))
            Task { await consider(owed.take) }
        }
    }

    /// Not every end of being busy is published (a take's file still closing), so a held row also looks again by itself.
    private func checkHeldLater() {
        guard heldCheck == nil else { return }
        heldCheck = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 15_000_000_000)
            guard !Task.isCancelled, let self else { return }
            heldCheck = nil
            if busy == nil { busyChanged() } else if queue.items.contains(where: { JobCenter.shared.item(id($0.take))?.held == true }) { checkHeldLater() }
        }
    }

    // MARK: the render (SV4, SV5)

    private func run(_ take: String) {
        guard let owed = queue.owed(take) else { JobCenter.shared.remove(id(take)); return }
        let run = UUID()
        let previous = lastRender
        let task = Task { [weak self] in
            await previous?.value
            await self?.render(owed, run: run)
        }
        lastRender = task
        running = (take, run, task)
    }

    /// The one place the renderer is called. Throws `ExportProblem` when the edit cannot be drawn whole (a file of it is gone), and
    /// `CancellationError` when stopped; either way nothing is left at `output`.
    private func makeVideo(take: URL, edit: TakeEditDocument, to output: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let recipe = try await VersionRender.recipe(take: take, edit: edit)
        try Task.checkCancellation()
        let map = await TimeMapExport.map(for: recipe, take: take)
        try await VideoExporter.export(recipe: recipe, to: output, hevc: false, maxHeight: 1080, fileType: .mp4,
                                       protecting: ExportRules.inputs(take: take, edit: edit), timeMap: map, onProgress: progress)
    }

    /// SV13: the recording as it was, with its chat and reactions drawn in, and the map that says its times are the take's own.
    private func makeRecording(take: URL, to output: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let finished = try await FinishedVideo.of(take).finishedFile(onProgress: progress)
        defer { finished.discard() }
        try Task.checkCancellation()
        let length = try await AVURLAsset(url: finished.url).load(.duration).seconds
        let sources = await TimeMapExport.sources(files: [take], takes: TimeMapExport.sessionTakes(around: take),
                                                  mapping: TimeMapExport.takeMapping(around: take))
        let map = TimeMapRules.make(pieces: [EditSequence.Piece(segmentIndex: 0, timelineStart: 0, timelineEnd: length, srcStart: 0, srcEnd: length)], speed: [], sources: sources)
        try Task.checkCancellation()
        if finished.isCopy { try FileManager.default.moveItem(at: finished.url, to: output) }
        else { try FileManager.default.copyItem(at: finished.url, to: output) }
        if let data = TimeMapRules.encode(map) { try data.write(to: TimeMapRules.sidecarURL(forVideo: output), options: .atomic) }
    }

    private func render(_ owed: SharedVideoRules.Owed, run: UUID) async {
        let jobID = id(owed.take)
        /// Still the render that speaks for this take: not canceled, replaced or interrupted.
        func current() -> Bool { running?.run == run }
        /// Ends the row; `drop`: nothing is owed any more.
        func end(drop: Bool) {
            running = nil
            if drop { forget(owed.take) }
            JobCenter.shared.remove(jobID)
        }
        guard current() else { return }
        guard mayRun(owed) else { return end(drop: false) }
        switch step(owed) {
        case .drop: return end(drop: owed.ownerID != nil)
        case .later: return end(drop: false)
        case .hold(let line):
            running = nil
            return show(owed, held: line)
        case .render: break
        }
        let take = URL(fileURLWithPath: owed.take)
        // The newest version of the take, whatever was saved when the wait began.
        guard FileManager.default.fileExists(atPath: take.path), let number = Self.takeNumber(of: take),
              let source = source(owed, take: take) else { return end(drop: true) }
        let stamp = SharedVideoRules.stamp(TakeFolder.removals(of: take))
        let output = Self.folder.appendingPathComponent(SharedVideoRules.fileName(take: owed.take, versionID: source.id,
                                                                               token: String(run.uuidString.prefix(4)).lowercased()))
        var sent = false
        defer {
            if !sent {
                try? FileManager.default.removeItem(at: output)
                try? FileManager.default.removeItem(at: TimeMapRules.sidecarURL(forVideo: output))
            }
        }
        do {
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            let progress: @Sendable (Double) -> Void = { fraction in
                Task { @MainActor [weak self] in
                    guard self?.running?.run == run else { return }
                    JobCenter.shared.update(jobID, progress: fraction)
                }
            }
            if let edit = source.edit { try await makeVideo(take: take, edit: edit, to: output, progress: progress) }
            else { try await makeRecording(take: take, to: output, progress: progress) }
            try Task.checkCancellation()
            let length = try? await AVURLAsset(url: output).load(.duration).seconds
            // A canceled render may still finish: look again before anything leaves this Mac. Not canceled, not replaced by a newer
            // save, nothing recording, and still allowed.
            guard current(), !Task.isCancelled, queue.owed(owed.take) == owed, mayRun(owed) else { return }
            switch step(owed) {
            case .drop: return end(drop: owed.ownerID != nil)
            case .later: return end(drop: false)
            case .hold(let line):
                running = nil
                return show(owed, held: line)
            case .render: break
            }
            sent = share.sendRender(file: output, folder: owed.folder, lengthSeconds: length, versionId: source.edit == nil ? nil : source.id,
                                    auto: RenderAuto(takeFile: take.lastPathComponent, takeNo: number))
            if sent, source.edit == nil { queue.recorded = (queue.recorded ?? [:]).merging([owed.take: stamp]) { $1 } }
            end(drop: sent)
        } catch {
            guard current() else { return }
            running = nil
            // Still owed: Try again or the next save makes it, and so does the next launch unless a file of the edit is gone.
            if error is ExportProblem {
                queue.setStopped(owed.take, true)
                persist()
            }
            JobCenter.shared.fail(jobID, reason: (error as? ShareProblem)?.message ?? error.localizedDescription)
        }
    }

    /// What the video is made from: the take's newest version, or the recording itself (`edit` nil, SV13).
    private func source(_ owed: SharedVideoRules.Owed, take: URL) -> (id: String, edit: TakeEditDocument?)? {
        if owed.versionID == SharedVideoRules.recordingID { return (owed.versionID, nil) }
        guard let latest = VersionRules.latest(TakeVersionStore.scan(take: take)),
              let edit = TakeVersionStore.resolvedEdit(of: latest, take: take) else { return nil }
        return (latest.id, edit)
    }

    // MARK: stopping

    /// Stops whatever is going for a take (a wait, a row, a render) without forgetting what is owed.
    private func stop(_ take: String) {
        waits[take]?.cancel()
        waits[take] = nil
        if let now = running, now.take == take {
            now.task.cancel()
            running = nil
        }
        JobCenter.shared.remove(id(take))
    }

    /// Cancel on the Activity row: this version is not sent; the next save starts again (SV7).
    private func cancel(_ take: String) {
        stop(take)
        forget(take)
    }

    private func forget(_ take: String) {
        queue.drop(take)
        persist()
    }

    private func persist() {
        try? FileManager.default.createDirectory(at: queueURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        if queue.items.isEmpty, queue.recorded?.isEmpty != false { try? FileManager.default.removeItem(at: queueURL) }
        else if let d = try? JSONEncoder().encode(queue) { try? d.write(to: queueURL, options: .atomic) }
    }

    /// The take's number among the session's takes; nil for a clip, whose edit never stands in for the recording.
    private static func takeNumber(of take: URL) -> Int? {
TimeMapRules.takeNumber(of: take, takes: TimeMapExport.sessionTakes(around: take), mapping: TimeMapExport.takeMapping(around: take))
    }
}
