//
//  LabTaskRulesTests.swift
//
//  Tasks in recordings of real people (docs/specs/lab-web.md LW9): the list, one laptop's times through Start, Next, End,
//  Undo, Pause and Stop, the take's `.tasks.json`, what the strip says, what reaches `lab-web.json` and the player, and the
//  room with several laptops. The hub has no network: nothing is ever sent to a laptop.
//
import XCTest

final class LabTaskRulesTests: XCTestCase {
    private func list(_ names: String...) -> LabTaskList {
        var list = LabTaskList()
        for (i, name) in names.enumerated() { list.add(name, id: "t\(i + 1)") }
        return list
    }

    private func times(_ run: LabTaskRun) -> [String] {
        run.tasks.map { "\($0.n) \($0.name) \($0.from)-\($0.to.map { "\($0)" } ?? "open")" }
    }

    // MARK: The list

    func testNamesAreOneCleanLineOfAtMostTwoHundred() {
        XCTAssertEqual(LabTaskList.clean("  Find a\tbread\ntin \u{7} "), "Find a bread tin")
        XCTAssertNil(LabTaskList.clean(" \n "))
        XCTAssertEqual(LabTaskList.clean(String(repeating: "a", count: 250))?.count, 200)
        // The server counts UTF-16 units, so an emoji takes two.
        XCTAssertEqual(LabTaskList.clean(String(repeating: "\u{1F35E}", count: 150))?.utf16.count, 200)
    }

    func testAddRenameReorderRemove() {
        var list = list("One", "Two", "Three")
        XCTAssertFalse(list.add("  "))
        XCTAssertEqual(list.rename("t2", to: " Second "), "Second")
        XCTAssertNil(list.rename("t2", to: "Second"), "nothing changed")
        XCTAssertNil(list.rename("t2", to: ""), "an empty name keeps the old one")
        list.move("t3", to: 0)
        XCTAssertEqual(list.tasks.map(\.name), ["Three", "One", "Second"])
        list.move("t3", to: 99)
        XCTAssertEqual(list.tasks.map(\.name), ["One", "Second", "Three"])
        list.remove("t1")
        XCTAssertEqual(list.tasks.map(\.id), ["t2", "t3"])
    }

    func testTheListStopsAtAHundred() {
        var list = LabTaskList()
        for i in 0..<100 { XCTAssertTrue(list.add("Task \(i)")) }
        XCTAssertTrue(list.isFull)
        XCTAssertFalse(list.add("One more"))
    }

    func testWhereADraggedRowLands() {
        XCTAssertEqual(LabTaskList.dropIndex(from: 0, offset: 20, height: 46, count: 3), 0)
        XCTAssertEqual(LabTaskList.dropIndex(from: 0, offset: 30, height: 46, count: 3), 1)
        XCTAssertEqual(LabTaskList.dropIndex(from: 2, offset: -400, height: 46, count: 3), 0)
        XCTAssertEqual(LabTaskList.dropIndex(from: 1, offset: 400, height: 46, count: 3), 2)
    }

    // MARK: One laptop's times

    func testStartNextAndEndTheLast() {
        let list = list("Find", "Add")
        var run = LabTaskRun()
        run.advance(in: list, at: 40)
        XCTAssertEqual(times(run), ["1 Find 40.0-open"])
        run.advance(in: list, at: 130.25)
        XCTAssertEqual(times(run), ["1 Find 40.0-130.25", "2 Add 130.25-open"])
        run.advance(in: list, at: 200)
        XCTAssertEqual(times(run), ["1 Find 40.0-130.25", "2 Add 130.25-200.0"])
        let done = run
        run.advance(in: list, at: 300)
        XCTAssertEqual(run, done, "nothing is left to start")
    }

    func testTimeBetweenTasksIsAllowed() {
        let list = list("Find", "Add")
        var run = LabTaskRun()
        run.advance(in: list, at: 40)
        run.end(at: 130)
        XCTAssertNil(run.running)
        run.advance(in: list, at: 140)
        XCTAssertEqual(times(run), ["1 Find 40.0-130.0", "2 Add 140.0-open"])
    }

    func testATaskKeepsTheNumberAndNameItHadWhenItBegan() {
        var list = list("Find", "Add", "Pay")
        var run = LabTaskRun()
        run.advance(in: list, at: 10)
        list.move("t3", to: 0)   // Pay, Find, Add
        XCTAssertEqual(run.running?.n, 1)
        run.advance(in: list, at: 20)
        XCTAssertEqual(times(run), ["1 Find 10.0-20.0", "1 Pay 20.0-open"], "the next is the first of the list not done yet")
        run.advance(in: list, at: 30)
        XCTAssertEqual(times(run).last, "3 Add 30.0-open")
    }

    func testAPauseFreezesTheTaskTime() throws {
        let clock = LabTakeClock()
        clock.begin(at: 1000)
        let list = list("Find")
        var run = LabTaskRun()
        run.advance(in: list, at: clock.position(at: 1010))
        clock.pause(at: 1030)
        XCTAssertEqual(clock.position(at: 1090) - 10, 20, accuracy: 0.001)
        clock.resume(at: 1100)
        run.end(at: clock.position(at: 1105))
        XCTAssertEqual(try XCTUnwrap(run.tasks.first?.to), 35, accuracy: 0.001, "the 70 paused seconds are not in the take")
    }

    // MARK: Presses, undo and stop

    func testUndoTakesBackTheLastPressForAFewSeconds() {
        let list = list("Find", "Add")
        var tracker = LabTaskTracker()
        XCTAssertTrue(tracker.press(.main, list: list, at: 10, now: 100))
        XCTAssertEqual(tracker.undo?.words, "Task 1 started")
        XCTAssertTrue(tracker.press(.main, list: list, at: 100, now: 190))
        XCTAssertEqual(tracker.undo?.words, "Task 1 ended after 1:30")
        XCTAssertEqual(tracker.undo?.short, "Task 1 ended")
        XCTAssertTrue(tracker.takeBack(now: 193))
        XCTAssertEqual(times(tracker.run), ["1 Find 10.0-open"])
        XCTAssertNil(tracker.undo)
        XCTAssertTrue(tracker.press(.end, list: list, at: 120, now: 193.1), "undone, so the next press counts at once")
        XCTAssertFalse(tracker.takeBack(now: 193.1 + LabTaskTracker.undoSeconds))
        XCTAssertTrue(tracker.expire(now: 199))
        XCTAssertNil(tracker.undo)
    }

    func testASecondPressAtOnceIsNotTheNextTask() {
        let list = list("Find", "Add")
        var tracker = LabTaskTracker()
        XCTAssertTrue(tracker.press(.main, list: list, at: 10, now: 100))
        XCTAssertFalse(tracker.press(.main, list: list, at: 10.1, now: 100.1))
        XCTAssertFalse(tracker.press(.end, list: list, at: 10.1, now: 100.1))
        XCTAssertEqual(tracker.run.tasks.count, 1)
    }

    func testStopEndsTheRunningTask() {
        var tracker = LabTaskTracker()
        tracker.press(.main, list: list("Find"), at: 10, now: 1)
        tracker.stop(at: 64.5)
        XCTAssertEqual(times(tracker.run), ["1 Find 10.0-64.5"])
        XCTAssertNil(tracker.undo)
    }

    func testRenameAndRemoveInTheRunningTake() {
        let list = list("Find", "Add")
        var tracker = LabTaskTracker()
        tracker.press(.main, list: list, at: 10, now: 1)
        tracker.press(.main, list: list, at: 20, now: 2)
        tracker.rename("t1", to: "Look for")
        XCTAssertEqual(tracker.run.tasks.first?.name, "Look for")
        XCTAssertEqual(tracker.undo?.before.tasks.first?.name, "Look for")
        tracker.remove("t1")
        XCTAssertEqual(times(tracker.run), ["2 Add 20.0-open"])
        XCTAssertNil(tracker.undo, "undo cannot bring a removed task back")
    }

    // MARK: The file

    func testSavedAndReadBackAndNoFileWhenEmpty() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tasks-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        var run = LabTaskRun()
        run.advance(in: list("Find"), at: 1.23456)
        run.save(to: url)
        XCTAssertEqual(LabTaskRun.load(from: url), run)
        XCTAssertEqual(run.tasks.first?.from, 1.235)
        XCTAssertNil(LabTaskRun.load(from: url)?.tasks.first?.to, "a task still running is kept open")
        LabTaskRun().save(to: url)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertNil(LabTaskRun.load(from: url), "an older take has no file and opens as before")
    }

    func testTheListIsKeptForTheNextTester() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("tasklist-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = LabTaskListStore(directory: dir)
        XCTAssertTrue(store.load().isEmpty)
        store.save(list("Find", "Add"))
        XCTAssertEqual(store.load(), list("Find", "Add"))
    }

    func testSpansAreOrderedAndAnOpenTaskEndsWithTheTake() {
        let run = LabTaskRun(tasks: [LabTaskTime(id: "a", name: "A", n: 1, from: 5, to: 5),       // nothing: pressed in a pause
                                     LabTaskTime(id: "b", name: "B", n: 2, from: 10, to: 30),
                                     LabTaskTime(id: "c", name: "C", n: 3, from: 25, to: 40),     // never overlaps
                                     LabTaskTime(id: "d", name: "D", n: 4, from: 50)])
        XCTAssertEqual(run.spans(takeEnd: 60), [LabTaskSpan(name: "B", n: 2, from: 10, to: 30), LabTaskSpan(name: "C", n: 3, from: 30, to: 40),
                                                LabTaskSpan(name: "D", n: 4, from: 50, to: 60)])
        XCTAssertEqual(run.spans(takeEnd: 0).map(\.n), [2, 3], "a length not known yet leaves the open one out")
    }

    // MARK: What it says

    func testTheStripThroughATake() throws {
        let list = list("Find", "Add", "Pay")
        var tracker = LabTaskTracker()
        XCTAssertNil(LabTaskStrip.make(list: LabTaskList(), tracker: tracker, at: 0, now: 0), "no tasks, nothing drawn")

        var strip = try XCTUnwrap(LabTaskStrip.make(list: list, tracker: tracker, at: 0, now: 0))
        XCTAssertEqual([strip.label, strip.name, strip.main], ["First task", "Find", "Start task 1"])
        XCTAssertNil(strip.time)
        XCTAssertFalse(strip.quietEnd)

        tracker.press(.main, list: list, at: 40, now: 40)
        tracker.press(.main, list: list, at: 130, now: 130)
        strip = try XCTUnwrap(LabTaskStrip.make(list: list, tracker: tracker, at: 242, now: 242))
        XCTAssertEqual([strip.label, strip.name, strip.time, strip.then, strip.main], ["Task 2 of 3", "Add", "1:52", "Pay", "Next task"])
        XCTAssertEqual(strip.bars, [.done, .now, .waiting])
        XCTAssertTrue(strip.quietEnd)
        XCTAssertNil(strip.undo)

        strip = try XCTUnwrap(LabTaskStrip.make(list: list, tracker: tracker, at: 131, now: 131))
        XCTAssertEqual(strip.undo, "Task 1 ended after 1:30")
        XCTAssertNil(strip.then, "the undo takes its place")

        tracker.press(.end, list: list, at: 250, now: 250)
        strip = try XCTUnwrap(LabTaskStrip.make(list: list, tracker: tracker, at: 300, now: 300))
        XCTAssertEqual([strip.label, strip.name, strip.main], ["Next task", "Pay", "Start task 3"])

        tracker.press(.main, list: list, at: 300, now: 301)
        strip = try XCTUnwrap(LabTaskStrip.make(list: list, tracker: tracker, at: 310, now: 320))
        XCTAssertEqual([strip.label, strip.main], ["Task 3 of 3", "End task"])
        XCTAssertFalse(strip.quietEnd)
        XCTAssertNil(strip.then)

        tracker.press(.main, list: list, at: 320, now: 321)
        strip = try XCTUnwrap(LabTaskStrip.make(list: list, tracker: tracker, at: 330, now: 400))
        XCTAssertEqual(strip.label, "All 3 tasks done")
        XCTAssertNil(strip.main)
        XCTAssertNil(strip.name)
    }

    func testClock() {
        XCTAssertEqual(LabTaskStrip.clock(0), "0:00")
        XCTAssertEqual(LabTaskStrip.clock(112.9), "1:52")
        XCTAssertEqual(LabTaskStrip.clock(3723), "1:02:03")
    }

    // MARK: The upload and the player

    func testTasksGoToLabWebUnderTheirLaptop() throws {
        var one = LabWebManifest.Device(name: "Lab-01", screen: "web/screen.mp4")
        one.tasks = [LabTaskSpan(name: "Find", n: 1, from: 1.00049, to: 2.5)]
        var two = LabWebManifest.Device(name: "Lab-02", screen: "web/other.mp4")
        two.tasks = []
        var none = LabWebManifest.Device(name: "Lab-03")
        none.tasks = one.tasks
        let take = LabWebManifest.Take(no: 1, name: "Take 1", seconds: 10, devices: [one, two, none])
        let manifest = LabWebCopyRules.manifest(takes: [take], notes: nil)
        XCTAssertEqual(manifest.takes.first?.devices.map(\.name), ["Lab-01", "Lab-02"], "tasks alone do not keep a laptop")
        XCTAssertEqual(manifest.takes.first?.devices.first?.tasks, [LabTaskSpan(name: "Find", n: 1, from: 1, to: 2.5)])
        XCTAssertNil(manifest.takes.first?.devices.last?.tasks)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: LabWebCopyRules.encode(manifest)) as? [String: Any])
        let written = try XCTUnwrap(json["takes"] as? [[String: Any]])
        let devices = try XCTUnwrap(written.first?["devices"] as? [[String: Any]])
        XCTAssertNil(written.first?["tasks"], "never on the take")
        XCTAssertNotNil(devices[0]["tasks"])
        XCTAssertNil(devices[1]["tasks"], "left out, never empty")
    }

    func testThePlayersMoments() {
        let items = LabTimelineRules.taskItems([LabTaskSpan(name: "Find", n: 1, from: 40, to: 130),
                                                LabTaskSpan(name: "Add", n: 2, from: 140, to: 290)], device: "d1")
        XCTAssertEqual(items.map(\.text), ["Task 1 started", "Task 1 ended", "Task 2 started", "Task 2 ended"])
        XCTAssertEqual(items.map(\.ms), [40_000, 130_000, 140_000, 290_000])
        XCTAssertTrue(items.allSatisfy { $0.group == .task && $0.matches(.task) && $0.symbol == "list.number" })
        XCTAssertEqual(Set(items.map(\.id)).count, 4)
    }
}

/// The room with two recorded laptops: each has its own times, and they are saved with the take as they are pressed.
@MainActor
final class LabTaskRoomTests: XCTestCase {
    private var dir: URL!
    private var hub: LabDeviceHub!
    private var store: LabSessionStore!
    private var fleet: LabControlRoomModel!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("lab-tasks-\(UUID().uuidString)")
        let devices = LabDeviceStore(directory: dir.appendingPathComponent("support"))
        devices.save((1...3).map { LabPairedDevice(id: "d\($0)", name: "Mac \($0)", pairedAt: 0) })
        hub = LabDeviceHub(store: devices, trust: LabTrustStore(keychain: LabMemoryKeychain()), network: false)
        store = LabSessionStore(root: dir.appendingPathComponent("sessions"))
        fleet = room()
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    private func room() -> LabControlRoomModel {
        let fleet = LabControlRoomModel(hub: hub, store: store, freeBytes: { 100_000_000_000 })
        fleet.startTimeout = 0
        return fleet
    }

    private func wait(for state: LabTakeState) async throws {
        let end = Date().addingTimeInterval(60)
        while fleet.state != state, Date() < end { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(fleet.state, state)
    }

    private func record() async throws -> URL {
        fleet.tiles[0].link = .connected
        fleet.tiles[1].link = .connected
        fleet.record(["d1", "d2"])
        try await wait(for: .recording)
        return LabTakeFiles.takeURL(name: try XCTUnwrap(fleet.takeName), in: try XCTUnwrap(fleet.folder))
    }

    private func run(_ take: URL, _ index: Int) -> LabTaskRun? {
        LabTaskRun.load(from: LabTakeFiles.tasksURL(device: fleet.tiles[index].folderName, for: take))
    }

    func testEachRecordedLaptopHasItsOwnTimesAndStopEndsThem() async throws {
        fleet.addTask("Find a bread tin")
        fleet.addTask("Add it to the basket")
        let one = fleet.tiles[0], two = fleet.tiles[1], third = fleet.tiles[2]
        XCTAssertNil(fleet.taskStrip(for: one), "no strip before a recording")
        let take = try await record()
        XCTAssertNotNil(fleet.taskStrip(for: one))
        XCTAssertNil(fleet.taskStrip(for: third), "not recorded")
        XCTAssertNil(run(take, 0), "nothing on disk until a task starts")

        let now = LabTakeClock.hostNow()
        fleet.pressTask(.main, on: one, now: now + 1)
        fleet.pressTask(.main, on: two, now: now + 2)
        fleet.pressTask(.main, on: one, now: now + 11)
        fleet.pressTask(.main, on: third, now: now + 12)
        XCTAssertEqual(run(take, 0)?.tasks.map(\.n), [1, 2])
        XCTAssertEqual(run(take, 1)?.tasks.map(\.n), [1])
        XCTAssertNil(run(take, 2))
        let first = try XCTUnwrap(run(take, 0)?.tasks.first)
        XCTAssertEqual(try XCTUnwrap(first.to) - first.from, 10, accuracy: 0.05)

        fleet.undoTask(on: one, now: now + 13)
        XCTAssertEqual(run(take, 0)?.tasks.map(\.n), [1])
        XCTAssertNil(run(take, 0)?.tasks.first?.to)

        fleet.stop()
        try await wait(for: .idle)
        XCTAssertNotNil(run(take, 0)?.tasks.first?.to)
        XCTAssertNotNil(run(take, 1)?.tasks.first?.to)
        XCTAssertNil(fleet.taskStrip(for: one))
        XCTAssertEqual(fleet.taskList.tasks.count, 2, "the list stays for the next tester")
        XCTAssertEqual(room().taskList, fleet.taskList, "and is there when the app is opened again")
    }

    func testRenameAndRemoveReachTheTakeBeingRecordedOnly() async throws {
        fleet.addTask("Find")
        fleet.addTask("Add")
        let first = try await record()
        let find = fleet.taskList.tasks[0].id
        fleet.pressTask(.main, on: fleet.tiles[0])
        fleet.stop()
        try await wait(for: .idle)
        XCTAssertFalse(fleet.taskRemovalLosesTime(find), "an earlier take is never asked about")

        let second = try await record()
        XCTAssertNotEqual(first, second)
        XCTAssertFalse(fleet.taskRemovalLosesTime(find), "no time in this one yet")
        fleet.pressTask(.main, on: fleet.tiles[0])
        XCTAssertTrue(fleet.taskRemovalLosesTime(find))
        fleet.renameTask(find, to: "Find a tin")
        XCTAssertEqual(run(second, 0)?.tasks.map(\.name), ["Find a tin"])
        XCTAssertEqual(run(first, 0)?.tasks.map(\.name), ["Find"])
        fleet.removeTask(find)
        XCTAssertNil(run(second, 0), "its time went with it")
        XCTAssertEqual(run(first, 0)?.tasks.map(\.name), ["Find"])
        fleet.stop()
        try await wait(for: .idle)
    }

    func testWithNoTasksNothingIsDrawnOrWritten() async throws {
        let take = try await record()
        XCTAssertFalse(fleet.showsTaskStrip(for: fleet.tiles[0]))
        fleet.pressTask(.main, on: fleet.tiles[0])
        fleet.stop()
        try await wait(for: .idle)
        XCTAssertNil(run(take, 0))
    }
}
