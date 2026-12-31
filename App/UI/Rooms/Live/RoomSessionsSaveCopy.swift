//
//  RoomSessionsSaveCopy.swift
//  Greenroom Rooms
//
//  "Save a copy". An edited recording is a video to be made, so a job like other long work (the menu bar's progress
//  line, the question on Quit); so is one as it was recorded, unless the disk can clone it at once. One at a time for
//  each recording. Written under a name of its own on the same disk and moved into place when whole (`SafeOutput`):
//  stopped or failed, what was at the place chosen is left as it was. Test-compiled.
//

import Foundation

/// What a saved copy needs of the Activity centre (`JobCenter`).
@MainActor protocol RoomJobBoard: AnyObject {
    func item(_ id: String) -> JobItem?
    /// `start` runs when the job's turn comes, which may be at once.
    func add(_ item: JobItem, cancel: @escaping () -> Void, start: @escaping () -> Void)
    func progressed(_ id: String, _ fraction: Double)
    func done(_ id: String)
    func remove(_ id: String)
}

@MainActor final class RoomSaveCopy {
    struct Words {
        var title: String
        var detail: String?
        var failed = false
    }
    /// The first file written to the second, saying how far it is.
    typealias Write = @MainActor (URL, URL, @escaping @Sendable (Double) -> Void) async throws -> Void

    private let board: RoomJobBoard
    /// Makes the edited video.
    private let write: Write
    private let say: (Words) -> Void
    /// What the pages show of a copy moved on.
    var changed: () -> Void = {}
    private var running: [String: (run: UUID, task: Task<Void, Never>)] = [:]
    private var shownPercent: [String: Int] = [:]

    init(board: RoomJobBoard, write: @escaping Write, say: @escaping (Words) -> Void) {
        (self.board, self.write, self.say) = (board, write, say)
    }

    static func id(_ take: URL) -> String { "rooms-save:" + take.path }

    /// What a page says of the copy of this recording; nil when none is being saved or waits to be.
    func words(_ take: URL) -> String? {
        guard let item = board.item(Self.id(take)), item.isActive else { return nil }
        return item.state == .queued ? "A copy is waiting to be saved" : "Saving a copy, \(JobTextRules.percent(item.progress))"
    }

    /// True when one is under way, and says so.
    func underWay(_ take: URL) -> Bool {
        guard let words = words(take) else { return false }
        say(Words(title: words))
        return true
    }

    /// At once: what was at the place chosen stays, and nothing half made is left.
    func stop(_ take: URL) {
        let id = Self.id(take)
        guard words(take) != nil else { return }
        running.removeValue(forKey: id)?.task.cancel()
        shownPercent[id] = nil
        board.remove(id)
        say(Words(title: "The copy was stopped"))
        changed()
    }

    /// A recording as it was made: cloned where the disk can, which takes no time; else a job.
    func copy(_ file: URL, name: String, to target: URL) {
        guard !underWay(file) else { return }
        if RoomFileCopy.clone(file, to: target) { return say(Words(title: "Copy saved", detail: target.lastPathComponent)) }
        start(file, name: name, to: target) { try await RoomFileCopy.write($0, to: $1, progress: $2) }
    }

    func start(_ take: URL, name: String, to target: URL, write: Write? = nil) {
        guard !underWay(take) else { return }
        let id = Self.id(take), write = write ?? self.write
        var item = JobItem(id: id, kind: .render, title: name)
        item.outputPath = target.path
        item.quietSuccess = true
        board.add(item, cancel: { [weak self] in self?.stop(take) },
                  start: { [weak self] in self?.run(take, to: target, write) })
        let waits = board.item(id)?.state == .queued
        say(Words(title: waits ? "The copy waits for the other export" : "Saving a copy", detail: target.lastPathComponent))
        changed()
    }

    private func run(_ take: URL, to target: URL, _ write: @escaping Write) {
        let id = Self.id(take), run = UUID()
        let task = Task { [weak self] in
            guard let self else { return }
            var mine: Bool { self.running[id]?.run == run }
            do {
                try await write(take, target) { fraction in
                    Task { @MainActor [weak self] in self?.moved(id, run, fraction) }
                }
                // Also one stopped too late to be stopped: the copy is there, and that is what is said.
                if mine { self.end(id) { self.board.done(id) } }
                self.say(Words(title: "Copy saved", detail: target.lastPathComponent))
            } catch {
                // Stopped: said when it was.
                guard mine else { return }
                self.end(id) { self.board.remove(id) }
                self.say(Words(title: "The copy was not saved",
                               detail: "Choose another folder and try again. " + error.localizedDescription, failed: true))
            }
        }
        running[id] = (run, task)
    }

    private func end(_ id: String, _ told: () -> Void) {
        running[id] = nil
        shownPercent[id] = nil
        told()
        changed()
    }

    private func moved(_ id: String, _ run: UUID, _ fraction: Double) {
        guard running[id]?.run == run else { return }
        board.progressed(id, fraction)
        let percent = Int(fraction * 100)
        guard shownPercent[id] != percent else { return }
        shownPercent[id] = percent
        changed()
    }

    /// For tests.
    func settled() async { while let task = running.values.first?.task { await task.value } }
}

/// A file copied as it is.
enum RoomFileCopy {
    /// The disk's instant copy (APFS, the same disk), moved into place from a hidden name beside it. False, with
    /// nothing changed, where the disk can't.
    static func clone(_ source: URL, to target: URL) -> Bool {
        let draft = target.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).copying")
        guard clonefile(source.path, draft.path, 0) == 0 else { return false }
        if rename(draft.path, target.path) == 0 { return true }
        unlink(draft.path)
        return false
    }

    /// Byte by byte, saying how far, and stopped when its task is.
    static func write(_ source: URL, to target: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        try await SafeOutput.write(to: target, inputs: [source]) { draft in
            let job = Job(total: (try? source.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0, progress: progress)
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                    DispatchQueue.global(qos: .userInitiated).async {
                        done.resume(with: Result { try job.copy(source, to: draft) })
                    }
                }
            } onCancel: { job.stop() }
        }
    }

    private final class Job: @unchecked Sendable {
        private let lock = NSLock()
        private var stopped = false
        private let total: Int
        private let progress: @Sendable (Double) -> Void

        init(total: Int, progress: @escaping @Sendable (Double) -> Void) { (self.total, self.progress) = (total, progress) }

        func stop() { lock.lock(); stopped = true; lock.unlock() }
        private var isStopped: Bool { lock.lock(); defer { lock.unlock() }; return stopped }

        func copy(_ source: URL, to draft: URL) throws {
            if isStopped { throw CancellationError() }
            let state = copyfile_state_alloc()
            defer { copyfile_state_free(state) }
            let told: copyfile_callback_t = { what, stage, state, _, _, context in
                let job = Unmanaged<Job>.fromOpaque(context!).takeUnretainedValue()
                if job.isStopped { return COPYFILE_QUIT }
                if what == COPYFILE_COPY_DATA && stage == COPYFILE_PROGRESS && job.total > 0 {
                    var copied: off_t = 0
                    copyfile_state_get(state, UInt32(COPYFILE_STATE_COPIED), &copied)
                    job.progress(min(1, Double(copied) / Double(job.total)))
                }
                return COPYFILE_CONTINUE
            }
            copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CB), unsafeBitCast(told, to: UnsafeRawPointer.self))
            copyfile_state_set(state, UInt32(COPYFILE_STATE_STATUS_CTX), Unmanaged.passUnretained(self).toOpaque())
            // As `copyItem` keeps it: the dates and attributes with the data.
            let made = copyfile(source.path, draft.path, state, copyfile_flags_t(COPYFILE_ALL))
            let why = errno
            if isStopped { throw CancellationError() }
            if made != 0 { throw NSError(domain: NSPOSIXErrorDomain, code: Int(why)) }
        }
    }
}
