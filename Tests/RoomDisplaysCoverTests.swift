import XCTest

/// Day 31: the audience screen covers its display without macOS full screen, a kept full screen of yours is never
/// left half way, and a "settings changed" with nothing different is nothing. No window here is put on screen.
final class RoomDisplaysCoverTests: XCTestCase {
    func testTheAudienceScreenIsOverTheMenuBarAndUnderTheIsland() {
        XCTAssertGreaterThan(RoomWindowRules.audience.rawValue, NSWindow.Level.mainMenu.rawValue)
        XCTAssertGreaterThan(RoomWindowRules.audience.rawValue, NSWindow.Level.statusBar.rawValue, "the menu bar\u{2019}s icons")
        XCTAssertGreaterThan(RoomWindowRules.audience.rawValue, NSWindow.Level.dock.rawValue)
        XCTAssertGreaterThan(RoomWindowRules.island.rawValue, RoomWindowRules.audience.rawValue)
        XCTAssertLessThan(RoomWindowRules.island.rawValue, NSWindow.Level.popUpMenu.rawValue)
        for kind in [RoomWindowKind.audience, .audienceCopy] {
            XCTAssertEqual(kind.rules.level.value, RoomWindowRules.audience)
            XCTAssertEqual(kind.rules.spaces, .covering)
        }
    }

    private let level = 26

    private func wrong(_ display: CGRect, _ change: (inout RoomScreenRules.Cover.Seen) -> Void) -> [String] {
        var seen = RoomScreenRules.Cover.Seen(frame: display, level: level, display: "tv", shown: true)
        change(&seen)
        return RoomScreenRules.Cover.wrong(seen, display: "tv", frame: display, level: level)
    }

    func testTheWholeDisplayWhereverItIs() {
        let beside = [CGRect(x: -1920, y: 0, width: 1920, height: 1080), CGRect(x: 0, y: 982, width: 2560, height: 1440),
                      CGRect(x: 1512, y: -98, width: 1920, height: 1080)]
        for display in beside {
            XCTAssertEqual(wrong(display) { _ in }, [], "\(display)")
            // macOS\u{2019}s title strip, or anything short of the whole display.
            XCTAssertEqual(wrong(display) { $0.frame.size.height -= 32 }.count, 1, "\(display)")
            XCTAssertEqual(wrong(display) { $0.frame.origin.x += 1 }.count, 1)
        }
    }

    func testWhatIsPutRight() {
        let display = CGRect(x: 1512, y: 0, width: 1920, height: 1080)
        XCTAssertEqual(wrong(display) { $0.level = 0 }, ["level 0, not 26"])
        XCTAssertEqual(wrong(display) { $0.display = "lap" }, ["on another display"])
        XCTAssertEqual(wrong(display) { $0.shown = false; $0.display = nil }, ["not shown"])
    }

    func testSettingsChangedWithNothingDifferentIsNothing() {
        let lap = DisplayChange.Shape(id: "lap", frame: CGRect(x: 0, y: 0, width: 1512, height: 982), scale: 2,
                                      mirrors: nil, main: true)
        let tv = DisplayChange.Shape(id: "tv", frame: CGRect(x: 1512, y: 0, width: 1920, height: 1080), scale: 1,
                                     mirrors: nil, main: false)
        XCTAssertTrue(DisplayChange.same([lap, tv], [tv, lap]), "the order they are listed in is nothing")
        XCTAssertFalse(DisplayChange.same([lap, tv], [lap]))
        let changes: [(inout DisplayChange.Shape) -> Void] = [
            { $0.frame.origin.x = -1920 }, { $0.frame.size.width = 1280 }, { $0.scale = 2 }, { $0.mirrors = "lap" },
            { $0.main = true }, { $0.id = "other" }]
        for change in changes {
            var other = tv
            change(&other)
            XCTAssertFalse(DisplayChange.same([lap, tv], [lap, other]))
        }
    }

    func testTheDisplaysAreStillForTwoSeconds() {
        func still(_ since: TimeInterval, reconfiguring: Bool = false) -> Bool {
            DisplayChange.isStill(reconfiguring: reconfiguring, since: since, quietFor: RoomMineFull.still)
        }
        XCTAssertEqual(RoomMineFull.still, 2)
        XCTAssertFalse(still(1.9))
        XCTAssertTrue(still(2))
        XCTAssertFalse(still(30, reconfiguring: true))
    }

    func testAKeptFullScreenIsAskedTwiceAtMostAndNeverLeftHalfWay() {
        func after(full: Bool, entered: Bool = false, home: Bool = false, asks: Int = 1, waits: Int = 0) -> RoomMineFull.Step {
            RoomMineFull.after(full: full, entered: entered, home: home, asks: asks, waits: waits)
        }
        XCTAssertEqual(after(full: true, entered: true), .leave)
        XCTAssertEqual(after(full: false, home: true), .ask, "macOS dropped it")
        XCTAssertEqual(after(full: false, home: true, asks: 2), .leave, "once more, no more")
        XCTAssertEqual(after(full: true), .wait, "a slow Mac is given time")
        XCTAssertEqual(after(full: true, waits: 2), .putBack)
        XCTAssertEqual(after(full: false), .putBack, "neither its frame nor full screen")
    }
}
