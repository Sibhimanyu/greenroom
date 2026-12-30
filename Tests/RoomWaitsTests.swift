import XCTest

final class RoomWaitsTests: XCTestCase {
    private var lines: [String] = []
    private var time = 0.0

    private func waits() -> RoomWaits {
        let made = RoomWaits()
        made.log = { [unowned self] in lines.append($0) }
        made.now = { [unowned self] in time }
        return made
    }

    func testAWaitIsSaidAtItsStartAndWithItsTimeAtItsEnd() {
        let waits = waits()
        waits.begin(.record, note: "countdown 3 s")
        time = 3.25
        waits.end(.record)
        XCTAssertEqual(lines, ["Wait: Record to recording started (countdown 3 s).",
                               "Wait: Record to recording, 3250 ms."])
    }

    func testAnEndWithNoStartSaysNothing() {
        let waits = waits()
        waits.end(.close)
        waits.begin(.close)
        waits.end(.close)
        waits.end(.close)
        XCTAssertEqual(lines.count, 2)
    }

    func testOnlyIfIdleKeepsTheFirstStart() {
        let waits = waits()
        waits.begin(.presenterCode, onlyIfIdle: true)
        time = 1
        waits.begin(.presenterCode, onlyIfIdle: true)
        time = 2
        waits.end(.presenterCode)
        XCTAssertEqual(lines.last, "Wait: Add presenter to code, 2000 ms.")
        XCTAssertEqual(lines.count, 2)
    }

    func testLeavingTheRoomDropsItsWaitsButNotTheCloseItself() {
        let waits = waits()
        waits.begin(.record)
        waits.begin(.close)
        waits.leftRoom()
        lines = []
        waits.end(.record)
        waits.end(.close)
        XCTAssertEqual(lines.count, 1)
    }

    func testAWaitTimedElsewhereIsSaidTheSameWay() {
        waits().say(.watch, seconds: 0.4, "failed")
        XCTAssertEqual(lines, ["Wait: open recording to ready to play, failed, 400 ms."])
    }

    func testTheAppStartIsSaidOnce() {
        let waits = waits()
        let start = Date(timeIntervalSince1970: 100)
        waits.home(launchedAt: nil, at: start)
        waits.home(launchedAt: start, at: start.addingTimeInterval(1.5))
        waits.home(launchedAt: start, at: start.addingTimeInterval(9))
        XCTAssertEqual(lines, ["Wait: app start to Home, 1500 ms."])
    }
}

/// The presses are held up by the app, so they are read as text.
final class RoomWaitsWiringTests: XCTestCase {
    private func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    func testEveryWaitThatIsStartedIsAlsoEnded() throws {
        let live = "App/UI/Rooms/Live/"
        let files = ["RoomVisit", "RoomBeat", "RoomTaking", "RoomClosing", "RoomBarPresses", "LiveRoomSharing",
                     "RoomHelperCodeLink", "RoomPanels"].map { live + $0 + ".swift" }
        let all = try files.map(source).joined()
        for wait in ["open", "presenterCode", "helperCode", "share", "record", "listed", "close"] {
            XCTAssertTrue(all.contains("begin(.\(wait)"), "\(wait) is never started")
            XCTAssertTrue(all.contains("end(.\(wait)"), "\(wait) is never ended")
        }
    }

    func testRoomsDoesNotReadGreenroomsSessionsPageAtLaunch() throws {
        XCTAssertTrue(try source("App/AppDelegate.swift").contains("if !RoomsSurface.isOn { RecordingsView.prewarm() }"))
    }

    func testTheStartStepsAreOneLineFromTheLaunchAndEachCountsOnce() {
        let steps = StartSteps()
        let launch = Date(timeIntervalSince1970: 100)
        XCTAssertNil(steps.line(since: launch, home: launch))
        steps.reach("app", at: launch.addingTimeInterval(0.3))
        steps.reach("engine", at: launch.addingTimeInterval(0.9))
        steps.reach("app", at: launch.addingTimeInterval(5))
        XCTAssertEqual(steps.line(since: launch, home: launch.addingTimeInterval(2.7)),
                       "Wait: app start steps, app 300, engine 900, Home 2700 ms.")
    }
}
