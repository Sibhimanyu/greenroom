import XCTest

// Spec: studio-recording R65.1; session-phase follow-up
// The countdown through RecordCountdown's interface: a fake clock that can cancel between ticks.

@MainActor
private final class FakeCountdownHost: RecordCountdownHost {
    var countdownSeconds = 3
    var shown: [Int?] = []
    var lines: [String] = []
    var goes = 0
    /// Runs on the n-th wait (1-based), to cancel or start a second run mid-count.
    var onWait: [Int: () -> Void] = [:]
    var waits = 0

    func showCountdown(_ remaining: Int?) { shown.append(remaining) }
    func announceGo() { goes += 1 }
    func log(_ line: String) { lines.append(line) }
    func waitOneSecond() async { waits += 1; onWait[waits]?() }
}

@MainActor
final class RecordCountdownTests: XCTestCase {

    private func make(seconds: Int = 3) -> (RecordCountdown, FakeCountdownHost) {
        let host = FakeCountdownHost()
        host.countdownSeconds = seconds
        return (RecordCountdown(host: host), host)
    }

    func testCountsDownThenGoesAndClearsTheNumber() async {
        let (c, h) = make()
        let finished = await c.run()
        XCTAssertTrue(finished)
        XCTAssertEqual(h.shown, [3, 2, 1, nil])
        XCTAssertEqual(h.goes, 1)
        XCTAssertFalse(c.isRunning)
    }

    func testOffReturnsAtOnceAndShowsNothing() async {
        let (c, h) = make(seconds: 0)
        let finished = await c.run()
        XCTAssertTrue(finished)
        XCTAssertTrue(h.shown.isEmpty)
        XCTAssertEqual(h.goes, 0)
        XCTAssertEqual(h.waits, 0)
    }

    func testRecordModeCanLeaveTheGoToItself() async {
        let (c, h) = make()
        _ = await c.run(announceGo: false)
        XCTAssertEqual(h.goes, 0)
    }

    func testCancelMidCountStopsItSaysSoAndNeverGoes() async {
        let (c, h) = make()
        h.onWait[1] = { c.cancel() }
        let finished = await c.run()
        XCTAssertFalse(finished)
        XCTAssertEqual(h.shown, [3, nil])
        XCTAssertEqual(h.lines, ["Recording cancelled during the countdown."])
        XCTAssertEqual(h.goes, 0)
        XCTAssertFalse(c.isRunning)
    }

    func testCancelWithNoCountdownSaysNothing() {
        let (c, h) = make()
        c.cancel()
        XCTAssertTrue(h.lines.isEmpty)
        XCTAssertTrue(h.shown.isEmpty)
    }

    func testIsRunningWhileANumberIsOnScreen() async {
        let (c, h) = make()
        var during: [Bool] = []
        h.onWait[1] = { during.append(c.isRunning) }
        h.onWait[3] = { during.append(c.isRunning) }
        _ = await c.run()
        XCTAssertEqual(during, [true, true])
    }

    func testANewRunSupersedesAStaleOne() async {
        let (c, h) = make()
        // Cancelled, then a second countdown starts before the first one's clock returns: the first stays cancelled.
        var second: Task<Bool, Never>?
        h.onWait[1] = {
            c.cancel()
            second = Task { @MainActor in await c.run() }
        }
        let first = await c.run()
        XCTAssertFalse(first)
        let secondFinished = await second?.value
        XCTAssertEqual(secondFinished, true)
    }

    // Spec: session-phase follow-up (weak hosts)
    func testAHostThatIsGoneEndsTheCountdownQuietly() async {
        var host: FakeCountdownHost? = FakeCountdownHost()
        let c = RecordCountdown(host: host!)
        host = nil
        let finished = await c.run()
        XCTAssertFalse(finished)
        c.cancel()
        XCTAssertFalse(c.isRunning)
    }
}
