//
//  LabNewbieThisMacTests.swift
//
//  A Newbie run on This Mac (R54) over a pretend desktop, pretend panels and the runner tests' pretend machine:
//  nothing is hidden, activated, shown or watched for real.
//
import XCTest

@MainActor
final class LabNewbieFakeDesktop: LabNewbieDesktop {
    let app = LabNewbieApp(name: "Safari", bundleID: "com.apple.Safari", pid: 100)
    var running = true
    var frontPID: Int32? = 1
    let ownPID: Int32 = 1
    var comesToFront = true
    var extra: [LabDesktopWindow] = []
    var screen = LabDesktopScreen(display: CGRect(x: 0, y: 0, width: 640, height: 400),
                                  visible: CGRect(x: 0, y: 25, width: 640, height: 355), cursorLayer: 1000)
    var secondsSinceKey = 1e6
    private(set) var log: [String] = []
    var watcher: ((LabPersonInput) -> Void)?

    func apps() -> [LabNewbieApp] { [app] }
    func isRunning(_ app: LabNewbieApp) -> Bool { running }
    /// The chosen app has the left of the screen and Mail the right.
    func windows() -> [LabDesktopWindow] {
        extra + [LabDesktopWindow(number: 1, pid: 100, owner: "Safari", bundleID: nil, layer: 0, bounds: CGRect(x: 0, y: 25, width: 400, height: 355)),
                 LabDesktopWindow(number: 2, pid: 7, owner: "Mail", bundleID: nil, layer: 0, bounds: CGRect(x: 400, y: 25, width: 240, height: 355))]
    }
    func activate(_ app: LabNewbieApp, again: Bool) {
        log.append(again ? "activate again" : "activate")
        if comesToFront { frontPID = app.pid }
    }
    func hideLab() { log.append("hide") }
    func showLab() { log.append("show") }
    func watchInput(_ handler: @escaping (LabPersonInput) -> Void) { watcher = handler }
    func stopWatching() { watcher = nil }
    func move(to x: CGFloat) { watcher?(LabPersonInput(kind: .click, location: CGPoint(x: x, y: 200), ms: 0)) }
}

@MainActor
final class LabNewbieFakePanels: LabNewbiePanels {
    var shown = false
    var avoided: [CGPoint] = []
    var clickThrough: [Bool] = []
    let windowNumbers: Set<Int> = [90, 91]
    var cardFrame = CGRect.zero
    func show(machineID: String) { shown = true }
    func avoid(_ point: CGPoint) { avoided.append(point) }
    func setClickThrough(_ on: Bool) { clickThrough.append(on) }
    func close() { shown = false }
}

@MainActor
final class LabNewbieThisMacTests: XCTestCase {
    private var base = LabNewbieFakeMachine()
    private var desktop = LabNewbieFakeDesktop()
    private var panels = LabNewbieFakePanels()
    private var kept: [Bool] = []
    private var shownResults = 0
    private var missing: String?
    private var mac: LabNewbieThisMacMachine!

    override func setUp() async throws {
        base = LabNewbieFakeMachine(); desktop = LabNewbieFakeDesktop(); panels = LabNewbieFakePanels()
        kept = []; shownResults = 0; missing = nil
        mac = LabNewbieThisMacMachine(base: base, app: desktop.app, desktop: desktop, panels: panels, machineID: "this-mac",
                                      keepOn: { [unowned self] in kept.append($0) },
                                      needs: { [unowned self] refused in refused ? missing : nil },
                                      showResults: { [unowned self] in shownResults += 1 }, tickSeconds: 1000)
    }

    private func runner(_ turns: [LabNewbieScript.Turn]) -> (LabNewbieRunner, LabNewbieScript) {
        let script = LabNewbieScript(turns)
        return (LabNewbieRunner(machine: mac, client: { _ in script }), script)
    }

    private var plan: LabNewbiePlan { LabNewbiePlan(persona: "A teacher.", tasks: ["Open it."], model: .haiku, app: desktop.app) }

    private func wait(_ what: String, _ done: @escaping () -> Bool) async throws {
        let end = Date().addingTimeInterval(20)
        while !done(), Date() < end { try await Task.sleep(nanoseconds: 2_000_000) }
        XCTAssertTrue(done(), what)
    }

    private func assertPutBack() {
        XCTAssertFalse(base.hasControl, "no control is left held")
        XCTAssertNil(desktop.watcher, "nothing still watches the mouse")
        XCTAssertFalse(panels.shown)
        XCTAssertEqual(kept, [true, false])
        XCTAssertEqual(shownResults, 1)
    }

    private let inside = LabNewbieScript.Turn.call("click", ["x": 100, "y": 100])
    private let outside = LabNewbieScript.Turn.call("click", ["x": 500, "y": 100])
    private let done = LabNewbieScript.Turn.call("done", ["claim": "open"])

    func testItStepsAsideClicksInsideAndPutsLabBack() async throws {
        let (run, _) = runner([inside, done])
        run.start(plan)
        try await wait("finished") { run.phase == .finished }
        XCTAssertEqual(desktop.log, ["activate", "hide", "show"])
        XCTAssertEqual(base.performed.count, 1)
        XCTAssertNil(run.steps[0].problem)
        XCTAssertEqual(panels.avoided, [CGPoint(x: 100, y: 100)], "the card gets out of the way first")
        XCTAssertEqual(panels.clickThrough.prefix(2), [true, false])
        assertPutBack()
    }

    func testOutsideTheAppIsNotSentAndTheRunGoesOn() async throws {
        let (run, _) = runner([outside, .call("key", ["name": "cmd+Tab"]), .call("key", ["name": "Return"]), done])
        run.start(plan)
        try await wait("finished") { run.phase == .finished }
        XCTAssertEqual(run.steps[0].problem, "Not done: that is outside Safari.")
        XCTAssertEqual(run.steps[1].problem, "Not done: that key would leave Safari.")
        XCTAssertNil(run.steps[2].problem)
        XCTAssertEqual(base.performed, [.key("Return")])
        XCTAssertEqual(run.results.map(\.outcome), [.done])
        assertPutBack()
    }

    func testTheMousePausesAndResumeStepsAsideAgain() async throws {
        let (run, script) = runner([.hang, done])
        run.start(plan)
        try await wait("thinking") { script.requests.count == 1 }
        XCTAssertTrue(base.hasControl)
        desktop.move(to: 300)
        XCTAssertEqual(run.phase, .paused(why: "You stepped in."))
        XCTAssertFalse(base.hasControl)
        XCTAssertNil(desktop.watcher)
        XCTAssertTrue(panels.shown, "Resume and Stop stay at hand")
        desktop.frontPID = 1
        run.resume()
        try await wait("finished") { run.phase == .finished }
        XCTAssertEqual(desktop.log, ["activate", "hide", "activate", "hide", "show"])
        assertPutBack()
    }

    func testStopPutsEverythingBack() async throws {
        let (run, script) = runner([.hang])
        run.start(plan)
        try await wait("thinking") { script.requests.count == 1 }
        run.stop()
        XCTAssertEqual(run.results.map(\.outcome), [.stopped])
        assertPutBack()
    }

    func testTheAppQuittingEndsTheRun() async throws {
        let (run, script) = runner([.hang])
        run.start(plan)
        try await wait("thinking") { script.requests.count == 1 }
        desktop.running = false
        mac.tick()
        XCTAssertEqual(run.results, [LabNewbieTaskResult(task: 0, outcome: .failed, reason: "Safari was closed.")])
        assertPutBack()
    }

    func testTheMachineDroppingEndsTheRun() async throws {
        let (run, script) = runner([.hang])
        run.start(plan)
        try await wait("thinking") { script.requests.count == 1 }
        base.isConnected = false
        mac.tick()
        XCTAssertEqual(run.results.map(\.reason), ["The machine dropped."])
        assertPutBack()
    }

    func testAnotherAppComingForwardIsSentBackThenItPauses() async throws {
        let (run, script) = runner([.hang])
        run.start(plan)
        try await wait("thinking") { script.requests.count == 1 }
        for expected in ["activate again", "activate again", nil] {
            desktop.frontPID = 7
            base.nowMs += 5000
            let before = desktop.log.count
            mac.tick()
            XCTAssertEqual(desktop.log.dropFirst(before).first, expected)
        }
        XCTAssertEqual(run.phase, .paused(why: LabNewbieThisMacMachine.stoodAside))
        run.stop()
    }

    func testThePersonsKeyPausesButItsOwnDoNot() async throws {
        let (run, script) = runner([.hang])
        run.start(plan)
        try await wait("thinking") { script.requests.count == 1 }
        base.nowMs += 10_000
        desktop.secondsSinceKey = 60
        mac.tick()
        XCTAssertNotEqual(run.phase, .paused(why: "You stepped in."), "a key from before the run")
        let problem = await mac.perform(.type("hello"))
        XCTAssertNil(problem)
        desktop.secondsSinceKey = 0.1
        mac.tick()
        XCTAssertNotEqual(run.phase, .paused(why: "You stepped in."), "its own typing")
        base.nowMs += 10_000
        mac.tick()
        XCTAssertEqual(run.phase, .paused(why: "You stepped in."))
        run.stop()
    }

    func testARefusedControlSaysWhatToAllow() async throws {
        base.refuseControl = "Could not take control of This Mac."
        missing = LabNewbieThisMacMachine.needsAccessibility
        let (run, script) = runner([done])
        run.start(plan)
        try await wait("finished") { run.phase == .finished }
        XCTAssertEqual(run.results.map(\.reason), [LabNewbieThisMacMachine.needsAccessibility])
        XCTAssertTrue(script.requests.isEmpty)
        XCTAssertEqual(desktop.log, [], "Lab never hid")
        assertPutBack()
    }

    func testAnAppThatNeverComesForwardEndsTheRun() async throws {
        desktop.comesToFront = false
        let (run, script) = runner([done])
        run.start(plan)
        try await wait("finished") { run.phase == .finished }
        XCTAssertEqual(run.results.map(\.reason), ["Safari did not come to the front."])
        XCTAssertEqual(desktop.log, ["activate", "hide", "activate again", "show"])
        XCTAssertTrue(script.requests.isEmpty)
        assertPutBack()
    }
}
