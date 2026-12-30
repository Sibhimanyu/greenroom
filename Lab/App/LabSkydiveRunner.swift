//
//  LabSkydiveRunner.swift
//
//  A Skydive run (R53): look, ask the model, show where it is about to click, act, wait for the screen to settle.
//  Tasks run one after another, each with an empty history; the step and time limits are per task and paused time
//  does not count. Every way out (done, give up, limit, stop, a lost machine, a failing model) and every pause gives
//  control back. The machine is behind `LabSkydiveMachine` (the real one is in LabSkydiveLab.swift).
//
import Combine
import CoreGraphics
import Foundation

/// The running take a step is written beside, and where its clock is.
struct LabSkydiveTake: Equatable {
    var takeURL: URL
    /// The machine's name in file names.
    var folderName: String
    var ms: Int
}

@MainActor
protocol LabSkydiveMachine: AnyObject {
    var isConnected: Bool { get }
    /// The machine is not answering: what is sent to it is dropped.
    var inputPaused: Bool { get }
    var hasControl: Bool { get }
    /// The observer's own click or key into the live picture, or their Take control.
    var onObserver: (() -> Void)? { get set }
    /// Any clock that only goes forward.
    var nowMs: Int { get }
    var take: LabSkydiveTake? { get }
    /// Nil when control is held, else why it is not.
    func takeControl() async -> String?
    func giveBackControl()
    /// The screen as it is now, nil while there is no picture.
    func picture() async -> CGImage?
    /// Nil when it was sent, else why it was not.
    func perform(_ action: LabSkydiveAction) async -> String?
    func sleep(ms: Int) async throws
}

@MainActor
final class LabSkydiveRunner: ObservableObject {
    @Published private(set) var phase: LabSkydivePhase = .idle
    @Published private(set) var steps: [LabSkydiveStep] = []
    @Published private(set) var results: [LabSkydiveTaskResult] = []
    /// Where it is about to click (0 to 1, from the top left), shown a moment before the click.
    @Published private(set) var aim: CGPoint?
    /// The index in the plan's tasks of the one being done.
    @Published private(set) var task = 0
    @Published private(set) var plan: LabSkydivePlan?

    static let aimMs = 700
    static let stillMs = 400
    static let settleMs = 3000
    static let firstPictureMs = 10_000
    private static let pollMs = 100

    private let machine: LabSkydiveMachine
    private let client: (LabSkydiveModel) -> LabSkydiveModelClient
    private var runTask: Task<Void, Never>?
    private var request: Task<LabSkydiveToolCall, Error>?
    /// Counts runs: an old loop that wakes up finds it moved on and leaves.
    private var run = 0
    /// Counts pauses: what was thought before one is not acted on.
    private var pauses = 0
    private var pausedWhy: String?
    private var holding = false
    private var startedMs = 0
    private var stepTake: [Int: URL] = [:]
    private var resultTake: [Int: URL] = [:]

    init(machine: LabSkydiveMachine, client: @escaping (LabSkydiveModel) -> LabSkydiveModelClient = LabSkydiveModels.client(for:)) {
        self.machine = machine
        self.client = client
        machine.onObserver = { [weak self] in self?.pause(why: "You stepped in.") }
    }

    var isRunning: Bool { phase != .idle && phase != .finished }

    func start(_ plan: LabSkydivePlan) {
        guard !isRunning, !plan.tasks.isEmpty else { return }
        run += 1
        let id = run, model = client(plan.model)
        self.plan = plan
        steps = []; results = []; task = 0; aim = nil; pausedWhy = nil; holding = false
        stepTake = [:]; resultTake = [:]
        startedMs = machine.nowMs
        phase = .looking
        runTask = Task { [weak self] in await self?.loop(id, plan, model) }
    }

    func pause(why: String = "Paused.") {
        guard isRunning, pausedWhy == nil else { return }
        pausedWhy = why
        pauses += 1
        request?.cancel()
        giveBack()
        aim = nil
        phase = .paused(why: why)
    }

    func resume() {
        guard isRunning, pausedWhy != nil else { return }
        pausedWhy = nil
        phase = .looking
    }

    func stop() {
        guard isRunning, let plan else { return }
        run += 1
        runTask?.cancel()
        request?.cancel()
        finishRest(from: task, of: plan, .stopped, "You stopped it.")
        end()
    }

    // MARK: Ending

    private func giveBack() {
        machine.giveBackControl()
        holding = false
    }

    private func end() {
        giveBack()
        aim = nil
        pausedWhy = nil
        phase = .finished
    }

    private func finishRest(from first: Int, of plan: LabSkydivePlan, _ outcome: LabSkydiveOutcome, _ reason: String) {
        for i in first..<plan.tasks.count where !results.contains(where: { $0.task == i }) { note(LabSkydiveTaskResult(task: i, outcome: outcome, reason: reason)) }
    }

    // MARK: The loop

    private struct Ending {
        var outcome: LabSkydiveOutcome
        var reason: String
        /// The other tasks cannot be done either.
        var fatal = false
    }

    private func live(_ id: Int) -> Bool { id == run && !Task.isCancelled }

    private func loop(_ id: Int, _ plan: LabSkydivePlan, _ model: LabSkydiveModelClient) async {
        for (index, words) in plan.tasks.enumerated() {
            task = index
            let ending = await attempt(id, plan, LabSkydiveBrief(persona: plan.persona, task: words), model)
            guard live(id), let ending else { return }
            note(LabSkydiveTaskResult(task: index, outcome: ending.outcome, reason: ending.reason))
            if ending.fatal { finishRest(from: index + 1, of: plan, ending.outcome, ending.reason); break }
        }
        guard live(id) else { return }
        end()
    }

    /// One task, from an empty history. Nil when the run was stopped meanwhile.
    private func attempt(_ id: Int, _ plan: LabSkydivePlan, _ brief: LabSkydiveBrief, _ model: LabSkydiveModelClient) async -> Ending? {
        let lost = Ending(outcome: .failed, reason: "The machine dropped.", fatal: true)
        var history: [LabSkydiveMemory] = []
        var previous: LabSkydivePicture?
        var bad = 0, activeMs = 0, taken = 0
        var retry: String?
        while live(id) {
            guard machine.isConnected else { return lost }
            if let why = pausedWhy {
                phase = .paused(why: why)
                try? await machine.sleep(ms: Self.pollMs)
                continue
            }
            if machine.inputPaused {
                phase = .paused(why: "The machine isn\u{2019}t answering; input is paused.")
                try? await machine.sleep(ms: Self.pollMs)
                continue
            }
            if let reason = LabSkydiveBrain.limitReason(steps: taken, activeMs: activeMs, plan: plan) { return Ending(outcome: .limit, reason: reason) }
            if holding, !machine.hasControl { pause(why: "Control of the machine ended."); continue }
            let started = machine.nowMs
            defer { activeMs += machine.nowMs - started }
            let paused = pauses
            if !holding {
                phase = .looking
                holding = true
                let refused = await machine.takeControl()
                guard live(id) else { if !isRunning { giveBack() }; return nil }
                if paused != pauses { giveBack(); continue }
                if let refused {
                    holding = false
                    return machine.isConnected ? Ending(outcome: .failed, reason: refused, fatal: true) : lost
                }
            }

            // Look.
            phase = .looking
            let seen = await settled(id)
            guard live(id) else { return nil }
            if paused != pauses || machine.inputPaused { continue }
            guard let seen, let picture = LabSkydiveScreen.picture(seen) else {
                return machine.isConnected ? Ending(outcome: .failed, reason: "No picture came from the machine.", fatal: true) : lost
            }

            // Think.
            phase = .thinking
            var ask = LabSkydiveBrain.request(brief: brief, history: history, pictures: [previous, picture].compactMap { $0 }, retry: retry,
                                              grid: model.positionGrid, json: model.answersInJSON)
            ask.screen = seen
            let move: LabSkydiveMove
            do {
                let call = try await answer(model, ask)
                move = try LabSkydiveBrain.decode(call, width: model.positionGrid ?? picture.width, height: model.positionGrid ?? picture.height)
            } catch {
                guard live(id) else { return nil }
                if paused != pauses || error is CancellationError { continue }
                let failure = (error as? LabSkydiveModelError)
                    ?? (error as? LabSkydiveBadAnswer).map { .badAnswer($0.why) } ?? .server(error.localizedDescription)
                let words = failure.errorDescription ?? "The model failed."
                if failure.isFatal { return Ending(outcome: .failed, reason: words, fatal: true) }
                bad += 1
                if case .badAnswer(let why) = failure { retry = why }
                // The first of a run of failures is tried again quietly.
                if bad > 1 {
                    taken += 1
                    add(LabSkydiveStep(id: steps.count + 1, task: task, atMs: atMs(), thought: "", action: nil, expect: "", problem: words))
                    history.append(LabSkydiveMemory(action: nil, expect: "", screenChanged: nil, failed: true))
                }
                if bad >= LabSkydiveBrain.badAnswersToStop {
                    return Ending(outcome: .failed, reason: "The model failed \(bad) times in a row. \(words)")
                }
                if case .rateLimited(let after) = failure { try? await machine.sleep(ms: Int(min(60, max(1, after)) * 1000)) }
                else if case .badAnswer = failure {} else { try? await machine.sleep(ms: 2000) }
                continue
            }
            guard live(id) else { return nil }
            if paused != pauses { continue }
            bad = 0; retry = nil; taken += 1

            // Said before it is done: the window shows the thought and, for a click, the ring.
            var step = LabSkydiveStep(id: steps.count + 1, task: task, atMs: atMs(), thought: move.thought, action: move.action, expect: move.expect)
            switch move.action {
            case .done(let claim): add(step); return Ending(outcome: .done, reason: claim)
            case .giveUp(let reason): add(step); return Ending(outcome: .gaveUp, reason: reason)
            default: break
            }
            phase = .acting
            add(step)
            var point: CGPoint?
            if case let .click(x, y, _, _) = move.action { point = CGPoint(x: x, y: y) }
            if case let .scroll(x, y, _, _) = move.action { point = CGPoint(x: x, y: y) }
            if let point {
                aim = point
                try? await machine.sleep(ms: Self.aimMs)
                guard live(id) else { return nil }
                aim = nil
            }
            var problem: String?
            if paused != pauses { problem = "Not done: the run was paused." }
            else if !machine.isConnected { problem = "Not done: the machine dropped." }
            else if machine.inputPaused { problem = "Not done: the machine isn\u{2019}t answering; input is paused." }
            else if !machine.hasControl { problem = "Not done: control of the machine ended." }
            else if case .wait(let seconds) = move.action { try? await machine.sleep(ms: Int(seconds * 1000)) }
            else { problem = await machine.perform(move.action) }
            guard live(id) else { return nil }
            step.atMs = max(step.atMs, atMs())
            step.problem = problem
            if problem == nil {
                let after = await settled(id)
                guard live(id) else { return nil }
                step.screenChanged = after.map { LabSkydiveScreen.changed(seen, $0) }
            }
            update(step)
            history.append(LabSkydiveMemory(action: move.action, expect: move.expect, screenChanged: step.screenChanged, failed: problem != nil))
            previous = picture
        }
        return nil
    }

    /// The model's answer, in a task of its own so that Pause and Stop end the request at once.
    private func answer(_ model: LabSkydiveModelClient, _ ask: LabSkydiveRequest) async throws -> LabSkydiveToolCall {
        let task = Task.detached { try await model.reply(to: ask) }
        request = task
        defer { request = nil }
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    /// The screen once it has been still for a moment, or as it is after a few seconds.
    private func settled(_ id: Int) async -> CGImage? {
        let start = machine.nowMs
        var last = await machine.picture()
        var since = machine.nowMs
        while live(id), machine.isConnected {
            if machine.nowMs - start >= (last == nil ? Self.firstPictureMs : Self.settleMs) { break }
            try? await machine.sleep(ms: Self.pollMs)
            guard let now = await machine.picture() else { continue }
            if let before = last, !LabSkydiveScreen.changed(before, now) {
                if machine.nowMs - since >= Self.stillMs { return now }
            } else {
                last = now
                since = machine.nowMs
            }
        }
        return last
    }

    // MARK: Steps, results and their file

    private func atMs() -> Int { machine.take?.ms ?? max(0, machine.nowMs - startedMs) }

    private func add(_ step: LabSkydiveStep) {
        steps.append(step)
        if let take = machine.take { stepTake[step.id] = url(take) }
        save(stepTake[step.id])
    }

    private func update(_ step: LabSkydiveStep) {
        guard let i = steps.firstIndex(where: { $0.id == step.id }) else { return }
        steps[i] = step
        save(stepTake[step.id])
    }

    private func note(_ result: LabSkydiveTaskResult) {
        results.append(result)
        // A take that has just ended still gets the result of the task it holds steps of.
        let target = machine.take.map(url) ?? steps.last(where: { $0.task == result.task }).flatMap { stepTake[$0.id] }
        resultTake[result.task] = target
        save(target)
    }

    private func url(_ take: LabSkydiveTake) -> URL { LabTakeFiles.skydiveURL(device: take.folderName, for: take.takeURL) }

    /// Rewrites one take's file whole, at every change: a crash keeps what was done.
    private func save(_ url: URL?) {
        guard let url, let plan else { return }
        let file = LabSkydiveFile(plan: plan, steps: steps.filter { stepTake[$0.id] == url }, results: results.filter { resultTake[$0.task] == url })
        do { try JSONEncoder().encode(file).write(to: url, options: .atomic) }
        catch { LabLog.log("skydive: the run could not be written (\((error as NSError).code))") }
    }
}
