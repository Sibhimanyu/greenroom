//
//  LabTranscriptQueue.swift
//
//  Writes takes down in the background: one take at a time, at low priority, on this Mac only. A take is queued when
//  it is saved and from the Transcript tab's button. The result is `Take N.transcript.json` beside the take.
//  Nothing is ever downloaded unless the person presses the button for Apple's speech model (`ModelAssets`).
//
import Foundation
import Speech

@MainActor
final class LabTranscriptQueue: ObservableObject {
    static let shared = LabTranscriptQueue()

    static let languageKey = "labTranscriptLanguage"

    enum Problem: Equatable {
        case needsNewerMac, unsupportedMac, unsupportedLanguage, needsModel, noAudio, failed(String)

        var words: String {
            switch self {
            case .needsNewerMac: return "Writing down words needs macOS 26 or later on this Mac."
            case .unsupportedMac: return "This Mac cannot run Apple\u{2019}s speech model."
            case .unsupportedLanguage: return "This language cannot be written down. Pick another one below."
            case .needsModel: return "Apple\u{2019}s speech model for this language is not on this Mac yet."
            case .noAudio: return "There is no voice recording in this take."
            case .failed(let why): return why
            }
        }
    }

    enum State: Equatable {
        case idle
        case waiting
        case running(Double)
        case failed(Problem)
    }

    private struct Job {
        var take: URL
        var tracks: [LabTranscriptTrack]
    }

    @Published private(set) var transcripts: [String: LabTranscript] = [:]
    @Published private var states: [String: State] = [:]
    private var waiting: [Job] = []
    private var running: (key: String, task: Task<Void, Never>)?

    func state(for take: URL) -> State { states[take.path] ?? .idle }
    func transcript(for take: URL) -> LabTranscript? { transcripts[take.path] }

    /// Reads a saved transcript into memory, once.
    func load(take: URL) {
        guard transcripts[take.path] == nil, let saved = LabTranscript.load(from: LabTakeFiles.transcriptURL(for: take)) else { return }
        transcripts[take.path] = saved
    }

    /// A take that has just been saved.
    func enqueue(takeName: String, session: URL, deviceFolders: [String]) {
        let contents = LabTakeLoader.load(takeName: takeName, in: session, deviceFolders: deviceFolders)
        enqueue(take: LabTakeFiles.takeURL(name: takeName, in: session), tracks: LabTranscriptRules.tracks(in: contents))
    }

    func enqueue(take: URL, tracks: [LabTranscriptTrack]) {
        let key = take.path
        // A cancelled run that has not stopped yet does not block asking again.
        guard running?.key != key || running?.task.isCancelled == true, !waiting.contains(where: { $0.take.path == key }) else { return }
        guard !tracks.isEmpty else { states[key] = .failed(.noAudio); return }
        states[key] = .waiting
        waiting.append(Job(take: take, tracks: tracks))
        startNext()
    }

    func cancel(take: URL) {
        let key = take.path
        waiting.removeAll { $0.take.path == key }
        if running?.key == key { running?.task.cancel() }   // the next one starts when this one has stopped
        states[key] = nil
    }

    /// Forgets the last problem, as after the language is changed.
    func clearProblem(take: URL) {
        if case .failed = state(for: take) { states[take.path] = nil }
    }

    /// Off-screen renders and tests only.
    func preview(take: URL, transcript: LabTranscript?, state: State = .idle) {
        transcripts[take.path] = transcript
        states[take.path] = state
    }

    private func startNext() {
        guard running == nil, !waiting.isEmpty else { return }
        let job = waiting.removeFirst()
        let key = job.take.path
        states[key] = .running(0)
        running = (key, Task(priority: .utility) { [weak self] in
            await self?.run(job)
            self?.running = nil
            self?.startNext()
        })
    }

    private func run(_ job: Job) async {
        let key = job.take.path
        guard #available(macOS 26.0, *) else { return finish(key, .failed(.needsNewerMac)) }
        guard SpeechTranscriber.isAvailable else { return finish(key, .failed(.unsupportedMac)) }
        let models = ModelAssets.shared
        await models.refresh(preferredLocale: UserDefaults.standard.string(forKey: Self.languageKey) ?? "")
        if Task.isCancelled { return }
        let locale = models.resolvedLocale
        // The status can say "not downloaded" for a language the system already has for every app; that one runs.
        let onThisMac = await SpeechTranscriber.installedLocales.contains { $0.identifier(.bcp47) == locale.identifier(.bcp47) }
        if case .unsupported = models.status { return finish(key, .failed(.unsupportedLanguage)) }
        guard models.status.isInstalled || onThisMac else { return finish(key, .failed(.needsModel)) }
        var lines: [[LabTranscriptSegment]] = [], missed: [String] = [], lastError = ""
        for (index, track) in job.tracks.enumerated() {
            let count = Double(job.tracks.count)
            do {
                let words = try await LabTranscriber.words(in: track.file, locale: locale) { fraction in
                    Task { @MainActor [weak self] in
                        // A late report must not bring back a job that has ended.
                        guard let self, case .running(let before) = self.states[key] else { return }
                        self.states[key] = .running(max(before, (Double(index) + fraction) / count))
                    }
                }
                lines.append(LabTranscriptRules.segments(words: words, speaker: track.speaker))
            } catch {
                if Task.isCancelled { return }
                missed.append(track.speaker)
                lastError = error.localizedDescription
            }
            if Task.isCancelled { return }
        }
        guard missed.count < job.tracks.count else { return finish(key, .failed(.failed("The recording could not be read. \(lastError)"))) }
        let transcript = LabTranscript(language: locale.identifier, segments: LabTranscriptRules.merged(lines), missed: missed)
        do { try transcript.save(to: LabTakeFiles.transcriptURL(for: job.take)) } catch {
            return finish(key, .failed(.failed("The transcript could not be saved. \(error.localizedDescription)")))
        }
        transcripts[key] = transcript
        finish(key, .idle)
    }

    private func finish(_ key: String, _ state: State) { states[key] = state }
}
