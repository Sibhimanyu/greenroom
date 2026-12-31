//
//  RoomClips.swift
//  Greenroom Rooms
//
//  The clips of a recording: what its marks say (`<take>.clips.json`), the video each is cut into, one at a time and
//  never while a recording runs, and Delete. A clip is made in a folder of its own outside the recording's and moved
//  in whole, so nothing that reads the recording's folder meets half of one. Test-compiled.
//

import Foundation

enum RoomClipFiles {
    /// The marks, one for each clip file: two presses that would make the same file are one clip.
    static func marks(of take: URL) -> [SessionClip] {
        var names = Set<String>()
        return SessionClipStore.load(for: take).sorted { $0.startMs < $1.startMs }
            .filter { names.insert(SessionClipExporter.clipFileName(for: $0)).inserted }
    }

    static func file(_ clip: SessionClip, of take: URL) -> URL { SessionClipExporter.exportURL(for: clip, from: take) }

    static func rows(of take: URL, failed: Set<String> = []) -> [RoomClipRow] {
        marks(of: take).map { clip in
            let video = file(clip, of: take)
            let made = SessionClipExporter.isExported(clip, from: take)
            return RoomClipRow(id: clip.id.uuidString, at: RoomsClock.mmss(clip.endMs / 1000),
                               length: RoomClipRules.length(seconds: clip.durationMs / 1000),
                               state: made ? .ready : failed.contains(video.path) ? .failed : .making,
                               file: made ? video : nil)
        }
    }

    static func clip(_ id: String, of take: URL) -> SessionClip? { marks(of: take).first { $0.id.uuidString == id } }

    /// The video to the Trash (`trash`), then its mark. A video that would not go keeps its mark.
    static func delete(_ id: String, of take: URL, trash: (URL) throws -> Void) throws {
        guard let going = clip(id, of: take) else { return }
        let video = file(going, of: take)
        if FileManager.default.fileExists(atPath: video.path) { try trash(video) }
        let name = video.lastPathComponent
        let left = SessionClipStore.load(for: take).filter { SessionClipExporter.clipFileName(for: $0) != name }
        guard SessionClipStore.save(left, for: take) else { throw CocoaError(.fileWriteUnknown) }
    }
}

/// A clip of the last minutes, saved with no recording above it: a recording of its own, in a folder of its own.
enum RoomClipFile {
    /// The buffer\u{2019}s save trimmed to the length asked (when it holds more) and named by its time, with the reactions
    /// of those minutes beside it. Returns the file.
    static func finish(_ saved: URL, wanted: Int, covered: Double, madeAt: Date, reactions: [ReactionLogEntry]) async throws -> URL {
        let folder = saved.deletingLastPathComponent()
        let export = try await SessionClipExporter.exportTail(minutes: max(1, wanted / 60), of: saved, markedAt: madeAt, into: folder)
        let file = folder.appendingPathComponent(SessionRecorder.fileName(for: madeAt))
        try FileManager.default.moveItem(at: export.url, to: file)
        // The reactions are placed from the start of what was saved, and that start was trimmed away.
        let cut = Int(max(0, covered - Double(wanted)) * 1000)
        let kept = reactions.compactMap { entry -> ReactionLogEntry? in
            guard entry.positionMs >= cut else { return nil }
            var moved = entry
            moved.positionMs -= cut
            return moved
        }
        ReactionLogStore.finish(kept, for: file)
        return file
    }
}

@MainActor final class RoomClipMaker {
    typealias Cut = @Sendable (SessionClip, URL, URL) async throws -> Void

    /// A recording is running or being saved: nothing is cut.
    var busy: () -> Bool = { false }
    var log: (String) -> Void = { _ in }
    /// A clip was made, or could not be.
    var changed: () -> Void = {}
    var cut: Cut = { clip, take, output in _ = try await SessionClipExporter.export(clip, from: take, to: output) }

    /// Clip files that would not be made, until `forgetFailures`.
    private(set) var failed: Set<String> = []
    private var queue: [URL] = []
    private var working: Task<Void, Never>?

    /// Makes whatever these recordings have marked and not made.
    func want(_ takes: [URL]) {
        for take in takes where !queue.contains(take) { queue.append(take) }
        start()
    }

    /// Recordings was opened again: what failed is tried again.
    func forgetFailures() { failed = [] }

    /// A recording has started. What was being cut is dropped and made later.
    func pause() { working?.cancel() }

    /// For tests.
    func settled() async { while let task = working { await task.value } }

    private func start() {
        guard working == nil, !queue.isEmpty, !busy() else { return }
        working = Task(priority: .utility) { [weak self] in
            await self?.run()
            guard let self else { return }
            let stopped = Task.isCancelled
            self.working = nil
            if !stopped { self.start() }
        }
    }

    private func run() async {
        while !Task.isCancelled, !busy(), let take = queue.first {
            let failed = self.failed
            let next = await Task.detached(priority: .utility) { () -> SessionClip? in
                let waiting = RoomClipFiles.marks(of: take).first {
                    !SessionClipExporter.isExported($0, from: take) && !failed.contains(RoomClipFiles.file($0, of: take).path)
                }
                // One another copy of the app is still recording is not whole yet.
                return RoomDeleteRules.beingRecorded(take.deletingLastPathComponent()) ? nil : waiting
            }.value
            guard !Task.isCancelled, !busy() else { return }
            guard let next else {
                queue.removeAll { $0 == take }
                continue
            }
            do {
                try await make(next, of: take)
                changed()
            } catch {
                if Task.isCancelled { return }
                self.failed.insert(RoomClipFiles.file(next, of: take).path)
                log("Couldn\u{2019}t make a clip of \(take.lastPathComponent): \(error.localizedDescription)")
                changed()
            }
        }
    }

    private func make(_ clip: SessionClip, of take: URL) async throws {
        let fm = FileManager.default
        let target = RoomClipFiles.file(clip, of: take)
        let spare = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: take, create: true)
        defer { try? fm.removeItem(at: spare) }
        let draft = spare.appendingPathComponent(target.lastPathComponent)
        try await cut(clip, take, draft)
        // The clip or its recording may have been deleted meanwhile.
        guard fm.fileExists(atPath: take.path), RoomClipFiles.clip(clip.id.uuidString, of: take) != nil,
              !fm.fileExists(atPath: target.path) else { return }
        try fm.moveItem(at: draft, to: target)
    }
}
