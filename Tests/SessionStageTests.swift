import XCTest

// Spec: studio-recording R70 (whiteboard page after the program), R65.1; session-phase follow-up
// The picture's lifetime through SessionStage's interface, with a fake host and a fake stage.

private final class FakeStage {}

@MainActor
private final class FakeStageHost: SessionStageHost {
    var calls: [String] = []
    var graphicsSaysNo = false
    var made: [FakeStage] = []

    func makeStage() -> FakeStage? {
        calls.append("make")
        if graphicsSaysNo { return nil }
        let s = FakeStage(); made.append(s); return s
    }
    func makeProgram(for stage: FakeStage) { calls.append("program") }
    func pushWhiteboardPage(to stage: FakeStage) { calls.append("whiteboard") }
    func bindStageObservers(to stage: FakeStage) { calls.append("observe") }
    func releaseStageSidecars() { calls.append("sidecars") }
    func releaseStageUsers() { calls.append("users") }
    func stop(_ stage: FakeStage) { calls.append("stop") }
    func resetStageState() { calls.append("reset") }
}

@MainActor
final class SessionStageTests: XCTestCase {

    private func make() -> (SessionStage<FakeStageHost>, FakeStageHost) {
        let host = FakeStageHost()
        return (SessionStage(host: host), host)
    }

    func testEnsureMakesStageThenProgramThenWhiteboardThenObservers() {
        let (s, h) = make()
        XCTAssertNotNil(s.ensure())
        XCTAssertEqual(h.calls, ["make", "program", "whiteboard", "observe"])
    }

    func testEnsureIsIdempotent() {
        let (s, h) = make()
        let a = s.ensure(), b = s.ensure()
        XCTAssertTrue(a === b)
        XCTAssertEqual(h.made.count, 1)
        XCTAssertEqual(h.calls.filter { $0 == "program" }.count, 1)
    }

    func testGraphicsRefusalLeavesNoStageAndNothingElseRuns() {
        let (s, h) = make()
        h.graphicsSaysNo = true
        XCTAssertNil(s.ensure())
        XCTAssertNil(s.stage)
        XCTAssertEqual(h.calls, ["make"])
    }

    func testStopLetsGoInOrderAndForgetsTheStage() {
        let (s, h) = make()
        _ = s.ensure(); h.calls = []
        s.cameraUIDs = ["a", "b"]
        s.stop()
        XCTAssertEqual(h.calls, ["sidecars", "users", "stop", "reset"])
        XCTAssertNil(s.stage)
        XCTAssertNil(s.cameraUIDs)
    }

    func testStopWithNoStageStillReleasesSidecarsOnly() {
        let (s, h) = make()
        s.stop()
        XCTAssertEqual(h.calls, ["sidecars"])
    }

    func testAStoppedStageIsMadeAgainFresh() {
        let (s, h) = make()
        let first = s.ensure(); s.stop()
        let second = s.ensure()
        XCTAssertFalse(first === second)
        XCTAssertEqual(h.made.count, 2)
    }

    func testAStageProblemIsReportedOncePerMessageUntilTheStageStops() {
        let (s, host) = make()
        withExtendedLifetime(host) {}
        XCTAssertTrue(s.shouldReport("no screen"))
        XCTAssertFalse(s.shouldReport("no screen"))
        XCTAssertTrue(s.shouldReport("no camera"))
        XCTAssertTrue(s.shouldReport("no screen"))
        _ = s.ensure(); s.stop()
        XCTAssertTrue(s.shouldReport("no screen"))
        withExtendedLifetime(host) {}
    }

    // Spec: session-phase follow-up (weak hosts)
    func testAHostThatIsGoneMakesEnsureNilAndStopANoOp() {
        var host: FakeStageHost? = FakeStageHost()
        let s = SessionStage(host: host!)
        host = nil
        XCTAssertNil(s.ensure())
        s.stop()
        XCTAssertNil(s.stage)
    }
}
