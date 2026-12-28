//
//  LabScreensModel.swift
//
//  The screens of the tester being watched (docs/specs/lab.md R51): read from `Take N.<Device>.screens.json`, else found
//  from the screen recording in the background and saved. Never while a recording runs, one take at a time, cancelled
//  when another tester or page is chosen. Tested in Lab/Tests/LabScreensModelTests.swift.
//
import Combine
import CoreGraphics
import Foundation

/// One analysis at a time across pages: a new one waits until the one before has stopped.
@MainActor
final class LabScreenGate {
    static let shared = LabScreenGate()
    private var tail: Task<Void, Never>?

    func run(_ body: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let previous = tail
        let task = Task(priority: .utility) {
            await previous?.value
            guard !Task.isCancelled else { return }
            await body()
        }
        tail = task
        return task
    }
}

@MainActor
final class LabScreensModel: ObservableObject {
    enum State: Equatable {
        /// Nothing to show: no tester, no screen recording, or the screen layer is hidden.
        case none
        /// A recording is running.
        case waiting
        case finding(Double)
        case ready(LabScreenFile)
        case failed(String)
    }

    static let failedWords = "The screens in this recording could not be found."

    typealias Analyze = @Sendable (URL, LabPointerTrack?, @escaping @Sendable (Double) -> Void) async throws -> LabScreenFile
    typealias Still = @Sendable (URL, Int) async -> CGImage?

    private struct Job: Equatable {
        var take: URL
        var device: String
        var screen: URL?
        var pointer: LabPointerTrack?
    }

    @Published private(set) var state = State.none {
        didSet { if case .ready(let file) = state { if file != self.file { self.file = file; changed() } } else if file != nil { file = nil; changed() } }
    }
    /// The screens, when they are known and there is at least one.
    private(set) var file: LabScreenFile?
    /// Small pictures of the screens, by screen id, read as their cards appear.
    @Published private(set) var stills: [Int: CGImage] = [:]
    /// Called when `file` changes.
    var changed: () -> Void = {}

    private var job: Job?
    /// Whose screens these are.
    var device: String? { job?.device }
    private var task: Task<Void, Never>?
    private var runID = UUID()
    private var recording = false
    private var recordingBag: AnyCancellable?
    private var asked = Set<Int>()

    private let analyze: Analyze
    private let load: (String, URL) -> LabScreenFile?
    private let save: (LabScreenFile, String, URL) -> Bool
    private let still: Still
    private let gate: LabScreenGate

    init(analyze: @escaping Analyze = { try await LabScreenAnalyzer.analyze(screen: $0, pointer: $1, progress: $2) },
         load: @escaping (String, URL) -> LabScreenFile? = { LabScreenStore.load(device: $0, for: $1) },
         save: @escaping (LabScreenFile, String, URL) -> Bool = { LabScreenStore.save($0, device: $1, for: $2) },
         still: @escaping Still = { await LabHeatmapRender.still(of: $0, atMs: $1, maxWidth: 320) },
         gate: LabScreenGate? = nil) {
        self.analyze = analyze
        self.load = load
        self.save = save
        self.still = still
        self.gate = gate ?? .shared
    }

    deinit { task?.cancel() }

    /// Whether the control room is recording, now and from now on.
    func follow<P: Publisher>(recording: P) where P.Output == Bool, P.Failure == Never {
        recordingBag = recording.removeDuplicates().sink { [weak self] on in
            MainActor.assumeIsolated { self?.setRecording(on) }
        }
    }

    func setRecording(_ on: Bool) {
        guard on != recording else { return }
        recording = on
        if on {
            guard case .finding = state else { return }
            stopTask()
            state = .waiting
        } else if state == .waiting {
            start()
        }
    }

    /// The tester now watched. Asking again for the same one changes nothing.
    func open(take: URL, device: String, screen: URL?, pointer: LabPointerTrack?) {
        let next = Job(take: take, device: device, screen: screen, pointer: pointer)
        if let job, job.take == take, job.device == device, job.screen == screen, state != .none { return }
        close()
        job = next
        if let saved = load(device, take), !saved.screens.isEmpty, !saved.visits.isEmpty { state = .ready(saved); return }
        guard screen != nil else { return }
        if recording { state = .waiting } else { start() }
    }

    func close() {
        stopTask()
        job = nil
        asked = []
        if !stills.isEmpty { stills = [:] }
        if state != .none { state = .none }
    }

    func retry() {
        guard case .failed = state else { return }
        if recording { state = .waiting } else { start() }
    }

    private func stopTask() {
        task?.cancel()
        task = nil
        runID = UUID()
    }

    private func start() {
        guard let job, let screen = job.screen else { state = .none; return }
        stopTask()
        let id = runID
        state = .finding(0)
        let analyze = analyze
        task = gate.run { [weak self] in
            guard self?.runID == id else { return }
            do {
                let found = try await analyze(screen, job.pointer) { fraction in
                    Task { @MainActor [weak self] in self?.report(fraction, run: id) }
                }
                guard let self, self.runID == id, !Task.isCancelled else { return }
                // A file that cannot be written is still shown, and found again next time.
                _ = self.save(found, job.device, job.take)
                self.state = found.screens.isEmpty || found.visits.isEmpty ? .none : .ready(found)
            } catch {
                guard let self, self.runID == id, !Task.isCancelled, !(error is CancellationError) else { return }
                self.state = .failed(Self.failedWords)
            }
        }
    }

    private func report(_ fraction: Double, run id: UUID) {
        guard id == runID, case .finding(let before) = state else { return }
        // Whole percents only, so the page is not redrawn for every frame read.
        let next = (min(max(fraction, before), 1) * 100).rounded(.down) / 100
        if next > before { state = .finding(next) }
    }

    /// Reads one screen's picture, once.
    func loadStill(screen id: Int, atMs ms: Int) async {
        guard let job, let url = job.screen, stills[id] == nil, !asked.contains(id) else { return }
        asked.insert(id)
        let image = await still(url, ms)
        guard self.job == job, let image else { return }
        stills[id] = image
    }

    /// Off-screen renders only.
    func preview(_ state: State, stills: [Int: CGImage] = [:]) {
        self.state = state
        self.stills = stills
    }
}
