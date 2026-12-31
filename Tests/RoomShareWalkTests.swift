import XCTest

/// Night 3: every way a share starts and ends, with made-up sources, through the bar's own decision
/// (`RoomShareFlow`, which `LiveRoomSharing` feeds). What the room and the bar show, and that nothing is left on.
final class RoomShareWalkTests: XCTestCase {
    /// The two things that can be shared: a whole screen has a display to lose, one window has none.
    private let sources: [(name: String, display: String?)] = [("whole screen", "lap-screen"), ("one window", nil)]

    private struct Walk {
        var flow = RoomShareFlow()
        var model = RoomModel(room: SavedRoom(name: "Room"))
        var display: String?
        var recording = false
        var asked = false
        var stoppedByRoom = 0
        var now: TimeInterval = 0

        /// One beat of the room, half a second after the last.
        @discardableResult
        mutating func beat(live: Bool = true, asleep: Bool = false, permissionLost: Bool = false,
                           connected: [String] = ["lap-screen", "tv"], refused: RoomShareFlow.Refused? = nil,
                           needsRoom: Bool = false, after: TimeInterval = 0.5) -> String? {
            now += after
            var m = RoomModel(room: model.room)
            m.hides = [.fold]
            if recording { m.recording = RoomTake(seconds: 1) }
            let facts = RoomShareWatch.Facts(asked: asked, live: live && asked, asleep: asleep,
                                             permissionLost: permissionLost, display: display, connected: connected)
            let out = flow.follow(&m, facts, refused: refused, needsRoom: needsRoom, at: now)
            if out.stop { asked = false; stoppedByRoom += 1 }
            model = m
            return out.words
        }

        var stand: RoomSharing.Stand { flow.sharing.stand }
    }

    private func started(_ display: String?) -> Walk {
        var w = Walk()
        w.display = display
        w.asked = true
        w.beat()
        return w
    }

    /// After a share is over: the room, no line that offers to stop, and a new share starts afresh.
    private func assertNothingLeft(_ w: Walk, _ name: String, line: UInt = #line) {
        var w = w
        XCTAssertNil(w.beat(), name, line: line)
        XCTAssertEqual(w.stand, .room, name, line: line)
        XCTAssertNil(w.model.problem, name, line: line)
        w.asked = true
        XCTAssertNil(w.beat(), name, line: line)
        XCTAssertEqual(w.stand, .bar, name, line: line)
    }

    func testStartFoldsOnlyOnceThereIsAPicture() {
        for source in sources {
            var w = Walk()
            w.display = source.display
            w.asked = true
            XCTAssertNil(w.beat(live: false), source.name)
            XCTAssertEqual(w.stand, .room, source.name)
            w.beat()
            XCTAssertEqual(w.stand, .bar, source.name)
        }
    }

    /// Permission refused, or a window that gives no picture (closed or minimised as it was chosen).
    func testAStartThatFailsStaysInTheRoomAndSaysWhy() {
        for source in sources {
            var w = Walk()
            w.display = source.display
            w.asked = true
            XCTAssertNil(w.beat(live: false), source.name)
            XCTAssertEqual(w.beat(live: false, after: 8), RoomShareWatch.failedWords, source.name)
            XCTAssertEqual(w.stoppedByRoom, 1, source.name)
            assertNothingLeft(w, source.name)

            var refused = Walk()
            refused.display = source.display
            refused.asked = true
            XCTAssertEqual(refused.beat(live: false, permissionLost: true), RoomShareWatch.permissionWords, source.name)
            assertNothingLeft(refused, source.name)
        }
    }

    /// The window closed, macOS's Stop sharing, a laptop let on screen: the engine stops asking.
    func testAShareTheEngineEndsIsSaidOnce() {
        for source in sources {
            var w = started(source.display)
            w.asked = false
            XCTAssertEqual(w.beat(), RoomSharing.lostWords, source.name)
            assertNothingLeft(w, source.name)
        }
    }

    /// Stop from the room, the bar and the shortcut all press `stopShare`, which says it was you first.
    func testYourOwnStopSaysNothing() {
        for source in sources {
            for beside in [false, true] {
                var w = started(source.display)
                if beside { w.beat(needsRoom: true) }
                w.flow.sharing.youStopped()
                w.asked = false
                XCTAssertNil(w.beat(), source.name)
                assertNothingLeft(w, source.name)
            }
        }
        var model = RoomModel(room: SavedRoom(name: "Room"))
        var pressed: [String] = []
        var actions = RoomActions()
        actions.share = { pressed.append("share") }
        actions.stopShare = { pressed.append("stop") }
        RoomKeyRules.press(.share, in: model, actions: actions)?()
        model.iAmSharing = true
        RoomKeyRules.press(.share, in: model, actions: actions)?()
        XCTAssertEqual(pressed, ["share", "stop"])
    }

    func testTheSharedScreenUnpluggedEndsItAndAnotherIsNeverShownInItsPlace() {
        var w = started("tv")
        XCTAssertNil(w.beat(connected: ["lap-screen"]))
        // The capture has moved to the laptop's screen by now and has a picture again.
        w.display = "lap-screen"
        XCTAssertEqual(w.beat(connected: ["lap-screen"], after: 1.5), RoomShareWatch.unpluggedWords)
        XCTAssertEqual(w.stoppedByRoom, 1)
        w.display = "tv"
        assertNothingLeft(w, "unplugged")
    }

    func testAnotherScreenUnpluggedOrAShortDropChangesNothing() {
        var w = started("lap-screen")
        w.beat(connected: ["lap-screen"], after: 30)
        XCTAssertEqual(w.stand, .bar)
        w.beat(connected: ["tv"])
        XCTAssertNil(w.beat())
        XCTAssertNil(w.beat(connected: ["tv"]))
        XCTAssertEqual(w.stand, .bar)
        XCTAssertEqual(w.stoppedByRoom, 0)
    }

    /// One window moves between screens: unplugging one is nothing to it, also after narrowing from a whole screen.
    func testNarrowingToOneWindowForgetsTheScreen() {
        var w = started("tv")
        w.display = nil
        XCTAssertNil(w.beat(connected: ["lap-screen"], after: 30))
        XCTAssertEqual(w.stand, .bar)
    }

    /// Minimised after its picture came: the capture keeps the last one, so the bar stays and the line says so.
    func testAMinimisedWindowKeepsTheBar() {
        var watch = RoomWindowWatch()
        watch.look(onScreen: true, movedDesktop: false)
        watch.look(onScreen: false, movedDesktop: false)
        XCTAssertTrue(watch.isOutOfSight)
        var w = started(nil)
        XCTAssertNil(w.beat(after: 60))
        XCTAssertEqual(w.stand, .bar)
        var m = w.model
        m.toast = RoomToast(text: RoomWindowWords.outOfSight, button: RoomWindowWords.another)
        XCTAssertEqual(RoomIslandRules.standing(m).first?.title, RoomWindowWords.outOfSight)
    }

    func testSleepAndWake() {
        for source in sources {
            var w = started(source.display)
            XCTAssertNil(w.beat(live: false, asleep: true, connected: [], after: 3600), source.name)
            // Awake: the capture and the screens take a moment.
            XCTAssertNil(w.beat(live: false, connected: ["lap-screen"]), source.name)
            XCTAssertNil(w.beat(after: 1), source.name)
            XCTAssertEqual(w.stand, .bar, source.name)
            XCTAssertEqual(w.stoppedByRoom, 0, source.name)
        }
    }

    /// The call refuses (a guest's own share does this where one may share at a time) or ends: your share stays.
    func testTheCallRefusingOrEndingLeavesYourShareOn() {
        for source in sources {
            var w = started(source.display)
            w.recording = true
            XCTAssertNil(w.beat(refused: .yourScreen), source.name)
            XCTAssertEqual(w.stand, .bar, source.name)
            XCTAssertEqual(w.model.problem?.text, RoomShareWatch.refusedWords(recording: true), source.name)
            XCTAssertEqual(w.model.problem?.button, "Stop sharing", source.name)
            // The guest stops sharing, or the call ends: the line goes, the share and the bar stay.
            XCTAssertNil(w.beat(), source.name)
            XCTAssertNil(w.model.problem, source.name)
            XCTAssertEqual(w.stand, .bar, source.name)
            XCTAssertEqual(w.stoppedByRoom, 0, source.name)
        }
    }

    func testALaptopTakingOver() {
        for source in sources {
            // Let on by itself: said. Chosen by you: not.
            var w = started(source.display)
            w.asked = false
            XCTAssertEqual(w.beat(), RoomSharing.lostWords, source.name)
            var chosen = started(source.display)
            chosen.flow.sharing.youStopped()
            chosen.asked = false
            XCTAssertNil(chosen.beat(), source.name)
            // The call refusing the laptop's screen is said too, with Stop sharing.
            XCTAssertNil(chosen.beat(refused: .laptop), source.name)
            XCTAssertEqual(chosen.model.problem?.text, "Participants can\u{2019}t see the laptop\u{2019}s screen.", source.name)
            XCTAssertEqual(chosen.model.problem?.button, "Stop sharing", source.name)
            assertNothingLeft(chosen, source.name)
        }
    }

    /// Closing the room, from every point: the room is back and a folding bar is not left behind.
    func testClosingLeavesNoBar() {
        for finished in [false, true] {
            var fold = RoomBarFold()
            let turn = fold.fold()!
            if finished { XCTAssertTrue(fold.finish(turn)) }
            let back = fold.unfold()!
            XCTAssertTrue(fold.finish(back))
            XCTAssertEqual(fold.state, .room)
        }
        for source in sources {
            var w = started(source.display)
            _ = w.flow.sharing.follow(sharing: false, roomOpen: false)
            XCTAssertEqual(w.stand, .room, source.name)
        }
    }
}
