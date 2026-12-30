//
//  LabNewbieRunnerTests.swift
//
//  A run on a pretend machine with a scripted model: every way it can end, pausing, control always given back, the
//  file beside the take, and nothing about the machine reaching the model (R53).
//
import XCTest

@MainActor
final class LabNewbieFakeMachine: LabNewbieMachine {
    static let canary = "CANARY-Elvis-iMac.local-Safari"
    var isConnected = true
    var inputPaused = false
    var hasControl = false
    var onObserver: (() -> Void)?
    var nowMs = 0
    var take: LabNewbieTake?
    var refuseControl: String?
    var problem: String?
    var performed: [LabNewbieAction] = []
    var given = 0
    var boxes = 0
    var aimSeen: [Int] = []
    var sleptAimMs = 0

    func takeControl() async -> String? {
        if let refuseControl { return refuseControl }
        hasControl = true
        return nil
    }
    func giveBackControl() { if hasControl { given += 1 }; hasControl = false }
    func picture() async -> CGImage? {
        LabNewbieTestPictures.image(width: 640, height: 400, box: boxes == 0 ? nil : CGRect(x: 20 * boxes, y: 20, width: 40, height: 40))
    }
    func perform(_ action: LabNewbieAction) async -> String? {
        performed.append(action)
        if problem == nil { boxes += 1 }
        return problem
    }
    func sleep(ms: Int) async throws {
        nowMs += ms
        if ms == LabNewbieRunner.aimMs { sleptAimMs += ms }
        try await Task.sleep(nanoseconds: 50_000)
    }
}

final class LabNewbieScript: LabNewbieModelClient, @unchecked Sendable {
    enum Turn { case call(String, [String: Any]), fail(LabNewbieModelError), hang }
    private let lock = NSLock()
    private var turns: [Turn]
    private var _requests: [LabNewbieRequest] = []
    private var _cancelled = 0
    var requests: [LabNewbieRequest] { lock.lock(); defer { lock.unlock() }; return _requests }
    var cancelled: Int { lock.lock(); defer { lock.unlock() }; return _cancelled }

    init(_ turns: [Turn]) { self.turns = turns }

    private func next(_ request: LabNewbieRequest) -> Turn {
        lock.lock(); defer { lock.unlock() }
        _requests.append(request)
        return turns.isEmpty ? .call("wait", ["seconds": 1]) : turns.removeFirst()
    }

    func reply(to request: LabNewbieRequest) async throws -> LabNewbieToolCall {
        switch next(request) {
        case .fail(let error): throw error
        case .hang:
            do { try await Task.sleep(nanoseconds: 60_000_000_000) } catch { lock.withLock { _cancelled += 1 }; throw error }
            throw LabNewbieModelError.offline
        case .call(let name, var input):
            input["thought"] = "thinking"; input["expect"] = "something"
            return LabNewbieToolCall(name: name, input: try JSONSerialization.data(withJSONObject: input))
        }
    }
}

@MainActor
final class LabNewbieRunnerTests: XCTestCase {
    private var machine: LabNewbieFakeMachine!
    private var dir: URL!

    override func setUp() async throws {
        machine = LabNewbieFakeMachine()
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("newbie-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    private func plan(_ tasks: [String] = ["Open the settings."], maxSteps: Int = 40, maxMinutes: Int = 10) -> LabNewbiePlan {
        LabNewbiePlan(persona: "A teacher.", tasks: tasks, model: .haiku, maxSteps: maxSteps, maxMinutes: maxMinutes)
    }

    private func engine(_ script: LabNewbieScript) -> LabNewbieRunner { LabNewbieRunner(machine: machine, client: { _ in script }) }

    private func wait(_ what: String = "", _ done: @escaping () -> Bool) async throws {
        let end = Date().addingTimeInterval(20)
        while !done(), Date() < end { try await Task.sleep(nanoseconds: 2_000_000) }
        XCTAssertTrue(done(), what)
    }

    private func finished(_ e: LabNewbieRunner) async throws {
        try await wait("finished: \(e.phase) \(e.results)") { e.phase == .finished }
        XCTAssertFalse(machine.hasControl, "control is always given back")
        XCTAssertNil(e.aim)
    }

    private let click = LabNewbieScript.Turn.call("click", ["x": 320, "y": 100])
    private let done = LabNewbieScript.Turn.call("done", ["claim": "it is open"])

    func testAClickThenDone() async throws {
        let script = LabNewbieScript([click, done])
        let e = engine(script)
        var aims: [CGPoint?] = []
        let watch = e.$aim.sink { aims.append($0) }
        e.start(plan())
        try await finished(e)
        watch.cancel()
        XCTAssertEqual(e.results, [LabNewbieTaskResult(task: 0, outcome: .done, reason: "it is open")])
        XCTAssertEqual(e.steps.map(\.id), [1, 2])
        XCTAssertEqual(e.steps[0].screenChanged, true)
        XCTAssertEqual(e.steps[0].thought, "thinking")
        XCTAssertEqual(machine.performed, [.click(x: 0.5, y: 0.25, right: false, count: 1)])
        XCTAssertTrue(aims.contains(CGPoint(x: 0.5, y: 0.25)), "the ring shows")
        XCTAssertEqual(machine.sleptAimMs, LabNewbieRunner.aimMs, "before the click")
        XCTAssertEqual(machine.given, 1)
        XCTAssertEqual(script.requests[1].pictures.count, 2)
    }

    /// An Ollama model's second look is part of the run: its time counts, and Pause ends it before anything is clicked.
    func testTheSecondLookIsActiveTimeAndCanBePaused() async throws {
        let first = #"{"thought":"t","action":"click","target":"Save","x":500,"y":500,"expect":"e"}"#
        let machine = machine!
        var chats = 0
        var hang = false
        let session = LabNewbieStub.session { _, _ in
            chats += 1
            if chats % 2 == 1 { return LabNewbieModelTests.said(first) }
            if hang { return .init(hang: true) }
            DispatchQueue.main.sync { MainActor.assumeIsolated { machine.nowMs += 61_000 } }
            return LabNewbieModelTests.said(#"{"found":false}"#)
        }
        let e = LabNewbieRunner(machine: machine, client: { _ in LabNewbieOllama(model: "gemma4:latest", session: session) })
        e.start(plan(maxMinutes: 1))
        try await finished(e)
        XCTAssertEqual(e.results.first?.outcome, .limit)
        XCTAssertEqual(machine.performed.count, 1)

        hang = true
        machine.performed = []
        e.start(plan())
        try await wait("the second look") { chats == 4 }
        e.pause()
        XCTAssertFalse(machine.hasControl)
        try await wait("cancelled") { LabNewbieStub.stopped > 0 }
        XCTAssertTrue(machine.performed.isEmpty)
        XCTAssertTrue(e.steps.isEmpty)
        e.stop()
    }

    func testSeveralTasksEachStartAfresh() async throws {
        let script = LabNewbieScript([click, done, .call("give_up", ["reason": "no"])])
        let e = engine(script)
        e.start(plan(["First.", "Second."]))
        try await finished(e)
        XCTAssertEqual(e.results.map(\.outcome), [.done, .gaveUp])
        XCTAssertEqual(e.steps.last?.task, 1)
        XCTAssertTrue(script.requests[2].text.contains("You have not done anything yet."))
        XCTAssertFalse(script.requests[2].system.contains("First."))
        XCTAssertEqual(script.requests[2].pictures.count, 1)
    }

    /// Only persona, task, own history and pictures reach the model, whatever the machine says about itself.
    func testNothingAboutTheMachineReachesTheModel() async throws {
        machine.problem = "\(LabNewbieFakeMachine.canary) refused the click"
        let folder = LabNewbieFakeMachine.canary
        machine.take = LabNewbieTake(takeURL: dir.appendingPathComponent("Take 1.mp4"), folderName: folder, ms: 5)
        let script = LabNewbieScript([click, .call("key", ["name": "Tab"]), done])
        let e = engine(script)
        e.start(plan())
        try await finished(e)
        XCTAssertEqual(script.requests.count, 3)
        for r in script.requests {
            XCTAssertFalse((r.system + r.text + r.captions.joined()).contains("CANARY"), r.text)
        }
        XCTAssertTrue(script.requests[1].text.contains("[that did not work]"))
        XCTAssertEqual(e.steps[0].problem, machine.problem, "the person watching sees why")
    }

    func testTheStepLimit() async throws {
        let e = engine(LabNewbieScript([]))
        e.start(plan(maxSteps: 3))
        try await finished(e)
        XCTAssertEqual(e.results.map(\.outcome), [.limit])
        XCTAssertEqual(e.steps.count, 3)
    }

    func testTheTimeLimit() async throws {
        let e = engine(LabNewbieScript(Array(repeating: .call("wait", ["seconds": 10]), count: 20)))
        e.start(plan(maxMinutes: 1))
        try await finished(e)
        XCTAssertEqual(e.results.map(\.outcome), [.limit])
        XCTAssertLessThan(e.steps.count, 8)
    }

    func testStopDuringARequestCancelsItAndGivesControlBack() async throws {
        let script = LabNewbieScript([.hang])
        let e = engine(script)
        e.start(plan(["a", "b"]))
        try await wait { script.requests.count == 1 }
        e.stop()
        XCTAssertEqual(e.phase, .finished)
        XCTAssertFalse(machine.hasControl)
        XCTAssertEqual(e.results.map(\.outcome), [.stopped, .stopped])
        try await wait("the request is cancelled") { script.cancelled == 1 }
        try await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertEqual(e.results.count, 2)
        XCTAssertFalse(machine.hasControl)
    }

    func testPauseResumeAndPausedTimeDoesNotCount() async throws {
        let script = LabNewbieScript([.hang, done])
        let e = engine(script)
        e.start(plan(maxMinutes: 1))
        try await wait { script.requests.count == 1 }
        e.pause()
        XCTAssertEqual(e.phase, .paused(why: "Paused."))
        XCTAssertFalse(machine.hasControl)
        try await wait { script.cancelled == 1 }
        try await wait { self.machine.nowMs > 120_000 }
        e.resume()
        try await finished(e)
        XCTAssertEqual(e.results.map(\.outcome), [.done])
    }

    func testTheObserverPausesIt() async throws {
        let script = LabNewbieScript([.hang, done])
        let e = engine(script)
        e.start(plan())
        try await wait { script.requests.count == 1 }
        machine.onObserver?()
        XCTAssertEqual(e.phase, .paused(why: "You stepped in."))
        XCTAssertTrue(machine.performed.isEmpty)
        e.stop()
        try await finished(e)
    }

    func testControlTakenAwayPausesIt() async throws {
        let script = LabNewbieScript([.hang])
        let e = engine(script)
        e.start(plan())
        try await wait { script.requests.count == 1 }
        machine.hasControl = false
        e.pause(why: "x")
        e.resume()
        try await wait("takes control again") { self.machine.hasControl }
        e.stop()
        try await finished(e)
    }

    func testAMachineThatDropsEndsEveryTask() async throws {
        let e = engine(LabNewbieScript([click]))
        e.start(plan(["a", "b"]))
        try await wait { !self.machine.performed.isEmpty }
        machine.isConnected = false
        try await finished(e)
        XCTAssertEqual(e.results.map(\.outcome), [.failed, .failed])
        XCTAssertEqual(e.results[0].reason, "The machine dropped.")
    }

    func testRefusedControlFails() async throws {
        machine.refuseControl = "Accessibility is off."
        let e = engine(LabNewbieScript([]))
        e.start(plan())
        try await finished(e)
        XCTAssertEqual(e.results, [LabNewbieTaskResult(task: 0, outcome: .failed, reason: "Accessibility is off.")])
    }

    func testASilentMachineIsWaitedFor() async throws {
        machine.inputPaused = true
        let script = LabNewbieScript([done])
        let e = engine(script)
        e.start(plan())
        try await wait { if case .paused = e.phase { return true }; return false }
        XCTAssertTrue(script.requests.isEmpty)
        machine.inputPaused = false
        try await finished(e)
        XCTAssertEqual(e.results.map(\.outcome), [.done])
    }

    func testOneBadAnswerIsAskedAgain() async throws {
        let script = LabNewbieScript([.call("click", ["x": 9999, "y": 1]), done])
        let e = engine(script)
        e.start(plan())
        try await finished(e)
        XCTAssertEqual(e.results.map(\.outcome), [.done])
        XCTAssertEqual(e.steps.count, 1)
        XCTAssertTrue(script.requests[1].text.contains("could not be used"))
        XCTAssertNil(e.steps[0].problem)
    }

    func testThreeBadAnswersInARowStopTheTaskAndTheNextOneRuns() async throws {
        let bad = LabNewbieScript.Turn.fail(.badAnswer("it made no tool call"))
        let e = engine(LabNewbieScript([bad, bad, bad, done]))
        e.start(plan(["a", "b"]))
        try await finished(e)
        XCTAssertEqual(e.results.map(\.outcome), [.failed, .done])
        XCTAssertEqual(e.steps.filter { $0.task == 0 }.count, 2)
        XCTAssertTrue(e.steps[0].problem?.contains("no tool call") == true)
    }

    func testAWrongKeyEndsTheRun() async throws {
        let script = LabNewbieScript([.fail(.wrongKey)])
        let e = engine(script)
        e.start(plan(["a", "b"]))
        try await finished(e)
        XCTAssertEqual(e.results.map(\.outcome), [.failed, .failed])
        XCTAssertEqual(script.requests.count, 1)
    }

    func testTheFileBesideTheTakeIsWrittenLive() async throws {
        let take = dir.appendingPathComponent("Take 1.mp4")
        machine.take = LabNewbieTake(takeURL: take, folderName: "Mac 1", ms: 4200)
        let script = LabNewbieScript([click, .hang])
        let e = engine(script)
        e.start(plan())
        let url = LabTakeFiles.newbieURL(device: "Mac 1", for: take)
        XCTAssertEqual(url.lastPathComponent, "Take 1.Mac 1.newbie.json")
        try await wait { script.requests.count == 2 }
        var file = try JSONDecoder().decode(LabNewbieFile.self, from: Data(contentsOf: url))
        XCTAssertEqual(file.steps.map(\.atMs), [4200])
        XCTAssertEqual(file.plan.model, .haiku)
        XCTAssertTrue(file.results.isEmpty)
        // The take ends: what is in its file stays, and the result of the task still lands there.
        machine.take = nil
        e.stop()
        file = try JSONDecoder().decode(LabNewbieFile.self, from: Data(contentsOf: url))
        XCTAssertEqual(file.results.map(\.outcome), [.stopped])
        XCTAssertEqual(file.steps.count, 1)
    }

    func testNoFileWithoutARecording() async throws {
        let e = engine(LabNewbieScript([done]))
        e.start(plan())
        try await finished(e)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), [])
    }

    // MARK: The real machine over the control room

    func testTheControlRoomTellsTheObserversInputFromTheRuns() async throws {
        let support = dir.appendingPathComponent("support")
        let devices = LabDeviceStore(directory: support)
        devices.save([LabPairedDevice(id: "d1", name: "Mac 1", pairedAt: 0)])
        let hub = LabDeviceHub(store: devices, trust: LabTrustStore(keychain: LabMemoryKeychain()), network: false)
        let fleet = LabControlRoomModel(hub: hub, store: LabSessionStore(root: dir.appendingPathComponent("sessions")), freeBytes: { 100_000_000_000 })
        let tile = fleet.tiles[0]
        tile.link = .connected
        let real = LabNewbieTileMachine(fleet: fleet, tile: tile)
        var observed = 0
        real.onObserver = { observed += 1 }
        XCTAssertNil(real.take, "nothing records")
        let none = await real.picture()
        XCTAssertNil(none)

        // The observer's own control, with no run holding the machine: their input is theirs.
        tile.inControl = true
        fleet.controlInput(.key(name: "a", down: true, modifiers: []), on: tile)
        XCTAssertFalse(fleet.newbieStepIn(on: tile))
        XCTAssertEqual(observed, 0)

        let refused = await real.takeControl()
        XCTAssertNil(refused)
        XCTAssertTrue(fleet.newbieHolding.contains("d1"))
        fleet.newbieInput(.button(x: 0.5, y: 0.5, button: .left, action: .click), on: tile)
        fleet.controlInput(.move(x: 0.5, y: 0.5), on: tile)
        XCTAssertEqual(observed, 0, "the run's own click and a passing pointer")
        fleet.controlInput(.button(x: 0.5, y: 0.5, button: .left, action: .down), on: tile)
        fleet.controlInput(.key(name: "a", down: true, modifiers: []), on: tile)
        fleet.controlInput(.scroll(x: 0.5, y: 0.5, dx: 0, dy: 1), on: tile)
        XCTAssertTrue(fleet.newbieStepIn(on: tile), "a click that only takes the keyboard counts too")
        XCTAssertEqual(observed, 4)
        real.giveBackControl()
        XCTAssertFalse(tile.inControl, "only a press: the control is given back")
        XCTAssertFalse(fleet.newbieHolding.contains("d1"))

        _ = await real.takeControl()
        tile.inControl = true
        fleet.takeControl(of: tile, fullScreen: false)
        XCTAssertEqual(observed, 5)
        real.giveBackControl()
        XCTAssertTrue(tile.inControl, "their Take control: it is theirs")
        tile.inControl = false

        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(nil, 1920, 1240, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &buffer)
        fleet.mediaSink.labPicture(LabPicture(buffer: buffer!, hostTime: 0), track: .screen, device: "d1")
        let seen = await real.picture()
        XCTAssertEqual(seen?.width, 1920)
        tile.link = .notConnected
        XCTAssertFalse(real.isConnected)
    }

    func testTheServiceTellsTheScreensAboutEachMachine() async throws {
        let devices = LabDeviceStore(directory: dir.appendingPathComponent("support"))
        devices.save([LabPairedDevice(id: "d1", name: "Mac 1", pairedAt: 0)])
        let hub = LabDeviceHub(store: devices, trust: LabTrustStore(keychain: LabMemoryKeychain()), network: false)
        let fleet = LabControlRoomModel(hub: hub, store: LabSessionStore(root: dir.appendingPathComponent("sessions")), freeBytes: { 100_000_000_000 })
        let service = LabNewbieService(fleet: fleet, key: LabNewbieKey(service: "newbie-test-unused"))
        var states: [(String, LabNewbieRunState)] = []
        service.onState = { states.append(($0, $1)) }
        service.start(plan(), on: "nobody")
        // Not connected: it ends at once, without a model being asked.
        service.start(plan(), on: "d1")
        try await wait { states.last?.1.phase == .finished }
        XCTAssertEqual(Set(states.map(\.0)), ["d1"])
        XCTAssertEqual(states.last?.1.results.map(\.outcome), [.failed])
        XCTAssertEqual(states.last?.1.plan, plan())
    }

    func testTheServiceFeedsTheScreens() async throws {
        let devices = LabDeviceStore(directory: dir.appendingPathComponent("support"))
        devices.save([LabPairedDevice(id: "d1", name: "Mac 1", pairedAt: 0)])
        let hub = LabDeviceHub(store: devices, trust: LabTrustStore(keychain: LabMemoryKeychain()), network: false)
        let fleet = LabControlRoomModel(hub: hub, store: LabSessionStore(root: dir.appendingPathComponent("sessions")), freeBytes: { 100_000_000_000 })
        let screens = LabNewbie()
        LabNewbieService(fleet: fleet, key: LabNewbieKey(service: "newbie-test-unused")).connect(to: screens)
        XCTAssertTrue(screens.isReady)
        screens.engine?.start(plan(), on: "d1")
        try await wait { screens.state(on: "d1").phase == .finished }
        XCTAssertEqual(screens.state(on: "d1").results.map(\.outcome), [.failed])
    }

    func testPauseRunOnlyAsksWhileOneIsGoing() {
        final class Asked: LabNewbieEngine {
            var paused: [String] = []
            func refreshModels() {}
            func saveHaikuKey(_ key: String) {}
            func start(_ plan: LabNewbiePlan, on machineID: String) {}
            func pause(_ machineID: String) { paused.append(machineID) }
            func resume(_ machineID: String) {}
            func stop(_ machineID: String) {}
        }
        let screens = LabNewbie(), engine = Asked()
        screens.connect(engine)
        screens.publish(LabNewbieViewState(phase: .finished, plan: plan()), on: "done")
        screens.publish(LabNewbieViewState(phase: .thinking, plan: plan()), on: "d1")
        for id in ["done", "nobody", "d1"] { screens.pauseRun(on: id) }
        XCTAssertEqual(engine.paused, ["d1"])
    }
}
