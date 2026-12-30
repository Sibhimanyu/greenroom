//
//  LabNewbieThisMac.swift
//
//  Newbie on This Mac (R54): the machine a run sees there. It wraps the ordinary one and adds what using the person's
//  own mouse and keyboard needs: Lab steps out of the way, the chosen app comes to the front, every action is checked
//  to stay inside that app, the person's own hand pauses the run, and everything is put back at the end.
//
import AppKit
import Foundation

@MainActor
final class LabNewbieThisMacMachine: LabNewbieMachine {
    static let frontWaitMs = 6000
    /// After this long not in front, the app is opened through macOS.
    static let askAgainMs = 1500
    static let switchesToPause = 3
    /// The card stays click-through this long after a click is sent.
    static let clickThroughMs = 400
    /// Keys pressed this long after Newbie last sent keys are the person's.
    static let keyQuietMs = 2000

    static let stoodAside = "Another app kept coming to the front, so it stopped."
    static let needsAccessibility = "Newbie cannot click or type yet. In System Settings, open Privacy & Security, "
        + "then Accessibility, and turn on Greenroom Lab Helper. Then start again."
    static let needsScreen = "Newbie cannot see the screen yet. In System Settings, open Privacy & Security, "
        + "then Screen & System Audio Recording, and turn on Greenroom Lab Helper. Then start again."

    private let base: LabNewbieMachine
    private let app: LabNewbieApp
    private let desktop: LabNewbieDesktop
    private let panels: LabNewbiePanels
    private let machineID: String
    /// Keeps This Mac on with a full stream, or lets it go.
    private let keepOn: (Bool) -> Void
    /// What has to be allowed on this Mac, in words, nil when nothing. `refused`: control has just been refused.
    private let needs: (_ refused: Bool) -> String?
    /// Lab's window with the results.
    private let showResults: () -> Void
    private let tickNanoseconds: UInt64

    var onObserver: (() -> Void)? { didSet { base.onObserver = onObserver } }
    var onLost: ((String) -> Void)?
    var onPause: ((String) -> Void)?

    /// Counts endings: a start still on its way when the run ends does nothing more.
    private var generation = 0
    private var on = false
    /// The run holds control and Lab is out of the way: the person is watched for.
    private var armed = false
    private var hidden = false
    private var switches = 0
    private var switchedMs = 0
    private var keysAfterMs = 0
    private var nudge = LabNewbieNudge(armedMs: 0)
    private var watch: Task<Void, Never>?
    private var activity: NSObjectProtocol?
    private var quitting: NSObjectProtocol?

    init(base: LabNewbieMachine, app: LabNewbieApp, desktop: LabNewbieDesktop, panels: LabNewbiePanels, machineID: String,
         keepOn: @escaping (Bool) -> Void, needs: @escaping (Bool) -> String?, showResults: @escaping () -> Void,
         tickSeconds: Double = 0.2) {
        self.base = base; self.app = app; self.desktop = desktop; self.panels = panels; self.machineID = machineID
        self.keepOn = keepOn; self.needs = needs; self.showResults = showResults
        tickNanoseconds = UInt64(tickSeconds * 1e9)
    }

    var isConnected: Bool { base.isConnected }
    var inputPaused: Bool { base.inputPaused }
    var hasControl: Bool { base.hasControl }
    var nowMs: Int { base.nowMs }
    var take: LabNewbieTake? { base.take }
    func picture() async -> CGImage? { await base.picture() }
    func sleep(ms: Int) async throws { try await base.sleep(ms: ms) }

    /// A new task: the count of other apps coming forward starts again.
    func taskStarted() { switches = 0 }

    // MARK: Start and Resume

    func takeControl() async -> String? {
        let mine = generation
        guard desktop.isRunning(app) else { return "\(app.name) is not open any more." }
        begin()
        if let why = needs(false) { return why }
        if let why = await base.takeControl() { return needs(true) ?? why }
        guard mine == generation, !Task.isCancelled else { base.giveBackControl(); return "Stopped." }
        let front = await stepAside(mine)
        guard mine == generation, !Task.isCancelled else { base.giveBackControl(); return "Stopped." }
        // Paused from the card meanwhile: the control was given back, and nothing is watched.
        guard base.hasControl else { return nil }
        guard front else { base.giveBackControl(); return "\(app.name) did not come to the front." }
        arm()
        return nil
    }

    private func begin() {
        guard !on else { return }
        on = true
        keepOn(true)
        activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleDisplaySleepDisabled], reason: "Newbie on This Mac")
        quitting = NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.quit() }
        }
        watch = Task { [weak self, wait = tickNanoseconds] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: wait)
                if Task.isCancelled { return }
                self?.tick()
            }
        }
    }

    /// The card up, Lab hidden, the chosen app in front. False when it did not get there.
    private func stepAside(_ mine: Int) async -> Bool {
        panels.show(machineID: machineID)
        // While Lab is still the active app macOS lets it hand the front over.
        if desktop.frontPID != app.pid { desktop.activate(app, again: false) }
        desktop.hideLab()
        hidden = true
        let start = base.nowMs
        var askedAgain = false
        while desktop.frontPID != app.pid {
            if base.nowMs - start >= Self.frontWaitMs || mine != generation { return false }
            if !askedAgain, base.nowMs - start >= Self.askAgainMs { askedAgain = true; desktop.activate(app, again: true) }
            do { try await base.sleep(ms: 100) } catch { return false }
        }
        return mine == generation
    }

    private func arm() {
        armed = true
        switches = 0
        switchedMs = base.nowMs
        keysAfterMs = base.nowMs + LabNewbieNudge.graceMs
        nudge = LabNewbieNudge(armedMs: base.nowMs)
        desktop.watchInput { [weak self] in self?.saw($0) }
    }

    private func disarm() {
        armed = false
        desktop.stopWatching()
        panels.setClickThrough(false)
    }

    private func saw(_ input: LabPersonInput) {
        guard armed else { return }
        var input = input
        input.ms = base.nowMs
        if nudge.steppedIn(input, card: panels.cardFrame) { onObserver?() }
    }

    /// A few times a second: the machine and the app still there, no key from the person, the app still in front.
    func tick() {
        guard on else { return }
        if !base.isConnected { onLost?("The machine dropped."); return }
        if !desktop.isRunning(app) { onLost?("\(app.name) was closed."); return }
        guard armed else { return }
        let now = base.nowMs
        if now - Int(min(desktop.secondsSinceKey, 1e6) * 1000) > keysAfterMs { onObserver?(); return }
        guard let front = desktop.frontPID, front != app.pid, now - switchedMs >= Self.askAgainMs else { return }
        switchedMs = now
        switches += 1
        // Lab itself in front: the person opened it.
        if front == desktop.ownPID { onPause?("You opened Greenroom Lab.") }
        else if switches >= Self.switchesToPause { onPause?(Self.stoodAside) }
        else { desktop.activate(app, again: true) }
    }

    // MARK: Every action

    func perform(_ action: LabNewbieAction) async -> String? {
        guard armed else { return "Not done: the run was paused." }
        var point: CGPoint?
        let screen = desktop.screen
        switch action {
        case let .click(x, y, _, _), let .scroll(x, y, _, _):
            let p = CGPoint(x: screen.display.minX + x * screen.display.width, y: screen.display.minY + y * screen.display.height)
            if let why = LabNewbieSafety.pointProblem(p, app: app, windows: desktop.windows(), screen: screen,
                                                      passThrough: panels.windowNumbers) { return why }
            point = p
        case .key(let name):
            if let stroke = LabNewbieBrain.keyStroke(name) {
                if LabNewbieSafety.leavesApp(stroke) { return LabNewbieSafety.leavesWords(app) }
                if LabNewbieSafety.pastes(stroke) { return LabNewbieSafety.pasteWords }
            }
            if let why = keyboardProblem(screen) { return why }
            keysSent(1)
        case .type(let text):
            if let why = keyboardProblem(screen) { return why }
            keysSent(text.count)
        case .wait, .done, .giveUp: break
        }
        if let point {
            panels.avoid(point)
            panels.setClickThrough(true)
        }
        let problem = await base.perform(action)
        if point != nil {
            try? await base.sleep(ms: Self.clickThroughMs)
            panels.setClickThrough(false)
        }
        if case .type(let text) = action { keysSent(text.count) }
        return problem
    }

    private func keyboardProblem(_ screen: LabDesktopScreen) -> String? {
        LabNewbieSafety.keyboardProblem(app: app, front: desktop.frontPID, windows: desktop.windows(), screen: screen)
    }

    /// Keys of Newbie's own are on their way: a while without looking for the person's.
    private func keysSent(_ count: Int) { keysAfterMs = base.nowMs + Self.keyQuietMs + 20 * count }

    // MARK: Ending

    func giveBackControl() {
        disarm()
        base.giveBackControl()
    }

    func finished() {
        generation += 1
        release()
        // Lab back, with the results, also when the run ended before it could step aside.
        if hidden { desktop.showLab(); hidden = false }
        showResults()
    }

    private func release() {
        disarm()
        watch?.cancel(); watch = nil
        panels.close()
        if on { keepOn(false); on = false }
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
        if let quitting { NotificationCenter.default.removeObserver(quitting) }
        quitting = nil
    }

    /// Lab is quitting: nothing stays held or on screen.
    private func quit() {
        generation += 1
        base.giveBackControl()
        release()
    }
}
