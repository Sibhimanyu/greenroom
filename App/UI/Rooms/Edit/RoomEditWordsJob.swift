//
//  RoomEditWordsJob.swift
//  Greenroom Rooms
//
//  Writing down a recording's words. It carries on when its page closes and its words are kept, there is one at a
//  time for a recording (opening it again waits for the same one), and a recording that is deleted stops it.
//

import AppKit

@MainActor final class RoomEditWordsJob {
    typealias Listen = (_ file: URL, _ into: URL, _ settings: ScreenroomTranscriberSettings,
                        _ onStart: @escaping (Process) -> Void) async throws -> [ScreenroomSpokenWord]

    struct Outcome {
        /// What was written, by file.
        var words: [URL: RoomEditWordsFile] = [:]
        /// Why it could not go on.
        var failed: String?
        /// The recording is gone: nothing is tried again.
        var stopped = false
    }

    private static var running: [String: RoomEditWordsJob] = [:]

    static func on(_ take: URL) -> RoomEditWordsJob? { running[take.path] }

    private let take: URL
    private var outcome = Outcome()
    private var done = false
    private var work: Task<Void, Never>?
    private var watch: Task<Void, Never>?
    private var process: RoomEditTranscriber?
    private var quit: NSObjectProtocol?
    private var waiting: [UUID: CheckedContinuation<Outcome?, Never>] = [:]

    private init(take: URL) { self.take = take }

    /// `files`: the recording and what is joined to it that has no words yet. `every`: how often it looks whether
    /// the recording is still there.
    static func start(take: URL, files: [URL], settings: ScreenroomTranscriberSettings,
                      voices: [(who: String, name: String, sound: RoomEditSound)], every: Double = 2,
                      listen: @escaping Listen) -> RoomEditWordsJob {
        let job = RoomEditWordsJob(take: take)
        running[take.path] = job
        job.begin(files: files, settings: settings, voices: voices, every: every, listen: listen)
        return job
    }

    private func gone(_ file: URL) -> Bool { !FileManager.default.fileExists(atPath: file.path) }

    private func begin(files: [URL], settings: ScreenroomTranscriberSettings,
                       voices: [(who: String, name: String, sound: RoomEditSound)], every: Double,
                       listen: @escaping Listen) {
        // The process is not left running after the app.
        quit = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil,
                                                      queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.process?.stop() }
        }
        work = Task {
            for file in files {
                if Task.isCancelled || gone(take) { break }
                // Written into a scratch folder: the recording's own folder gets only the editor's file.
                let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("room-words-\(UUID().uuidString)")
                defer { try? FileManager.default.removeItem(at: scratch) }
                do {
                    try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
                    let process = RoomEditTranscriber()
                    self.process = process
                    let heard = try await listen(file, scratch, settings) { process.started($0) }
                    if Task.isCancelled || gone(take) || gone(file) { break }
                    var found = RoomEditWordsFile.heard(heard)
                    if file == take { found = RoomEditSources.named(found, by: voices) }
                    let written = RoomEditWordsFile(words: found, verbatim: settings.engine == .whisper)
                    written.save(for: file)
                    outcome.words[file] = written
                } catch {
                    if !Task.isCancelled { outcome.failed = error.localizedDescription }
                    break
                }
            }
            end()
        }
        watch = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(every * 1e9))
                guard let self, !Task.isCancelled else { return }
                if gone(take) { stop() }
            }
        }
    }

    func stop() {
        work?.cancel()
        process?.stop()
        end()
    }

    private func end() {
        guard !done else { return }
        done = true
        outcome.stopped = gone(take)
        if Self.running[take.path] === self { Self.running[take.path] = nil }
        watch?.cancel()
        if let quit { NotificationCenter.default.removeObserver(quit) }
        let all = waiting.values
        waiting = [:]
        for one in all { one.resume(returning: outcome) }
    }

    /// Nil when the one waiting is cancelled (its page closed): the writing goes on.
    func finished() async -> Outcome? {
        if done { return outcome }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { one in
                if Task.isCancelled { one.resume(returning: nil) } else { waiting[id] = one }
            }
        } onCancel: {
            Task { @MainActor in self.waiting.removeValue(forKey: id)?.resume(returning: nil) }
        }
    }
}
