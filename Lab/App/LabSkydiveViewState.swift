//
//  LabSkydiveViewState.swift
//
//  What Skydive's screens show (values in) and what they ask for (closures out), and the one place the engine is wired
//  in: `LabSkydive.shared.connect(_:)`. The screens never talk to the engine themselves.
//
import CoreGraphics
import Foundation

/// One machine's run, as the engine publishes it.
struct LabSkydiveViewState: Equatable {
    var phase = LabSkydivePhase.idle
    var plan: LabSkydivePlan?
    var steps: [LabSkydiveStep] = []
    var results: [LabSkydiveTaskResult] = []
    /// Where it is about to click or scroll, 0...1 of the screen picture from the top left. Published a moment before
    /// the click; nil when there is nothing to point at.
    var aim: CGPoint?

    var isRunning: Bool { phase != .idle && phase != .finished }
    var isShown: Bool { phase != .idle && plan != nil }

    /// The ring on the live picture.
    var mark: LabSkydiveAim? {
        guard isRunning, let aim, let plan else { return nil }
        let task = LabSkydiveRules.currentTask(steps: steps, results: results, count: plan.tasks.count)
        return LabSkydiveAim(point: aim, label: LabSkydiveWords.aimLabel(LabSkydiveRules.currentStep(steps, task: task)?.action))
    }
}

struct LabSkydiveAim: Equatable {
    var point: CGPoint
    var label: String
}

/// What the card can ask for.
struct LabSkydiveActions {
    var pause: () -> Void = {}
    var resume: () -> Void = {}
    var stop: () -> Void = {}
    /// Put finished results away.
    var close: () -> Void = {}
    /// Open the set-up again.
    var again: () -> Void = {}
}

/// What the engine does for the screens. It answers by calling `publish` and `setModels` on `LabSkydive.shared`.
@MainActor protocol LabSkydiveEngine: AnyObject {
    /// The set-up sheet opened: publish the Ollama models that can play, and whether a Haiku key is saved.
    func refreshModels()
    /// Called before `start`, only when the person typed a key. Keep it in the Keychain; never log it.
    func saveHaikuKey(_ key: String)
    func start(_ plan: LabSkydivePlan, on machineID: String)
    func pause(_ machineID: String)
    func resume(_ machineID: String)
    func stop(_ machineID: String)
}

@MainActor
final class LabSkydive: ObservableObject {
    static let shared = LabSkydive()

    @Published private(set) var states: [String: LabSkydiveViewState] = [:]
    @Published private(set) var ollamaModels: [String] = []
    @Published private(set) var hasHaikuKey = false
    @Published private(set) var engine: LabSkydiveEngine?
    /// The set-up sheet's words, kept between openings.
    var draft = LabSkydiveDraft()

    var isReady: Bool { engine != nil }

    // MARK: - CONNECT THE ENGINE HERE

    /// Call once at launch (`LabModel`). Until then Start is unavailable and says why.
    func connect(_ engine: LabSkydiveEngine) { self.engine = engine }

    // MARK: - The engine publishes

    func publish(_ state: LabSkydiveViewState, on machineID: String) { states[machineID] = state }

    func setModels(ollama: [String], haikuKeySaved: Bool) {
        ollamaModels = ollama
        hasHaikuKey = haikuKeySaved
    }

    // MARK: - The screens read and ask

    func state(on machineID: String) -> LabSkydiveViewState { states[machineID] ?? LabSkydiveViewState() }

    func clear(on machineID: String) { states[machineID] = nil }

    /// Stops a run there, if one is going.
    func stopRun(on machineID: String) { if state(on: machineID).isRunning { engine?.stop(machineID) } }

    /// Pauses a run there, if one is going. Resume is the observer's own press.
    func pauseRun(on machineID: String) { if state(on: machineID).isRunning { engine?.pause(machineID) } }

    func actions(on id: String, again: @escaping () -> Void = {}) -> LabSkydiveActions {
        LabSkydiveActions(pause: { [weak self] in self?.engine?.pause(id) },
                          resume: { [weak self] in self?.engine?.resume(id) },
                          stop: { [weak self] in self?.engine?.stop(id) },
                          close: { [weak self] in self?.clear(on: id) },
                          again: again)
    }

    func openBlockReason(on id: String, name: String, connected: Bool, controlledBy: String?) -> String? {
        LabSkydiveRules.openBlockReason(name: name, connected: connected, controlledBy: controlledBy, running: state(on: id).isRunning)
    }
}
