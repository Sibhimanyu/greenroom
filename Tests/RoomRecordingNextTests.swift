import XCTest

/// Next, rule by rule (plans/rooms/briefs/day-28-recording-next.md, "How it behaves").
final class RoomRecordingNextTests: XCTestCase {
    private typealias On = RoomRecordingNext.On

    private func recording(on: On = .layout(.auto)) -> RoomRecordingNext {
        var next = RoomRecordingNext()
        next.update(recording: true, on: on, now: 0) { _ in true }
        return next
    }

    private func press(_ next: inout RoomRecordingNext, _ mode: RoomRecordingMode, on: On = .layout(.auto),
                       title: String = "x") -> On? {
        next.press(mode, title: title, on: on, recording: true)
    }

    func testOnePressChoosesBeforeRecording() {
        var next = RoomRecordingNext()
        XCTAssertEqual(next.press(.sideBySide, title: "x", on: .myView, recording: false), .layout(.sideBySide))
        XCTAssertNil(next.ready)
    }

    func testWhileRecordingOnePressOnlyGetsItReady() {
        var next = recording()
        XCTAssertNil(press(&next, .sideBySide))
        XCTAssertEqual(next.ready, .sideBySide)
        XCTAssertNil(next.back)
        XCTAssertNil(press(&next, .everyone), "another one takes its place")
        XCTAssertEqual(next.ready, .everyone)
    }

    func testASecondPressSwitches() {
        var next = recording()
        _ = press(&next, .sideBySide)
        XCTAssertEqual(press(&next, .sideBySide), .layout(.sideBySide))
        XCTAssertNil(next.ready)
    }

    func testPressingTheOneThatIsOnClearsNext() {
        var next = recording()
        _ = press(&next, .sideBySide)
        XCTAssertNil(press(&next, .auto))
        XCTAssertNil(next.ready)
    }

    func testEscapeClearsNext() {
        var next = recording()
        _ = press(&next, .sideBySide)
        next.clear()
        XCTAssertNil(next.ready)
        XCTAssertNil(next.take(on: .layout(.auto)), "nothing to switch to")
    }

    func testAfterASwitchNextClearsAndGoBackWorksOnce() {
        var next = recording()
        _ = press(&next, .sideBySide)
        XCTAssertNil(next.back, "only after a switch")
        XCTAssertEqual(next.take(on: .layout(.auto)), .layout(.sideBySide))
        XCTAssertNil(next.ready)
        next.update(recording: true, on: .layout(.sideBySide), now: 0) { _ in true }
        XCTAssertEqual(next.back, .layout(.auto))
        XCTAssertEqual(next.goBack(), .layout(.auto))
        next.update(recording: true, on: .layout(.auto), now: 0) { _ in true }
        XCTAssertNil(next.back)
        XCTAssertNil(next.goBack())
    }

    func testGoBackReturnsToMyView() {
        var next = recording(on: .myView)
        _ = press(&next, .everyone, on: .myView)
        _ = press(&next, .everyone, on: .myView)
        XCTAssertEqual(next.goBack(), .myView)
    }

    func testWhatCanNoLongerBeShownClearsNextAndSaysWhy() {
        for (mode, title, line) in [(RoomRecordingMode.person(7), "Maya", "Maya left, so nothing is next"),
                                    (.screenOnly, "Screen only", "The screen share ended, so nothing is next"),
                                    (.everyone, "Gallery", "Too few people for Gallery now, so nothing is next")] {
            var next = recording()
            _ = press(&next, mode, title: title)
            next.update(recording: true, on: .layout(.auto), now: 10) { $0 != mode }
            next.update(recording: true, on: .layout(.auto), now: 12) { $0 != mode }
            XCTAssertNil(next.ready)
            XCTAssertEqual(next.gone, line)
            XCTAssertNil(next.back, "the recording was not switched")
            _ = press(&next, .sideBySide)
            XCTAssertNil(next.gone, "the next press takes the line away")
        }
    }

    func testADropForAMomentKeepsNext() {
        var next = recording()
        _ = press(&next, .person(7), title: "Maya")
        next.update(recording: true, on: .layout(.auto), now: 10) { _ in false }
        next.update(recording: true, on: .layout(.auto), now: 11.9) { _ in false }
        XCTAssertEqual(next.ready, .person(7))
        XCTAssertEqual(next.blocked, "Maya left. Waiting a moment.")
        XCTAssertNil(next.take(on: .layout(.auto)), "Switch to this is off")
        XCTAssertNil(press(&next, .person(7)), "and so is a second press")
        XCTAssertEqual(next.ready, .person(7))
        next.update(recording: true, on: .layout(.auto), now: 12) { _ in true }
        XCTAssertNil(next.blocked)
        // The wait starts over with the next drop.
        next.update(recording: true, on: .layout(.auto), now: 20) { _ in false }
        next.update(recording: true, on: .layout(.auto), now: 21) { _ in false }
        XCTAssertEqual(next.ready, .person(7))
        next.update(recording: true, on: .layout(.auto), now: 22) { _ in false }
        XCTAssertNil(next.ready)
        XCTAssertNil(next.blocked)
    }

    func testGoBackGoesWhenTheOneBeforeCanNotBeShown() {
        var next = recording(on: .layout(.person(7)))
        _ = press(&next, .auto, on: .layout(.person(7)))
        _ = next.take(on: .layout(.person(7)))
        next.update(recording: true, on: .layout(.auto), now: 0) { $0 != .person(7) }
        XCTAssertFalse(next.canGoBack)
        XCTAssertNil(next.goBack())
        next.update(recording: true, on: .layout(.auto), now: 1) { _ in true }
        XCTAssertTrue(next.canGoBack, "back again, and so is the way to them")
    }

    func testStoppingClearsAll() {
        var next = recording()
        _ = press(&next, .sideBySide)
        _ = next.take(on: .layout(.auto))
        _ = press(&next, .everyone, on: .layout(.sideBySide))
        next.update(recording: false, on: .layout(.sideBySide), now: 0) { _ in true }
        XCTAssertEqual(next, RoomRecordingNext())
    }

    func testAChangeFromElsewhereKeepsNext() {
        var next = recording()
        _ = press(&next, .sideBySide)
        next.update(recording: true, on: .layout(.justMe), now: 0) { _ in true }
        XCTAssertEqual(next.ready, .sideBySide)
        XCTAssertEqual(next.back, .layout(.auto))
        next.update(recording: true, on: .layout(.sideBySide), now: 0) { _ in true }
        XCTAssertNil(next.ready, "it is on already")
    }

    func testWhatCanBeShownFollowsThePanelsOffer() {
        func can(_ mode: RoomRecordingMode, others: Int, screen: Bool = false) -> Bool {
            RoomRecordingNext.can(mode, facts: .init(others: others, screen: screen), own: [], people: [7], audience: false)
        }
        XCTAssertTrue(can(.person(7), others: 1))
        XCTAssertFalse(can(.person(8), others: 1))
        XCTAssertTrue(can(.screenOnly, others: 0, screen: true))
        XCTAssertFalse(can(.screenOnly, others: 2))
        XCTAssertFalse(can(.everyone, others: 1))
        XCTAssertFalse(can(.own("gone"), others: 3))
        XCTAssertFalse(can(.audience, others: 3))
    }

    func testHowManyMoreAreCounted() {
        XCTAssertEqual(RoomRecordingNext.more(.init(), chosen: nil, own: []), 3)
        XCTAssertEqual(RoomRecordingNext.more(.init(others: 2), chosen: nil, own: []), 0)
        XCTAssertNil(RoomRecordingNext.moreLine(0))
        XCTAssertEqual(RoomRecordingNext.moreLine(3), "3 more when someone else joins")
    }

    func testPeopleTalkingFirstThenByNameAndSearchedOnlyWhenMany() {
        func person(_ id: UInt32, _ name: String, talking: Bool = false) -> RoomRecordingNextShown.Person {
            .init(id: id, name: name, talking: talking)
        }
        let few = RoomRecordingNext.ordered([person(1, "Zed"), person(2, "Ana"), person(3, "Li", talking: true)])
        XCTAssertEqual(few.map(\.name), ["Li", "Ana", "Zed"])
        XCTAssertFalse(RoomRecordingNext.searches(few))
        XCTAssertEqual(RoomRecordingNext.matching(few, "zz").count, 3, "no field, no filter")
        let many = few + (4...7).map { person($0, "P\($0)") }
        XCTAssertTrue(RoomRecordingNext.searches(many))
        XCTAssertEqual(RoomRecordingNext.matching(many, " an ").map(\.name), ["Ana"])
        XCTAssertTrue(RoomRecordingNext.matching(many, "qq").isEmpty)
    }
}
