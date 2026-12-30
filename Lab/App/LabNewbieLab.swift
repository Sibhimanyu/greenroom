//
//  LabNewbieLab.swift
//
//  Newbie on a real machine (R53): the newest full screen picture from the control room, and the same Take control the
//  observer uses (PROTOCOL.md 6.7). The observer's own click or key in the live picture pauses the run, is not sent,
//  and the control is given back; their Take control pauses it and the control is theirs.
//
import Combine
import CoreGraphics
import Foundation
import VideoToolbox

@MainActor
final class LabNewbieTileMachine: LabNewbieMachine {
    private let fleet: LabControlRoomModel
    private let tile: LabTile
    /// The control is the run's to give back.
    private var took = false {
        didSet { if took { fleet.newbieHolding.insert(tile.id) } else { fleet.newbieHolding.remove(tile.id) } }
    }
    private var observer: AnyCancellable?
    var onObserver: (() -> Void)?

    static let controlWaitSeconds = 10.0

    init(fleet: LabControlRoomModel, tile: LabTile) {
        self.fleet = fleet
        self.tile = tile
        observer = fleet.observerInput.sink { [weak self] seen in
            MainActor.assumeIsolated {
                guard let self, seen.id == self.tile.id else { return }
                if seen.takesControl { self.took = false }
                self.onObserver?()
            }
        }
    }

    var isConnected: Bool { tile.isConnected && fleet.tile(tile.id) === tile }
    var inputPaused: Bool { tile.silentSeconds != nil }
    var hasControl: Bool { tile.inControl }
    var nowMs: Int { Int(ProcessInfo.processInfo.systemUptime * 1000) }
    var take: LabNewbieTake? {
        guard tile.recorded, let running = fleet.runningTake else { return nil }
        return LabNewbieTake(takeURL: running.url, folderName: tile.folderName, ms: running.ms)
    }

    func takeControl() async -> String? {
        guard isConnected else { return "\(tile.label) is not connected." }
        took = true
        if !tile.inControl {
            if let why = fleet.controlBlockReason(for: tile) { took = false; return why }
            fleet.setControl(true, on: tile)
            fleet.refreshStreams()
            let end = Date().addingTimeInterval(Self.controlWaitSeconds)
            while tile.controlPending, !tile.inControl, Date() < end, !Task.isCancelled { try? await Task.sleep(nanoseconds: 100_000_000) }
        }
        if tile.inControl { return nil }
        giveBackControl()
        return "Could not take control of \(tile.label)."
    }

    func giveBackControl() {
        guard took else { return }
        took = false
        fleet.setControl(false, on: tile)
        fleet.refreshStreams()
    }

    func picture() async -> CGImage? {
        guard let picture = fleet.screenPicture(of: tile) else { return nil }
        var image: CGImage?
        VTCreateCGImageFromCVPixelBuffer(picture.buffer, options: nil, imageOut: &image)
        return image
    }

    func perform(_ action: LabNewbieAction) async -> String? {
        guard tile.inControl, !inputPaused else { return "Not done: the machine is not taking input." }
        switch action {
        case let .click(x, y, right, count):
            for i in 0..<count {
                if i > 0 { try? await Task.sleep(nanoseconds: 80_000_000) }
                fleet.newbieInput(.button(x: x, y: y, button: right ? .right : .left, action: .click), on: tile)
            }
        case let .scroll(x, y, dx, dy):
            fleet.newbieInput(.scroll(x: x, y: y, dx: dx, dy: dy), on: tile)
        case .key(let name):
            guard let stroke = LabNewbieBrain.keyStroke(name) else { return "There is no key called \(name)." }
            fleet.send([stroke], to: tile)
        case .type(let text):
            if fleet.typesCharacters(on: tile) {
                let result = await fleet.typeText(text, on: tile)
                return result.ok ? nil : (result.reason ?? "The text could not be typed.")
            }
            let typed = LabTypeRules.strokes(for: text)
            guard typed.unsupported.isEmpty else { return "Some of these characters cannot be typed on this machine." }
            fleet.send(typed.strokes, to: tile)
        case .wait, .done, .giveUp: break
        }
        return nil
    }

    func sleep(ms: Int) async throws { try await Task.sleep(nanoseconds: UInt64(max(0, ms)) * 1_000_000) }
}

/// One run's published values, for the screens.
struct LabNewbieRunState: Equatable {
    var phase = LabNewbiePhase.idle
    var plan: LabNewbiePlan?
    var steps: [LabNewbieStep] = []
    var results: [LabNewbieTaskResult] = []
    var aim: CGPoint?
}

/// Every machine's runs, one at a time per machine: what the screens ask for and what they are told.
@MainActor
final class LabNewbieService: LabNewbieEngine {
    private let fleet: LabControlRoomModel
    private let key: LabNewbieKey
    private let desktop: LabNewbieDesktop
    private let panels: LabNewbiePanels
    private var runners: [String: LabNewbieRunner] = [:]
    private var watches: [String: AnyCancellable] = [:]
    var onState: (String, LabNewbieRunState) -> Void = { _, _ in }
    /// The models on this Mac that can play, and whether a Haiku key is kept.
    var onModels: ([String], Bool) -> Void = { _, _ in }

    init(fleet: LabControlRoomModel, key: LabNewbieKey = LabNewbieKey(), desktop: LabNewbieDesktop? = nil,
         panels: LabNewbiePanels? = nil) {
        self.fleet = fleet
        self.key = key
        let desktop = desktop ?? LabNewbieRealDesktop()
        self.desktop = desktop
        self.panels = panels ?? LabNewbieFloat(desktop: desktop)
    }

    /// Wires this to the screens. Called once at launch (`LabModel`).
    func connect(to screens: LabNewbie) {
        onState = { [weak screens] id, s in
            screens?.publish(LabNewbieViewState(phase: s.phase, plan: s.plan, steps: s.steps, results: s.results, aim: s.aim), on: id)
        }
        onModels = { [weak screens] in screens?.setModels(ollama: $0, haikuKeySaved: $1) }
        screens.connect(self)
    }

    func refreshModels() {
        Task { [weak self] in
            // No Ollama: an empty list, which the sheet says in words.
            let models = (try? await LabNewbieOllama.visionModels()) ?? []
            guard let self else { return }
            self.onModels(models, self.key.exists)
        }
    }

    func saveHaikuKey(_ new: String) {
        if !key.save(new) { fleet.notice = "The key could not be saved in the Keychain." }
    }

    func start(_ plan: LabNewbiePlan, on machineID: String) {
        guard let tile = fleet.tile(machineID), runners[machineID]?.isRunning != true else { return }
        var machine: LabNewbieMachine = LabNewbieTileMachine(fleet: fleet, tile: tile)
        if machineID == LabThisMac.id {
            guard let app = plan.app, desktop.isRunning(app) else {
                fleet.notice = "Newbie did not start: pick an app that is open."
                return
            }
            machine = thisMac(machine, tile: tile, app: app)
        }
        let runner = LabNewbieRunner(machine: machine)
        runners[machineID] = runner
        // The change has happened by the next turn of the main queue.
        watches[machineID] = runner.objectWillChange.receive(on: DispatchQueue.main).sink { [weak self, weak runner] _ in
            MainActor.assumeIsolated {
                guard let self, let runner, self.runners[machineID] === runner else { return }
                self.onState(machineID, LabNewbieRunState(phase: runner.phase, plan: runner.plan, steps: runner.steps, results: runner.results, aim: runner.aim))
            }
        }
        runner.start(plan)
    }

    /// This Mac: the same machine, kept inside the chosen app (`LabNewbieThisMacMachine`).
    private func thisMac(_ base: LabNewbieMachine, tile: LabTile, app: LabNewbieApp) -> LabNewbieMachine {
        LabNewbieThisMacMachine(
            base: base, app: app, desktop: desktop, panels: panels, machineID: tile.id,
            keepOn: { [weak fleet, weak tile] on in if let fleet, let tile { fleet.setNewbieRunning(on, on: tile) } },
            needs: { [weak tile] refused in
                if tile?.permissions?.screen == false { return LabNewbieThisMacMachine.needsScreen }
                return refused && tile?.deniedPermission == .accessibility ? LabNewbieThisMacMachine.needsAccessibility : nil
            },
            showResults: { LabNewbie.shared.showMachine?(LabThisMac.id) })
    }

    func pause(_ machineID: String) { runners[machineID]?.pause(why: "You paused it.") }
    func resume(_ machineID: String) { runners[machineID]?.resume() }
    func stop(_ machineID: String) { runners[machineID]?.stop() }
}
