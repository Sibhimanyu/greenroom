//
//  LabNewbieViewState.swift
//
//  What Newbie's screens show (values in) and what they ask for (closures out), and the one place the engine is wired
//  in: `LabNewbie.shared.connect(_:)`. The screens never talk to the engine themselves.
//
import CoreGraphics
import Foundation

/// One machine's run, as the engine publishes it.
struct LabNewbieViewState: Equatable {
    var phase = LabNewbiePhase.idle
    var plan: LabNewbiePlan?
    var steps: [LabNewbieStep] = []
    var results: [LabNewbieTaskResult] = []
    /// Where it is about to click or scroll, 0...1 of the screen picture from the top left. Published a moment before
    /// the click; nil when there is nothing to point at.
    var aim: CGPoint?

    var isRunning: Bool { phase != .idle && phase != .finished }
    var isShown: Bool { phase != .idle && plan != nil }

    /// The ring on the live picture.
    var mark: LabNewbieAim? {
        guard isRunning, let aim, let plan else { return nil }
        let task = LabNewbieRules.currentTask(steps: steps, results: results, count: plan.tasks.count)
        return LabNewbieAim(point: aim, label: LabNewbieWords.aimLabel(LabNewbieRules.currentStep(steps, task: task)?.action))
    }
}

struct LabNewbieAim: Equatable {
    var point: CGPoint
    var label: String
}

/// What the card can ask for.
struct LabNewbieActions {
    var pause: () -> Void = {}
    var resume: () -> Void = {}
    var stop: () -> Void = {}
    /// Put finished results away.
    var close: () -> Void = {}
    /// Open the set-up again.
    var again: () -> Void = {}
}

/// What the engine does for the screens. It answers by calling `publish` and `setModels` on `LabNewbie.shared`.
@MainActor protocol LabNewbieEngine: AnyObject {
    /// The set-up sheet opened: publish the Ollama models that can play, and whether a Haiku key is saved.
    func refreshModels()
    /// Called before `start`, only when the person typed a key. Keep it in the Keychain; never log it.
    func saveHaikuKey(_ key: String)
    func start(_ plan: LabNewbiePlan, on machineID: String)
    func pause(_ machineID: String)
    func resume(_ machineID: String)
    func stop(_ machineID: String)
}

@MainActor
final class LabNewbie: ObservableObject {
    static let shared = LabNewbie()

    @Published private(set) var states: [String: LabNewbieViewState] = [:]
    @Published private(set) var ollamaModels: [String] = []
    @Published private(set) var hasHaikuKey = false
    @Published private(set) var engine: LabNewbieEngine?
    /// The set-up sheet's words, kept between openings.
    var draft = LabNewbieDraft()
    /// Opens a machine's window (set by the main window): where This Mac's results are shown when a run ends.
    var showMachine: ((String) -> Void)?

    var isReady: Bool { engine != nil }

    // MARK: - CONNECT THE ENGINE HERE

    /// Call once at launch (`LabModel`). Until then Start is unavailable and says why.
    func connect(_ engine: LabNewbieEngine) { self.engine = engine }

    // MARK: - The engine publishes

    func publish(_ state: LabNewbieViewState, on machineID: String) { states[machineID] = state }

    func setModels(ollama: [String], haikuKeySaved: Bool) {
        ollamaModels = ollama
        hasHaikuKey = haikuKeySaved
    }

    // MARK: - The screens read and ask

    func state(on machineID: String) -> LabNewbieViewState { states[machineID] ?? LabNewbieViewState() }

    func clear(on machineID: String) { states[machineID] = nil }

    /// Stops a run there, if one is going.
    func stopRun(on machineID: String) { if state(on: machineID).isRunning { engine?.stop(machineID) } }

    /// Pauses a run there, if one is going. Resume is the observer's own press.
    func pauseRun(on machineID: String) { if state(on: machineID).isRunning { engine?.pause(machineID) } }

    func actions(on id: String, again: @escaping () -> Void = {}) -> LabNewbieActions {
        LabNewbieActions(pause: { [weak self] in self?.engine?.pause(id) },
                          resume: { [weak self] in self?.engine?.resume(id) },
                          stop: { [weak self] in self?.engine?.stop(id) },
                          close: { [weak self] in self?.clear(on: id) },
                          again: again)
    }

    func openBlockReason(on id: String, name: String, connected: Bool, controlledBy: String?) -> String? {
        LabNewbieRules.openBlockReason(name: name, connected: connected, controlledBy: controlledBy, running: state(on: id).isRunning)
    }
}
