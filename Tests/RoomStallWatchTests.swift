import XCTest

final class RoomStallWatchTests: XCTestCase {
    func testOnceAMinuteTheThreadsThatUsedTheProcessorAreNamed() {
        var cost = RoomThreadCost()
        var used = [RoomThreadCost.Used(thread: 1, name: "main", seconds: 1), .init(thread: 2, name: "unnamed", seconds: 5),
                    .init(thread: 3, name: "unnamed", seconds: 5)]
        XCTAssertNil(cost.line(at: 0) { used })
        XCTAssertNil(cost.line(at: 30) { XCTFail("not read between two looks"); return [] })
        used[0].seconds = 7
        used[1].seconds = 23
        used[2].seconds = 11
        XCTAssertEqual(cost.line(at: 60) { used },
                       "CPU: 50% of one processor over 60 s: unnamed 40% (2 threads), main 10%")
        XCTAssertNil(cost.line(at: 120) { used }, "nothing to explain")
    }

    func testTheProcessCanReadItsOwnThreads() {
        let used = RoomThreadCost.read()
        XCTAssertEqual(used.first?.name, "main")
        XCTAssertGreaterThan(used.reduce(0) { $0 + $1.seconds }, 0)
    }

    private var time: TimeInterval = 100
    private var lines: [String] = []

    private func watch() -> RoomStallWatch {
        let watch = RoomStallWatch(now: { [unowned self] in time })
        watch.start { [unowned self] in lines.append($0) }
        watch.stop()   // turned by hand below
        lines = []
        return watch
    }

    private func turn(_ watch: RoomStallWatch, takes: TimeInterval) {
        watch.turned(busy: true)
        time += takes
        watch.turned(busy: false)
    }

    func testALongTurnIsSaidWithWhatWasBeingDone() {
        let watch = watch()
        watch.doing("Share to the bar")
        turn(watch, takes: 0.2)
        XCTAssertEqual(lines, [])
        turn(watch, takes: 0.4)
        XCTAssertEqual(lines, ["Stall: main thread 400 ms, doing Share to the bar"])
    }

    func testSleepingIsNotBeingBusyAndSeveralTurnsAreNotOne() {
        let watch = watch()
        turn(watch, takes: 0.01)
        time += 60
        watch.turned(busy: true)
        for _ in 0..<10 { time += 0.1; watch.turned(busy: true) }
        watch.turned(busy: false)
        XCTAssertEqual(lines, [])
    }

    func testNotMoreThanOnceInTenSeconds() {
        let watch = watch()
        turn(watch, takes: 1)
        turn(watch, takes: 1)
        XCTAssertEqual(lines.count, 1)
        time += 10
        turn(watch, takes: 1)
        XCTAssertEqual(lines.count, 2)
    }

    func testALineSaysHowMuchWasWorkAndHowManyWereLeftOut() {
        var ran: TimeInterval = 0
        let watch = RoomStallWatch(now: { [unowned self] in time }, cpu: { ran })
        watch.start { [unowned self] in lines.append($0) }
        watch.stop()
        lines = []
        func turn(takes: TimeInterval, running: TimeInterval) {
            watch.turned(busy: true)
            time += takes
            ran += running
            watch.turned(busy: false)
        }
        watch.doing("page rooms")
        turn(takes: 5, running: 0.04)
        turn(takes: 1, running: 1)
        turn(takes: 1, running: 1)
        time += 10
        turn(takes: 0.5, running: 0.45)
        XCTAssertEqual(lines, ["Stall: main thread 5000 ms (working 40 ms), doing page rooms",
                               "Stall: main thread 500 ms (working 450 ms), doing page rooms (2 more not written before it)"])
    }

    func testAStallThatDoesNotEndIsSaidOnce() {
        let watch = watch()
        watch.turned(busy: true)
        time += 4
        watch.look()
        XCTAssertEqual(lines, [])
        time += 3
        watch.look()
        watch.look()
        XCTAssertEqual(lines, ["Stall: main thread 7000 ms so far, doing starting"])
    }

    func testItHearsTheRealMainRunLoop() {
        let watch = RoomStallWatch()
        let said = expectation(description: "stall")
        said.assertForOverFulfill = false
        watch.start { if $0.hasPrefix("Stall: main thread ") { said.fulfill() } }
        DispatchQueue.main.async { Thread.sleep(forTimeInterval: 0.3) }
        wait(for: [said], timeout: 5)
        watch.stop()
    }

    func testALineSaysWhenTheThingItNamesBeganLongBefore() {
        let watch = watch()
        watch.doing("Share to the bar")
        time += 30
        turn(watch, takes: 0.4)
        XCTAssertEqual(lines, ["Stall: main thread 400 ms, doing Share to the bar, begun 30 s before"])
    }

    func testAHeldMainThreadHasItsStackWrittenDown() {
        let watch = RoomStallWatch()
        let lock = NSLock()
        var said: [String] = []
        watch.start { line in lock.lock(); said.append(line); lock.unlock() }
        watch.doing("Share to the bar")
        let done = expectation(description: "turn over")
        DispatchQueue.main.async {
            watch.lookClosely(for: 2, after: 0.1)
            Thread.sleep(forTimeInterval: 0.4)
            done.fulfill()
        }
        wait(for: [done], timeout: 5)
        watch.stop()
        lock.lock(); let stacks = said.filter { $0.hasPrefix("Stall stack, ") }; lock.unlock()
        XCTAssertEqual(stacks.count, 1, "once a turn")
        XCTAssertTrue(stacks.first?.contains("sleep") == true, stacks.first ?? "none")
    }

    func testItIsGivenNoWordsFromOutsideTheCode() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let wiring = try String(contentsOf: root.appendingPathComponent("App/UI/Rooms/Live/LiveRoomStore+Waits.swift"),
                                encoding: .utf8)
        XCTAssertEqual(wiring.components(separatedBy: "stalls.doing(").count - 1, 2, "only a wait\u{2019}s name and a page\u{2019}s")
    }
}
