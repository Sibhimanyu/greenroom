import XCTest

// Spec: crash-safe-recording R14
@MainActor
final class StayAwakeTests: XCTestCase {

    private func phase(_ events: [SessionPhase.Event]) -> SessionPhase {
        var p = SessionPhase()
        events.forEach { p.apply($0) }
        return p
    }

    private let started: [SessionPhase.Event] = [.recordStartRequested, .recordPictureUp, .recordStartTaskFinished(startID: 1)]

    func testEveryRunState() {
        XCTAssertFalse(StayAwakeRules.shouldStayAwake(phase([])), "idle")
        XCTAssertFalse(StayAwakeRules.shouldStayAwake(phase([.recordStartRequested])), "counting down / starting")
        XCTAssertFalse(StayAwakeRules.shouldStayAwake(phase(started)), "session up, no take")
        XCTAssertTrue(StayAwakeRules.shouldStayAwake(phase(started + [.takeBegan])), "recording")
        XCTAssertTrue(StayAwakeRules.shouldStayAwake(phase(started + [.takeBegan, .takePaused])), "paused")
        XCTAssertTrue(StayAwakeRules.shouldStayAwake(phase(started + [.takeBegan, .takePaused, .takeResumed])), "resumed")
        XCTAssertTrue(StayAwakeRules.shouldStayAwake(phase(started + [.takeBegan, .takeFinishing])), "saving: held until the file is closed")
        XCTAssertFalse(StayAwakeRules.shouldStayAwake(phase(started + [.takeBegan, .takeFinishing, .takeSaved])), "ended")
        XCTAssertFalse(StayAwakeRules.shouldStayAwake(phase(started + [.takeBegan, .recorderStoppedItself])), "recorder ended itself")
        XCTAssertFalse(StayAwakeRules.shouldStayAwake(phase(started + [.takeBegan, .takeDroppedAtQuit])), "quit")
        XCTAssertTrue(StayAwakeRules.shouldStayAwake(phase(started + [.takeBegan, .takeFinishingAtMeetingEnd])), "End Session: held while the file closes")
        XCTAssertFalse(StayAwakeRules.shouldStayAwake(phase(started + [.takeBegan, .takeFinishingAtMeetingEnd, .takeSaved])), "End Session saved")
    }

    func testStepsFollowTheHold() {
        let rec = phase(started + [.takeBegan]), idle = phase([])
        XCTAssertEqual(StayAwakeRules.step(holding: false, phase: rec), .begin)
        XCTAssertEqual(StayAwakeRules.step(holding: true, phase: rec), .nothing)
        XCTAssertEqual(StayAwakeRules.step(holding: true, phase: idle), .end)
        XCTAssertEqual(StayAwakeRules.step(holding: false, phase: idle), .nothing)
    }

    func testOwnerHoldsOnceAndEndsOnce() {
        var begun = 0, ended = 0
        var lines: [String] = []
        let owner = StayAwake(hold: .init(begin: { begun += 1; return NSObject() }, end: { _ in ended += 1 }),
                              log: { lines.append($0) })
        let rec = phase(started + [.takeBegan])
        owner.update(phase: rec)
        owner.update(phase: rec)
        owner.begin()
        XCTAssertEqual(begun, 1)
        XCTAssertTrue(owner.isHolding)
        owner.update(phase: phase([]))
        owner.update(phase: phase([]))
        owner.end()
        XCTAssertEqual(ended, 1)
        XCTAssertFalse(owner.isHolding)
        XCTAssertEqual(lines.count, 2)
    }
}
