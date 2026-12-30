//
//  LabSkydiveRulesTests.swift
//
//  Skydive's screens, the pure parts: the words, why it cannot start, the card never covering the point about to be
//  clicked, the ring's label, and that the screens' asks reach the engine.
//
import AppKit
import XCTest

final class LabSkydiveRulesTests: XCTestCase {
    private func why(_ draft: LabSkydiveDraft = LabSkydiveDraft(tasks: ["Buy a kettle"]), ready: Bool = true, machine: String? = nil,
                     keySaved: Bool = true, key: String = "", ollama: [String] = []) -> String? {
        LabSkydiveRules.startBlockReason(draft, ready: ready, machine: machine, keySaved: keySaved, newKey: key, ollama: ollama)
    }

    func testStartReasons() {
        XCTAssertNil(why())
        XCTAssertEqual(why(ready: false), "Skydive is not ready in this version of Lab.")
        XCTAssertEqual(why(machine: "Mac 1 is not connected."), "Mac 1 is not connected.")
        XCTAssertEqual(why(LabSkydiveDraft(preset: nil, ownWords: "  ", tasks: ["x"])), "Say who the tester is.")
        XCTAssertNil(why(LabSkydiveDraft(preset: nil, ownWords: "A retired teacher", tasks: ["x"])))
        XCTAssertEqual(why(LabSkydiveDraft(tasks: [" "])), "Write what it should do.")
        XCTAssertEqual(why(LabSkydiveDraft(tasks: ["a", ""])), "Write task 2, or remove it.")
        XCTAssertEqual(why(LabSkydiveDraft(tasks: ["a", String(repeating: "b", count: 201)])), "Make task 2 one short sentence.")
        XCTAssertEqual(why(LabSkydiveDraft(tasks: [])), "Add a task.")
        XCTAssertEqual(why(keySaved: false), "Paste your Anthropic key, or pick a model on this Mac.")
        XCTAssertNil(why(keySaved: false, key: "sk-test"))
        XCTAssertNil(why(LabSkydiveDraft(tasks: ["a"], model: .ollama("gemma4:latest")), keySaved: false, ollama: ["gemma4:latest"]))
        XCTAssertEqual(why(LabSkydiveDraft(tasks: ["a"], model: .ollama("gone"))), "gone is not on this Mac now. Pick another model.")
    }

    func testPlanIsTrimmed() {
        let plan = LabSkydiveDraft(preset: 1, tasks: ["  Find the basket \n"]).plan
        XCTAssertEqual(plan.persona, "In a hurry, knows similar apps")
        XCTAssertEqual(plan.tasks, ["Find the basket"])
    }

    func testOpenReasons() {
        XCTAssertNil(LabSkydiveRules.openBlockReason(name: "Mac 1", connected: true, controlledBy: nil, running: false))
        XCTAssertEqual(LabSkydiveRules.openBlockReason(name: "Mac 1", connected: false, controlledBy: "Desk", running: true), "Mac 1 is not connected.")
        XCTAssertEqual(LabSkydiveRules.openBlockReason(name: "Mac 1", connected: true, controlledBy: "Desk", running: false), "Controlled by Desk. You can watch.")
        XCTAssertEqual(LabSkydiveRules.openBlockReason(name: "Mac 1", connected: true, controlledBy: nil, running: true), "Skydive is already running on Mac 1.")
    }

    func testWords() {
        XCTAssertEqual(LabSkydiveWords.did(.click(x: 0, y: 0, right: false, count: 2)), "Double-clicked")
        XCTAssertEqual(LabSkydiveWords.did(.click(x: 0, y: 0, right: true, count: 1)), "Right-clicked")
        XCTAssertEqual(LabSkydiveWords.did(.scroll(x: 0, y: 0, dx: 0, dy: 3)), "Scrolled down")
        XCTAssertEqual(LabSkydiveWords.did(.scroll(x: 0, y: 0, dx: 0, dy: -3)), "Scrolled up")
        XCTAssertEqual(LabSkydiveWords.did(.wait(seconds: 1)), "Waited 1 second")
        XCTAssertEqual(LabSkydiveWords.did(.type("a\nb")), "Typed \u{201C}a b\u{201D}")
        XCTAssertEqual(LabSkydiveWords.phase(.acting, action: .click(x: 0, y: 0, right: false, count: 1)), "Clicking")
        XCTAssertEqual(LabSkydiveWords.outcome(.limit, used: 40, maxSteps: 40), "Ran out of steps")
        XCTAssertEqual(LabSkydiveWords.outcome(.limit, used: 12, maxSteps: 40), "Ran out of time")
        XCTAssertEqual(LabSkydiveWords.outcome(nil, used: 0, maxSteps: 40), "Not tried")
        XCTAssertEqual(LabSkydiveWords.modelLine(.haiku), "Pictures of the screen go to Anthropic.")
        XCTAssertEqual(LabSkydiveWords.modelLine(.ollama("x")), "Stays on this Mac.")
    }

    private func step(_ id: Int, task: Int, thought: String = "t") -> LabSkydiveStep {
        LabSkydiveStep(id: id, task: task, atMs: 0, thought: thought, expect: "")
    }

    func testCurrentTaskAndStep() {
        XCTAssertEqual(LabSkydiveRules.currentTask(steps: [], results: [], count: 3), 0)
        let steps = [step(1, task: 0), step(2, task: 0)]
        XCTAssertEqual(LabSkydiveRules.currentTask(steps: steps, results: [], count: 3), 0)
        // The next task before its first step.
        let done = [LabSkydiveTaskResult(task: 0, outcome: .done, reason: "")]
        XCTAssertEqual(LabSkydiveRules.currentTask(steps: steps, results: done, count: 3), 1)
        XCTAssertNil(LabSkydiveRules.currentStep(steps, task: 1))
        XCTAssertEqual(LabSkydiveRules.currentStep(steps, task: 0)?.id, 2)
    }

    func testAnnouncement() {
        XCTAssertEqual(LabSkydiveWords.announcement(phase: .thinking, step: step(1, task: 0, thought: "The basket")), "Skydive thinks: The basket")
        XCTAssertEqual(LabSkydiveWords.announcement(phase: .paused(why: "You took control."), step: nil), "Skydive paused. You took control.")
        XCTAssertEqual(LabSkydiveWords.announcement(phase: .finished, step: nil), "Skydive finished. This was an AI, not a person.")
        XCTAssertNil(LabSkydiveWords.announcement(phase: .looking, step: nil))
    }

    func testDockedOnlyWithRoom() {
        XCTAssertTrue(LabSkydiveLayout.docked(width: 900, actualPixels: false))
        XCTAssertFalse(LabSkydiveLayout.docked(width: 596, actualPixels: false))
        XCTAssertTrue(LabSkydiveLayout.docked(width: 596, actualPixels: true))
    }

    func testTheFloatingCardNeverCoversThePoint() {
        let areas = [CGSize(width: 540, height: 492), CGSize(width: 596, height: 492), CGSize(width: 700, height: 900),
                     CGSize(width: 839, height: 420)]
        for area in areas {
            var side = LabSkydiveLayout.Side.right
            for x in stride(from: 0.0, through: 1.0, by: 0.02) {
                for y in stride(from: 0.0, through: 1.0, by: 0.05) {
                    for aspect in [16.0 / 10, 16.0 / 9, 4.0 / 3, 9.0 / 16] {
                        let point = LabSkydiveLayout.point(CGPoint(x: x, y: y), aspect: aspect, in: area)
                        side = LabSkydiveLayout.side(previous: side, point: point, in: area)
                        let card = LabSkydiveLayout.floating(side: side, in: area)
                        XCTAssertFalse(card.insetBy(dx: -LabSkydiveLayout.clearance, dy: -LabSkydiveLayout.clearance).contains(point),
                                       "\(area) \(x) \(y) \(aspect) \(card) \(point)")
                        XCTAssertGreaterThan(card.width, 200)
                    }
                }
            }
        }
    }

    func testTheCardStaysWhereItIsWhileClear() {
        let area = CGSize(width: 596, height: 492)
        XCTAssertEqual(LabSkydiveLayout.side(previous: .left, point: CGPoint(x: 500, y: 100), in: area), .left)
        XCTAssertEqual(LabSkydiveLayout.side(previous: .left, point: CGPoint(x: 60, y: 100), in: area), .right)
        XCTAssertEqual(LabSkydiveLayout.side(previous: .right, point: nil, in: area), .right)
    }

    func testThePointFollowsTheLetterbox() {
        // A 16:10 picture in a wide area has bars at its sides.
        let point = LabSkydiveLayout.point(CGPoint(x: 0, y: 1), aspect: 1.6, in: CGSize(width: 1000, height: 500))
        XCTAssertEqual(point.x, 100, accuracy: 0.01)
        XCTAssertEqual(point.y, 500, accuracy: 0.01)
    }

    func testTheLabelStaysInThePicture() {
        let picture = CGSize(width: 400, height: 300), label = CGSize(width: 100, height: 26)
        XCTAssertEqual(LabSkydiveLayout.labelCentre(point: CGPoint(x: 200, y: 100), label: label, in: picture), CGPoint(x: 200, y: 139))
        XCTAssertEqual(LabSkydiveLayout.labelCentre(point: CGPoint(x: 2, y: 295), label: label, in: picture), CGPoint(x: 50, y: 256))
        XCTAssertEqual(LabSkydiveLayout.labelCentre(point: CGPoint(x: 399, y: 0), label: label, in: picture).x, 350)
    }

    func testTheRingsLabelSaysWhatIsHappening() {
        XCTAssertEqual(LabSkydiveWords.aimLabel(.click(x: 0, y: 0, right: false, count: 1)), "Clicking here")
        XCTAssertEqual(LabSkydiveWords.aimLabel(.click(x: 0, y: 0, right: false, count: 2)), "Double-clicking here")
        XCTAssertEqual(LabSkydiveWords.aimLabel(.type("a")), "Typing here")
        XCTAssertEqual(LabSkydiveWords.aimLabel(.scroll(x: 0, y: 0, dx: 0, dy: 1)), "Scrolling here")
    }

    func testTheFullScreenStripIsClearOfThePointAndTheBar() {
        let area = CGSize(width: 1512, height: 982), strip = CGSize(width: 376, height: 180)
        var corner = LabSkydiveLayout.Corner.topRight
        for x in stride(from: CGFloat(0), through: area.width, by: 20) {
            for y in stride(from: CGFloat(0), through: area.height, by: 20) {
                corner = LabSkydiveLayout.stripCorner(previous: corner, point: CGPoint(x: x, y: y), strip: strip, in: area, top: 80)
                let rect = LabSkydiveLayout.stripRect(corner, strip: strip, in: area, top: 80)
                XCTAssertFalse(rect.insetBy(dx: -LabSkydiveLayout.stripClearance, dy: -LabSkydiveLayout.stripClearance)
                    .contains(CGPoint(x: x, y: y)), "\(x) \(y)")
                XCTAssertGreaterThanOrEqual(rect.minY, 80)
            }
        }
    }

    private final class OtherDelegate: NSObject, NSWindowDelegate {
        var moved = 0
        func windowDidMove(_ notification: Notification) { moved += 1 }
    }

    @MainActor func testCloseAsksWhileRunningAndKeepsTheWindowsOwnDelegate() {
        _ = NSApplication.shared
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let other = OtherDelegate()
        var running = true, asked = 0
        let guarding = LabCloseGuardDelegate()
        guarding.original = other
        guarding.blocked = { running }
        guarding.ask = { asked += 1 }
        window.delegate = guarding
        XCTAssertFalse(guarding.windowShouldClose(window))
        XCTAssertEqual(asked, 1)
        running = false
        XCTAssertTrue(guarding.windowShouldClose(window))
        NotificationCenter.default.post(name: NSWindow.didMoveNotification, object: window)
        XCTAssertEqual(other.moved, 1)
    }

    @MainActor func testOnlyARunIsStopped() {
        let skydive = LabSkydive()
        let engine = Engine()
        skydive.connect(engine)
        skydive.stopRun(on: "d1")
        skydive.publish(LabSkydiveViewState(phase: .paused(why: "")), on: "d1")
        skydive.stopRun(on: "d1")
        XCTAssertEqual(engine.asked, ["stop d1"])
    }

    func testTheRingShowsOnlyWhileRunning() {
        var state = LabSkydiveViewState(phase: .acting, plan: LabSkydiveDraft(tasks: ["a"]).plan, aim: CGPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(state.mark?.label, "Here")
        state.phase = .finished
        XCTAssertNil(state.mark)
    }

    @MainActor private final class Engine: LabSkydiveEngine {
        var asked: [String] = []
        func refreshModels() {}
        func saveHaikuKey(_ key: String) {}
        func start(_ plan: LabSkydivePlan, on machineID: String) { asked.append("start \(machineID)") }
        func pause(_ machineID: String) { asked.append("pause \(machineID)") }
        func resume(_ machineID: String) { asked.append("resume \(machineID)") }
        func stop(_ machineID: String) { asked.append("stop \(machineID)") }
    }

    @MainActor func testTheCardsAsksReachTheEngine() {
        let skydive = LabSkydive()
        XCTAssertFalse(skydive.isReady)
        let engine = Engine()
        skydive.connect(engine)
        let actions = skydive.actions(on: "d1")
        actions.pause(); actions.resume(); actions.stop()
        XCTAssertEqual(engine.asked, ["pause d1", "resume d1", "stop d1"])
        skydive.publish(LabSkydiveViewState(phase: .finished), on: "d1")
        actions.close()
        XCTAssertEqual(skydive.state(on: "d1"), LabSkydiveViewState())
    }
}
