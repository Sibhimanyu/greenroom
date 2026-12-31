import XCTest

/// The register of Rooms' windows and its one table (day 29): what each kind is, what a display going moves, and the
/// house rule that keeps every window in it. No window here is ever put on screen.
@MainActor final class RoomsWindowsTests: XCTestCase {
    /// Says it is up without being ordered onto a screen.
    private class Up: NSWindow {
        override var isVisible: Bool { true }
        var number = 0
        override var windowNumber: Int { number }
    }
    /// Named as macOS names its own strip above a full-screen display.
    private final class FullScreenStrip: Up {}

    private let screen = StrandedWindowRule.Screen(name: "Laptop", frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                                   visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 870))
    private let second = StrandedWindowRule.Screen(name: "Room", frame: CGRect(x: 1440, y: 0, width: 1920, height: 1080),
                                                   visibleFrame: CGRect(x: 1440, y: 0, width: 1920, height: 1080))
    private let away = CGRect(x: 1600, y: 200, width: 400, height: 300)

    private func up(at frame: CGRect) -> Up { placed(Up(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true), frame) }

    private func placed<W: Up>(_ window: W, _ frame: CGRect) -> W {
        window.isReleasedWhenClosed = false
        window.setFrame(frame, display: false)
        return window
    }

    // MARK: The table

    private func kinds(_ wanted: (RoomWindowRules) -> Bool) -> Set<RoomWindowKind> {
        Set(RoomWindowKind.allCases.filter { wanted($0.rules) })
    }

    func testTheTable() {
        XCTAssertEqual(kinds { $0.presses == .through }, [.dialogShade, .barMorph, .audienceCopy, .screenNumber, .shownEdge])
        XCTAssertEqual(kinds { $0.mayBeShared }, [.sharedPanel], "a share shows only a window with a pill")
        XCTAssertEqual(kinds { $0.frosts }, [.room, .panel, .sharedPanel])
        XCTAssertEqual(kinds { $0.broughtBack },
                       [.room, .panel, .sharedPanel, .dialog, .mediaViewer, .everyday, .notes, .board])
        XCTAssertEqual(kinds { $0.keepsOrder }, [.room, .dialogShade, .myScreen, .everyday, .notes, .board])
        for kind in kinds({ $0.broughtBack }) {
            XCTAssertLessThan(kind.rules.level.value?.rawValue ?? 0, NSWindow.Level.statusBar.rawValue, "\(kind)")
        }
    }

    func testTheLevels() {
        let normal = NSWindow.Level.normal.rawValue
        let wanted: [RoomWindowKind: Int?] = [
            .room: normal, .panel: NSWindow.Level.floating.rawValue, .sharedPanel: NSWindow.Level.floating.rawValue,
            .dialog: NSWindow.Level.modalPanel.rawValue, .dialogShade: normal,
            .mediaViewer: NSWindow.Level.floating.rawValue, .bar: NSWindow.Level.statusBar.rawValue,
            .barMorph: NSWindow.Level.statusBar.rawValue, .audience: RoomWindowRules.audience.rawValue,
            .audienceCopy: RoomWindowRules.audience.rawValue, .screenNumber: NSWindow.Level.popUpMenu.rawValue,
            .myScreen: normal, .shownEdge: nil, .shownControls: nil,
            .menuCard: NSWindow.Level.popUpMenu.rawValue, .island: nil, .everyday: nil, .notes: nil, .board: nil]
        for kind in RoomWindowKind.allCases {
            XCTAssertEqual(kind.rules.level.value?.rawValue, wanted[kind] ?? -999, "\(kind)")
        }
    }

    func testAWindowMadeTakesItsRow() {
        for kind in RoomWindowKind.allCases where ![.island, .everyday, .notes, .board].contains(kind) {
            let window = RoomsWindows.panel(kind, contentRect: CGRect(x: 0, y: 0, width: 80, height: 60),
                                            styleMask: [.borderless, .nonactivatingPanel])
            let rules = kind.rules
            XCTAssertEqual(RoomsWindows.kind(of: window), kind)
            XCTAssertFalse(window.isReleasedWhenClosed)
            if let level = rules.level.value { XCTAssertEqual(window.level, level, "\(kind)") }
            if let spaces = rules.spaces.value { XCTAssertEqual(window.collectionBehavior, spaces, "\(kind)") }
            XCTAssertEqual(window.ignoresMouseEvents, rules.presses == .through, "\(kind)")
        }
    }

    // MARK: A display going and coming

    func testADisplayGoingMovesOnlyTheKindsTheTableBringsBack() {
        let windows = RoomWindowKind.allCases.map { kind -> (RoomWindowKind, Up) in
            let window = up(at: away)
            RoomsWindows.add(window, kind)
            return (kind, window)
        }
        let mine = Set(windows.map { ObjectIdentifier($0.1) })
        func rescue(_ screens: [StrandedWindowRule.Screen]) {
            _ = DisplayMonitor.rescue(RoomsWindows.toBringBack(rooms: true).filter { mine.contains(ObjectIdentifier($0)) },
                                      screens: screens, preferred: screen) { _ in }
        }
        rescue([screen, second])
        XCTAssertTrue(windows.allSatisfy { $0.1.frame == away }, "with its display there, nothing moves")
        rescue([screen])
        for (kind, window) in windows {
            XCTAssertEqual(window.frame.intersects(screen.frame), kind.rules.broughtBack, "\(kind)")
        }
        let after = windows.map { $0.1.frame }
        rescue([screen, second])
        XCTAssertEqual(windows.map { $0.1.frame }, after, "a display coming back moves nothing by itself")
    }

    func testAStrangersWindowIsLeftAlone() {
        let stranger = up(at: away)
        let strip = placed(FullScreenStrip(contentRect: away, styleMask: .borderless, backing: .buffered, defer: true), away)
        XCTAssertNil(RoomsWindows.kind(of: stranger))
        for list in [RoomsWindows.toBringBack(rooms: true), RoomsWindows.inStack(rooms: true), RoomsWindows.all()] {
            XCTAssertFalse(list.contains { $0 === stranger || $0 === strip })
        }
        // With the Rooms interface off the sweeps are the everyday ones: all of the app's but macOS's own.
        let everyday = RoomsWindows.toBringBack(rooms: false)
        XCTAssertTrue(everyday.contains { $0 === stranger })
        XCTAssertFalse(everyday.contains { $0 === strip })
    }

    // MARK: Presses and the share

    func testNoWindowThatShowsNothingToPressTakesPresses() {
        for kind in RoomWindowKind.allCases where kind.rules.presses == .through {
            let window = RoomsWindows.window(kind, contentRect: CGRect(x: 0, y: 0, width: 80, height: 60),
                                             styleMask: .borderless)
            XCTAssertTrue(window.ignoresMouseEvents, "\(kind)")
        }
    }

    func testOnlyAWindowWithAPillMayBeShared() {
        for (number, kind) in RoomWindowKind.allCases.enumerated() {
            let window = up(at: away)
            window.number = 900_000 + number
            RoomsWindows.add(window, kind)
            XCTAssertEqual(RoomsWindows.mayShare(number: window.number), kind == .sharedPanel, "\(kind)")
            withExtendedLifetime(window) {}
        }
        XCTAssertFalse(RoomsWindows.mayShare(number: 899_999))
    }

    // MARK: House rules

    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    private static let register = ["App/Layout/RoomsWindows.swift"]

    /// Rooms, and what Rooms runs of App/Layout.
    private func sources() throws -> [(path: String, lines: [String])] {
        var paths = ["App/UI/RoomsIslandView.swift", "App/UI/RoomsIslandRules.swift", "App/UI/NotchStatusController+Rooms.swift",
                     "App/UI/RoomsStatusCard.swift", "App/UI/RoomsStatusCardPanel.swift"]
        for folder in ["App/UI/Rooms", "App/Layout"] {
            let found = FileManager.default.enumerator(atPath: Self.root.appendingPathComponent(folder).path)
            while let file = found?.nextObject() as? String {
                if file.hasSuffix(".swift") { paths.append("\(folder)/\(file)") }
            }
        }
        XCTAssertGreaterThan(paths.count, 200)
        return try paths.filter { !Self.register.contains($0) }.map { path in
            let text = try String(contentsOf: Self.root.appendingPathComponent(path), encoding: .utf8)
            return (path, text.components(separatedBy: "\n").map { $0.components(separatedBy: "//")[0] })
        }
    }

    private func found(_ pattern: String, unless allowed: String? = nil) throws -> [String] {
        try sources().flatMap { path, lines in
            lines.enumerated().compactMap { number, line in
                guard line.range(of: pattern, options: .regularExpression) != nil,
                      allowed.map({ line.range(of: $0, options: .regularExpression) == nil }) ?? true else { return nil }
                return "\(path):\(number + 1)"
            }
        }
    }

    func testHouseRuleAWindowIsMadeOnlyByTheRegister() throws {
        XCTAssertEqual(try found(#"\bNS(Window|Panel)(\.init)?\("#), [], "make it with RoomsWindows and a kind")
        // A subclass is made with AppKit's initialiser too.
        XCTAssertEqual(try found(#"contentRect:|contentViewController:"#, unless: #"RoomsWindows\.|init\(contentRect"#), [],
                       "make it with RoomsWindows.make and a kind")
    }

    func testHouseRuleTheWindowListIsReadOnlyByTheRegister() throws {
        XCTAssertEqual(try found(#"(NSApp|NSApplication\.shared)[?!]?\.(windows|orderedWindows)\b"#), [],
                       "ask RoomsWindows: what is not in it is macOS's")
    }

    func testHouseRuleTheShareIsGivenAWindowOnlyWhereItIsChecked() throws {
        let adds = try found(#"ShareVisibleWindows\.add\("#)
        XCTAssertEqual(adds.filter { !$0.hasPrefix("App/UI/Rooms/Live/RoomFrost.swift") }, [])
    }
}

/// Day 30: a screen of yours is an ordinary window, and the audience screen is not.
@MainActor final class RoomMineWindowTests: XCTestCase {
    private let laptop = CGRect(x: 0, y: 0, width: 1440, height: 870)
    private let room = CGRect(x: 1440, y: 0, width: 1920, height: 1055)
    private var free: [String: CGRect] { ["laptop": laptop, "room": room] }

    private func opening(_ kept: RoomMineWindowRules.Kept?, _ free: [String: CGRect]) -> CGRect? {
        RoomMineWindowRules.opening(kept, own: "room", free: free)
    }

    func testTheFirstTimeItFillsItsDisplay() {
        XCTAssertEqual(opening(nil, free), room)
        XCTAssertNil(opening(nil, ["laptop": laptop]))
    }

    func testItComesBackAtTheSamePlaceOnItsOwnDisplay() {
        let at = CGRect(x: 1500, y: 100, width: 700, height: 500)
        let kept = RoomMineWindowRules.Kept(at: RoomChatPlacement.saved(at, screen: room), full: true, on: "room")
        XCTAssertEqual(RoomMineWindowRules.Kept(stored: kept.stored), kept)
        XCTAssertEqual(opening(kept, free), at)
        let dragged = CGRect(x: 100, y: 80, width: 600, height: 400)
        let onLaptop = RoomMineWindowRules.Kept(at: RoomChatPlacement.saved(dragged, screen: laptop), on: "laptop")
        // Left on another display: the same place on its own, not that display.
        let again = opening(onLaptop, free)!
        XCTAssertTrue(room.contains(again))
        XCTAssertEqual(again, opening(onLaptop, ["room": room]))
    }

    func testOnlyYourOwnMovesAreKeptAndMacOSsArePutBack() {
        XCTAssertFalse(RoomMineWindowRules.byYou(liveResize: false, mouseDown: false))
        XCTAssertTrue(RoomMineWindowRules.byYou(liveResize: true, mouseDown: false))
        XCTAssertTrue(RoomMineWindowRules.byYou(liveResize: false, mouseDown: true))
        XCTAssertTrue(RoomMineWindowRules.byYou(liveResize: false, mouseDown: false, clicked: true))
        let onLaptop = CGRect(x: 100, y: 80, width: 600, height: 400)
        let screens = [laptop, room]
        XCTAssertEqual(RoomMineWindowRules.rescued(onLaptop, own: room, screens: screens, movedByYou: false), room)
        XCTAssertNil(RoomMineWindowRules.rescued(onLaptop, own: room, screens: screens, movedByYou: true))
        XCTAssertNil(RoomMineWindowRules.rescued(CGRect(x: 1600, y: 0, width: 800, height: 600), own: room,
                                                  screens: screens, movedByYou: false))
    }

    func testAnOpenWindowIsMovedOnlyWhenNoDisplayShowsIt() {
        let screens = [laptop, room]
        for frame in [CGRect(x: 100, y: 100, width: 500, height: 400), CGRect(x: 1600, y: 0, width: 800, height: 600)] {
            XCTAssertNil(RoomMineWindowRules.rescued(frame, own: room, screens: screens))
        }
        XCTAssertEqual(RoomMineWindowRules.rescued(CGRect(x: 4000, y: 0, width: 500, height: 400), own: room, screens: screens), room)
    }

    func testClosedStaysClosedUntilOpenedReplugOrTheRoomAgain() {
        var shut = RoomMineShut()
        let known = [DisplayKnown(id: "room", name: "Room", show: .mine([.chat], own: nil), isHere: true, role: "mine")]
        XCTAssertEqual(shut.windows(known), ["mine": true])
        shut.shut("room")
        shut.plugged { _ in true }
        XCTAssertTrue(shut.isShut("room"), "no update or display change brings it back")
        XCTAssertEqual(shut.windows(known), ["mine": false])
        shut.open("room")
        XCTAssertFalse(shut.isShut("room"))
        shut.shut("room")
        shut.plugged { $0 != "room" }
        XCTAssertFalse(shut.isShut("room"), "plugged in again, it opens")
        shut.shut("room")
        shut.roomGone()
        XCTAssertFalse(shut.isShut("room"))
    }

    func testAScreenOfYoursIsAnOrdinaryWindowAndTheAudienceScreenIsNot() {
        let mine = RoomWindowKind.myScreen.rules
        XCTAssertEqual(mine.level.value, .normal)
        XCTAssertEqual(mine.spaces.value?.contains(.fullScreenPrimary), true)
        XCTAssertEqual(RoomWindowKind.audienceCopy.rules.presses, .through, "the audience\u{2019}s takes no press")
        XCTAssertEqual(RoomWindowKind.audienceCopy.rules.placed, .itsDisplay)
        XCTAssertEqual(RoomWindowKind.audience.rules.placed, .itsDisplay)
    }

    func testAScreenTooSmallIsDrawnSmaller() {
        let all: [SecondPiece] = [.everyone, .chat, .list, .questions]
        XCTAssertEqual(SecondDisplayLayout.fit(all, in: CGSize(width: 1920, height: 1080)), 1)
        for size in [CGSize(width: 480, height: 320), CGSize(width: 1600, height: 320), CGSize(width: 480, height: 1000)] {
            let scale = SecondDisplayLayout.fit(all, in: size)
            XCTAssertLessThan(scale, 1)
            let laid = SecondDisplayLayout.arrange(all, in: CGSize(width: size.width / scale, height: size.height / scale))
            for (piece, place) in laid.places {
                XCTAssertGreaterThanOrEqual(place.width, SecondDisplayLayout.smallest[piece]!.width - 1, "\(size) \(piece)")
                XCTAssertGreaterThanOrEqual(place.height, SecondDisplayLayout.smallest[piece]!.height - 1, "\(size) \(piece)")
            }
        }
    }
}
