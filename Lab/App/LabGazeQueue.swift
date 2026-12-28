//
//  LabGazeQueue.swift
//
//  EXPERIMENTAL gaze (R44): the pass over a saved take's camera files with the larger model, in the background: one machine
//  at a time, at low priority, standing still while a take records, cancellable, and never holding up saving, playback or
//  quitting. A file is written only when its pass is complete. Tested in Lab/Tests/LabGazeQueueTests.swift.
//
import Foundation

/// Raised while a take records; the pass waits between pictures.
final class LabGazeHold: @unchecked Sendable {
    private let lock = NSLock()
    private var held = false
    var isHeld: Bool {
        get { lock.lock(); defer { lock.unlock() }; return held }
        set { lock.lock(); held = newValue; lock.unlock() }
    }

    func wait() async throws {
        while isHeld { try await Task.sleep(nanoseconds: 300_000_000) }
    }
}

@MainActor
final class LabGazeQueue: ObservableObject {
    static let shared = LabGazeQueue()
    static let failedWords = "The gaze could not be read from this recording."

    enum State: Equatable {
        case idle
        case waiting
        case running(Double)
        case failed(String)
    }

    /// One machine's pass; true when it wrote a file. Tests put their own here.
    typealias Work = @Sendable (_ job: LabGazeJob, _ hold: LabGazeHold, _ progress: @escaping @Sendable (Double) -> Void) async throws -> Bool

    @Published private var states: [String: State] = [:]
    /// Goes up when a file was written, so an open player reads it again.
    @Published private(set) var written = 0
    /// A take is recording (or being saved): nothing is read.
    @Published private(set) var isHeld = false
    let hold = LabGazeHold()

    private var waiting: [LabGazeJob] = []
    private var running: (job: LabGazeJob, task: Task<Void, Never>)?
    /// Per take: how many machines were asked for and how many are done.
    private var totals: [String: (all: Int, done: Int)] = [:]
    private let work: Work

    init(work: @escaping Work = LabGazeQueue.read) {
        self.work = work
    }

    func state(for take: URL) -> State { states[take.path] ?? .idle }

    func setRecording(_ on: Bool) {
        hold.isHeld = on
        if isHeld != on { isHeld = on }
    }

    func enqueue(_ job: LabGazeJob) {
        let key = job.take.path
        guard !waiting.contains(where: { $0.take == job.take && $0.device == job.device }),
              running.map({ $0.job.take != job.take || $0.job.device != job.device || $0.task.isCancelled }) ?? true else { return }
        var total = totals[key] ?? (0, 0)
        total.all += 1
        totals[key] = total
        if running?.job.take != job.take { states[key] = .waiting }
        waiting.append(job)
        startNext()
    }

    /// Stops this take's passes. What was written before (the live gaze) stays.
    func cancel(take: URL) {
        waiting.removeAll { $0.take == take }
        if running?.job.take == take { running?.task.cancel() }
        states[take.path] = nil
        totals[take.path] = nil
    }

    /// Off-screen renders and tests only.
    func preview(take: URL, state: State) { states[take.path] = state }

    private func startNext() {
        guard running == nil, !waiting.isEmpty else {
            if running == nil { LabGazeModels.release(.h14) }
            return
        }
        let job = waiting.removeFirst()
        let key = job.take.path
        report(key, fraction: 0)
        let work = work, hold = hold
        let task = Task(priority: .utility) { [weak self] in
            var wrote = false
            var failed = false
            do {
                wrote = try await work(job, hold) { fraction in
                    Task { @MainActor [weak self] in self?.progressed(job, fraction) }
                }
            } catch is CancellationError {
            } catch {
                failed = !Task.isCancelled
                NSLog("Lab gaze: the pass over %@ failed: %@", job.camera.lastPathComponent, error.localizedDescription)
            }
            guard let self else { return }
            self.finished(job, wrote: wrote, failed: failed, cancelled: Task.isCancelled)
        }
        running = (job, task)
    }

    private func finished(_ job: LabGazeJob, wrote: Bool, failed: Bool, cancelled: Bool) {
        let key = job.take.path
        running = nil
        if wrote { written += 1 }
        if !cancelled, var total = totals[key] {
            total.done += 1
            if total.done >= total.all {
                totals[key] = nil
                states[key] = failed ? .failed(Self.failedWords) : nil
            } else {
                totals[key] = total
                if failed { states[key] = .failed(Self.failedWords) }
            }
        }
        startNext()
    }

    private func progressed(_ job: LabGazeJob, _ fraction: Double) {
        guard let running, running.job.take == job.take, running.job.device == job.device, !running.task.isCancelled else { return }
        report(job.take.path, fraction: fraction)
    }

    private func report(_ key: String, fraction: Double) {
        guard let total = totals[key], total.all > 0 else { return }
        // Whole percents only, so the page is not redrawn for every picture read.
        let next = ((Double(total.done) + min(1, max(0, fraction))) / Double(total.all) * 100).rounded(.down) / 100
        if case .running(let before) = states[key], next <= before { return }
        states[key] = .running(next)
    }

    /// The real pass: off the main thread, with the large model, else the small one, else the basic method.
    static let read: Work = { job, hold, progress in
        let pass = Task.detached(priority: .utility) { () -> Bool in
            try await hold.wait()
            let net = LabGazeModels.net(.h14) ?? LabGazeModels.net(.b16)
            guard let file = try await LabGazeAnalyzer.gaze(job, net: net, wait: { try await hold.wait() }, progress: progress) else { return false }
            try Task.checkCancellation()
            // Nothing found must not replace what the live view collected.
            if file.t.isEmpty, LabGazeAnalyzer.existing(device: job.folderName, for: job.take)?.t.isEmpty == false { return false }
            LabGazeAnalyzer.write(file, device: job.folderName, for: job.take)
            return true
        }
        return try await withTaskCancellationHandler { try await pass.value } onCancel: { pass.cancel() }
    }
}
