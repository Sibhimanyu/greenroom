import XCTest

/// Night 1, part 2: the bar while you share. Made-up displays and events only.
final class RoomBarTests: XCTestCase {
    private let bar = CGSize(width: 680, height: 80)

    private func screen(_ id: UInt32, x: CGFloat, width: CGFloat = 1440, height: CGFloat = 900) -> RoomBarScreen {
        let frame = CGRect(x: x, y: 0, width: width, height: height)
        return RoomBarScreen(id: id, frame: frame, visible: frame)
    }

    private func settle(at: CGPoint?, screens: [RoomBarScreen], roomOn: UInt32 = 1, used: Set<UInt32> = [],
                        places: [UInt32: CGPoint] = [:]) -> (display: UInt32, point: CGPoint)? {
        RoomBarPlacement.settle(at: at, screens: screens, roomOn: roomOn, laptop: 1, used: used, places: places, bar: bar)
    }

    func testNeverOnAScreenInUse() {
        let all = [screen(1, x: 0), screen(2, x: 1440), screen(3, x: 2880)]
        for used in [Set<UInt32>([2]), [3], [2, 3], [1], [1, 2]] {
            for room in [UInt32(1), 2, 3] {
                XCTAssertFalse(used.contains(settle(at: nil, screens: all, roomOn: room, used: used)!.display))
                for x: CGFloat in [700, 2100, 3600] {
                    let at = CGPoint(x: x, y: 100)
                    XCTAssertFalse(used.contains(settle(at: at, screens: all, roomOn: room, used: used)!.display))
                }
            }
        }
    }

    func testADragOntoAUsedScreenGoesBackToTheLaptopsOwnPlace() {
        let all = [screen(1, x: 0), screen(2, x: 1440)]
        let got = settle(at: CGPoint(x: 2100, y: 300), screens: all, used: [2], places: [1: CGPoint(x: 0.5, y: 0.5)])!
        XCTAssertEqual(got.display, 1)
        XCTAssertEqual(got.point, CGPoint(x: 720, y: 450))
    }

    func testStaysWhereItIsAndOnTheScreen() {
        let all = [screen(1, x: 0), screen(2, x: 1440)]
        let free = settle(at: CGPoint(x: 2100, y: 300), screens: all)!
        XCTAssertEqual(free.display, 2)
        XCTAssertEqual(free.point, CGPoint(x: 2100, y: 300))
        // A smaller resolution: pulled back inside.
        let small = settle(at: CGPoint(x: 1100, y: 700), screens: [screen(1, x: 0, width: 1280, height: 720)])!
        XCTAssertEqual(small.point, CGPoint(x: 940, y: 640))
        // Unplugged: the laptop, at the place kept for it.
        let gone = settle(at: CGPoint(x: 2100, y: 300), screens: [screen(1, x: 0)], roomOn: 2)!
        XCTAssertEqual(gone.display, 1)
        XCTAssertEqual(gone.point, CGPoint(x: 720, y: RoomBarPlacement.margin))
    }

    func testFoldingIsNotStartedAgainAndEndingMidFoldLeavesNoBar() {
        var fold = RoomBarFold()
        let first = fold.fold()!
        XCTAssertNil(fold.fold())
        let back = fold.unfold()!
        XCTAssertFalse(fold.finish(first))
        XCTAssertNil(fold.unfold())
        XCTAssertTrue(fold.finish(back))
        XCTAssertEqual(fold.state, .room)
    }

    func testFoldingAgainWhileGrowingBack() {
        var fold = RoomBarFold()
        XCTAssertTrue(fold.finish(fold.fold()!))
        XCTAssertNil(fold.fold())
        let back = fold.unfold()!
        let again = fold.fold()!
        XCTAssertFalse(fold.finish(back))
        XCTAssertTrue(fold.finish(again))
        XCTAssertEqual(fold.state, .bar)
    }

    private func facts(live: Bool = false, asleep: Bool = false, lost: Bool = false) -> RoomShareWatch.Facts {
        RoomShareWatch.Facts(asked: true, live: live, asleep: asleep, permissionLost: lost)
    }

    func testAShareThatNeverStartsLeavesTheRoom() {
        var w = RoomShareWatch()
        XCTAssertEqual(w.follow(facts(), at: 0), .starting)
        XCTAssertEqual(w.follow(facts(), at: 7), .starting)
        XCTAssertEqual(w.follow(facts(), at: 8), .ended(RoomShareWatch.failedWords))
        XCTAssertEqual(w.follow(RoomShareWatch.Facts(), at: 9), .off)
        XCTAssertEqual(w.follow(facts(), at: 100), .starting)
    }

    func testAShortLossIsWaitedOutAndALongOneEndsIt() {
        var w = RoomShareWatch()
        XCTAssertEqual(w.follow(facts(live: true), at: 1), .live)
        XCTAssertEqual(w.follow(facts(), at: 2), .live)
        XCTAssertEqual(w.follow(facts(live: true), at: 5), .live)
        XCTAssertEqual(w.follow(facts(), at: 20), .live)
        XCTAssertEqual(w.follow(facts(), at: 28), .ended(RoomSharing.lostWords))
    }

    func testAsleepIsNotALoss() {
        var w = RoomShareWatch()
        XCTAssertEqual(w.follow(facts(live: true), at: 0), .live)
        XCTAssertEqual(w.follow(facts(), at: 1), .live)
        XCTAssertEqual(w.follow(facts(asleep: true), at: 600), .live)
        XCTAssertEqual(w.follow(facts(), at: 601), .live)
    }

    func testPermissionEndsTheShare() {
        var w = RoomShareWatch()
        XCTAssertEqual(w.follow(facts(live: true, lost: true), at: 0), .ended(RoomShareWatch.permissionWords))
    }

    func testOnlyTheCallRefusingSaysSoWithStopSharing() {
        var m = RoomModel(room: SavedRoom(name: "Room"))
        RoomShareWatch.sayRefused(&m)
        XCTAssertEqual(m.problem?.text, "Participants can\u{2019}t see your screen.")
        XCTAssertEqual(m.problem?.button, "Stop sharing")
        XCTAssertEqual(RoomBarCard.current(m, seenQuestions: []),
                       .problem("Participants can\u{2019}t see your screen.", button: "Stop sharing"))
        m.problem = nil
        m.recording = RoomTake(seconds: 5)
        RoomShareWatch.sayRefused(&m)
        XCTAssertEqual(m.problem?.text, "Participants can\u{2019}t see your screen. It is still in your recording.")
        // Another problem already said stays.
        m.problem = RoomProblem(kind: .offline, text: "Offline", button: "OK")
        RoomShareWatch.sayRefused(&m)
        XCTAssertEqual(m.problem?.kind, .offline)
    }

    func testTheRoomWindowLeavesAScreenInUse() {
        let all = [screen(1, x: 0), screen(2, x: 1440), screen(3, x: 2880)]
        let onTV = CGRect(x: 1600, y: 100, width: 1000, height: 700)
        func keep(_ window: CGRect, _ screens: [RoomBarScreen], used: Set<UInt32>,
                  dragging: Bool = false) -> RoomWindowKeep {
            RoomWindowKeep.decide(window: window, screens: screens, used: used, laptop: 1, dragging: dragging)
        }
        XCTAssertEqual(keep(onTV, all, used: [3]), .asItIs)
        XCTAssertEqual(keep(onTV, all, used: [2], dragging: true), .waits)
        XCTAssertEqual(keep(onTV, all, used: [2]), .move(CGRect(x: 220, y: 100, width: 1000, height: 700)))
        // The lid shut: another free screen, else in front.
        let shut = Array(all.dropFirst())
        XCTAssertEqual(keep(onTV, shut, used: [2]), .move(CGRect(x: 3100, y: 100, width: 1000, height: 700)))
        XCTAssertEqual(keep(onTV, shut, used: [2, 3]), .inFront)
        // A big window shrinks to fit the smaller screen.
        let small = [screen(1, x: 0, width: 1280, height: 720), screen(2, x: 1280, width: 1920, height: 1080)]
        XCTAssertEqual(keep(CGRect(x: 1280, y: 0, width: 1920, height: 1080), small, used: [2]),
                       .move(CGRect(x: 0, y: 0, width: 1280, height: 720)))
    }

    /// A look every half second draws the bar once, until something it shows changes.
    func testTheBarIsDrawnOnlyWhenWhatItShowsChanges() {
        var redraw = RoomBarRedraw()
        var model = RoomModel(room: SavedRoom(name: "Room"))
        for _ in 0..<10 { _ = redraw.needed(model, opensDown: false, height: 600) }
        XCTAssertEqual(redraw.count, 1)
        model.problem = RoomProblem(kind: .offline, text: "No internet.", button: "OK")
        for _ in 0..<10 { _ = redraw.needed(model, opensDown: false, height: 600) }
        XCTAssertEqual(redraw.count, 2)
        // Moved to where the cards open the other way, or there is less room for them.
        XCTAssertTrue(redraw.needed(model, opensDown: true, height: 600))
        XCTAssertTrue(redraw.needed(model, opensDown: true, height: 400))
        XCTAssertFalse(redraw.needed(model, opensDown: true, height: 400))
        // Gone and shown again.
        redraw.forget()
        XCTAssertTrue(redraw.needed(model, opensDown: true, height: 400))
        XCTAssertEqual(redraw.count, 5)
    }

    func testWithEveryScreenInUseTheAudienceKeepsItsPicture() {
        let a = ScreenSeen(identity: ScreenIdentity(uuid: "a")), b = ScreenSeen(identity: ScreenIdentity(uuid: "b"))
        var s = RoomScreens()
        s.handle(.open([]))
        let laptop = ScreenSeen(identity: ScreenIdentity(uuid: "lap"))
        s.handle(.world(ScreenWorld(screens: [laptop, a, b], roomScreen: "lap"), at: 0))
        s.handle(.show("a", .audience(layout: "room")))
        s.handle(.show("b", .mine([.chat], own: nil)))
        // The lid shuts and macOS moves the window onto one of them.
        let room = RoomScreenFeed.roomScreen(window: "a", bar: nil, last: "lap", builtIn: nil, present: ["a", "b"],
                                             used: ["a", "b"])
        s.handle(.world(ScreenWorld(screens: [a, b], roomScreen: room), at: 1))
        // Both pictures stay where they were put.
        XCTAssertEqual(room, "")
        XCTAssertEqual(s.on, "a")
        XCTAssertEqual(s.peopleOn, "b")
        // The window comes to the people screen, never stays on the audience's; so does the bar.
        let audience = screen(2, x: 0), people = screen(3, x: 1440)
        let onAudience = CGRect(x: 100, y: 100, width: 1000, height: 700)
        XCTAssertEqual(RoomWindowKeep.decide(window: onAudience, screens: [audience, people], used: [2, 3],
                                             laptop: nil, dragging: false, people: 3),
                       .move(CGRect(x: 1660, y: 100, width: 1000, height: 700)))
        XCTAssertEqual(RoomWindowKeep.decide(window: onAudience.offsetBy(dx: 1440, dy: 0), screens: [audience, people],
                                             used: [2, 3], laptop: nil, dragging: false, people: 3), .inFront)
        XCTAssertEqual(RoomBarPlacement.settle(at: nil, screens: [audience, people], roomOn: 2, laptop: nil,
                                               used: [2, 3], places: [:], bar: bar, people: 3)?.display, 3)
    }

    func testARoomDraggedOntoAUsedScreenKeepsItOn() {
        func room(_ window: String?, used: [String], present: [String] = ["lap", "tv"]) -> String {
            RoomScreenFeed.roomScreen(window: window, bar: nil, last: "lap", builtIn: "lap", present: present, used: used)
        }
        XCTAssertEqual(room("tv", used: ["tv"]), "lap")
        XCTAssertEqual(room("tv", used: []), "tv")
        // The only screen left is the room's, whatever it was used for.
        XCTAssertEqual(room("tv", used: ["tv"], present: ["tv"]), "tv")

        var s = RoomScreens()
        s.handle(.open([]))
        let laptop = ScreenSeen(identity: ScreenIdentity(uuid: "lap"))
        let tv = ScreenSeen(identity: ScreenIdentity(uuid: "tv"))
        s.handle(.world(ScreenWorld(screens: [laptop, tv], roomScreen: "lap"), at: 0))
        s.handle(.show("tv", .audience(layout: "room")))
        s.handle(.world(ScreenWorld(screens: [laptop, tv], roomScreen: room("tv", used: ["tv"])), at: 1))
        XCTAssertEqual(s.on, "tv")
    }

    func testUnpluggedOnlyWhenTheDisplayIsGone() {
        XCTAssertTrue(RoomScreenFeed.unplugged(was: "tv", on: nil, present: ["lap"], mirrored: false))
        XCTAssertFalse(RoomScreenFeed.unplugged(was: "tv", on: nil, present: ["lap", "tv"], mirrored: false))
        XCTAssertFalse(RoomScreenFeed.unplugged(was: "tv", on: nil, present: ["lap"], mirrored: true))
        XCTAssertFalse(RoomScreenFeed.unplugged(was: nil, on: nil, present: ["lap"], mirrored: false))
    }

    func testWindowsFrostOnlyWhileYouShare() {
        var sharing = RoomSharing()
        XCTAssertFalse(sharing.sharesScreen)
        _ = sharing.follow(sharing: true, roomOpen: true)
        XCTAssertTrue(sharing.sharesScreen, "folded")
        sharing.openRoom()
        XCTAssertTrue(sharing.sharesScreen, "the room beside the bar")
        _ = sharing.follow(sharing: false, roomOpen: true)
        XCTAssertFalse(sharing.sharesScreen)
    }

    func testPressingTheChosenToolPausesButNotOnTheWhiteboard() {
        XCTAssertNil(RoomDrawing.press(.pen, chosen: .pen, onBoard: false))
        XCTAssertEqual(RoomDrawing.press(.pen, chosen: .pen, onBoard: true), .pen)
        XCTAssertEqual(RoomDrawing.press(.laser, chosen: .pen, onBoard: false), .laser)
        XCTAssertEqual(RoomDrawing.press(.pen, chosen: nil, onBoard: false), .pen, "after a pause")
    }

    func testDrawingFoldsTheRoomAndEndsWhenItIsWantedBack() {
        var sharing = RoomSharing()
        _ = sharing.follow(sharing: true, roomOpen: true)
        sharing.openRoom()
        XCTAssertFalse(sharing.followDrawing(true, needsRoom: false), "started from the room beside")
        XCTAssertEqual(sharing.stand, .bar)
        XCTAssertFalse(sharing.followDrawing(true, needsRoom: false))
        sharing.openRoom()
        XCTAssertTrue(sharing.followDrawing(true, needsRoom: false), "the room is wanted: the canvas goes")
        XCTAssertFalse(sharing.followDrawing(false, needsRoom: false))
    }

    // MARK: The small G

    private let pill = CGSize(width: 760, height: 80)
    private let desk = CGRect(x: 0, y: 0, width: 1440, height: 900)

    private let start = CGPoint(x: 720, y: 24)

    private func collapse(_ size: inout RoomBarSize, pointer: CGPoint? = nil, saved: CGPoint? = nil,
                          from bar: CGPoint? = nil) -> CGPoint {
        let bar = bar ?? start
        return size.collapse(at: bar, button: RoomBarSize.underButton(pointer: pointer, bar: bar, pill: pill),
                             saved: saved, screen: desk)
    }

    func testTheGLandsUnderThePointerAndTheBarOpensBackWhereItWas() {
        var size = RoomBarSize()
        size.putUp(on: 1, kept: RoomBarPlaces())
        XCTAssertEqual(size.look(drawing: false), .full)
        let button = CGPoint(x: 1070, y: 70)
        let g = collapse(&size, pointer: button)
        XCTAssertEqual(CGPoint(x: g.x, y: g.y + 8 + RoomBarSize.box.height / 2), button, "the G's middle")
        XCTAssertEqual(size.look(drawing: false), .small)
        XCTAssertEqual(size.footprint(pill: pill), RoomBarSize.box)
        XCTAssertEqual(size.expand(at: g, screen: desk, pill: pill), start)
        XCTAssertEqual(size.look(drawing: false), .full)
        XCTAssertEqual(collapse(&size), CGPoint(x: 1060, y: 24), "by the keyboard: the bar's right end")
    }

    func testASavedPlaceWinsAndADraggedGTakesTheBarWithIt() {
        var size = RoomBarSize()
        let corner = CGPoint(x: 1400, y: 800)
        XCTAssertEqual(collapse(&size, pointer: CGPoint(x: 1070, y: 70), saved: corner), corner)
        XCTAssertEqual(size.expand(at: corner, screen: desk, pill: pill), start)
        _ = collapse(&size)
        size.dragged()
        XCTAssertEqual(size.expand(at: corner, screen: desk, pill: pill), CGPoint(x: 1060, y: 800),
                       "all of the bar is on the screen")
    }

    func testDrawingGoesSmallAndComesBackDrawing() {
        var size = RoomBarSize()
        XCTAssertEqual(size.look(drawing: true), .drawing)
        let g = collapse(&size)
        XCTAssertEqual(size.look(drawing: true), .small)
        _ = size.expand(at: g, screen: desk, pill: pill)
        XCTAssertEqual(size.look(drawing: true), .drawing)
    }

    func testEachDisplayRemembersItsPlaceAndWhetherItWasSmall() {
        var kept = RoomBarPlaces(stored: ["1": [0.5, 0.1], "2": [0.25, 0.5, 1], "x": [1, 1]])
        XCTAssertEqual(kept.points.count, 2)
        XCTAssertEqual(kept.small, [2], "a place saved before there was a G is a full bar")
        kept.keep(2, small: false, at: CGPoint(x: 0.9, y: 0.9), moved: false)
        XCTAssertEqual(kept.points[2], CGPoint(x: 0.25, y: 0.5), "opening it does not move its place")
        kept.keep(1, small: true, at: CGPoint(x: 0.9, y: 0.9), moved: true)
        kept.keep(3, small: true, at: CGPoint(x: 0.5, y: 0.5), moved: false)
        XCTAssertEqual(RoomBarPlaces(stored: kept.stored), kept)
        XCTAssertEqual(kept.points[1], CGPoint(x: 0.9, y: 0.9))
        XCTAssertEqual(kept.small, [1, 3])
        kept.keep(1, g: CGPoint(x: 0.1, y: 0.2))
        XCTAssertEqual(kept.points[1], CGPoint(x: 0.9, y: 0.9), "the bar's place stays")
        XCTAssertEqual(RoomBarPlaces(stored: kept.stored).g, [1: CGPoint(x: 0.1, y: 0.2)])
    }

    func testSharingEndingWhileSmallBringsTheRoomBackAndTheNextShareIsSmall() {
        var sharing = RoomSharing()
        _ = sharing.follow(sharing: true, roomOpen: true)
        var size = RoomBarSize(), kept = RoomBarPlaces()
        size.putUp(on: 1, kept: kept)
        let at = collapse(&size)
        kept.keep(1, small: size.isSmall, at: at, moved: false)
        sharing.youStopped()
        _ = sharing.follow(sharing: false, roomOpen: true)
        XCTAssertEqual(sharing.stand, .room)
        size.gone()
        size.putUp(on: 1, kept: kept)
        XCTAssertTrue(size.isSmall)
        // Moving to a display that never had it small does not grow it.
        size.putUp(on: 2, kept: kept)
        XCTAssertTrue(size.isSmall)
        size.gone()
        size.putUp(on: 2, kept: kept)
        XCTAssertFalse(size.isSmall)
    }

    // MARK: The slim bar (day 22)

    func testTheSlimMeasures() {
        XCTAssertEqual(RoomSlimBar.height, 48)
        XCTAssertEqual(RoomSlimBar.main, 34)
        XCTAssertGreaterThanOrEqual(RoomSlimBar.button, 32)
        XCTAssertGreaterThanOrEqual(RoomSlimBar.arrow, 32)
        XCTAssertEqual(RoomSlimBar.footprint(600), CGSize(width: 616, height: 64))
    }

    func testTheBarGoesToEveryEdgeAndCornerOverTheDockOfEitherDisplay() {
        let laptop = RoomBarScreen(id: 1, frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                                   visible: CGRect(x: 0, y: 70, width: 1440, height: 806), notch: 32)
        let beside = RoomBarScreen(id: 2, frame: CGRect(x: 1440, y: 0, width: 1920, height: 1080),
                                   visible: CGRect(x: 1440, y: 0, width: 1920, height: 1055))
        let bar = RoomSlimBar.footprint(600)
        func settled(_ at: CGPoint) -> CGPoint? {
            RoomBarPlacement.settle(at: at, screens: [laptop, beside], roomOn: 1, laptop: 1, used: [], places: [:],
                                    bar: bar)?.point
        }
        // Bottom corners, over the Dock: it stays.
        for point in [CGPoint(x: 308, y: 0), CGPoint(x: 1132, y: 0), CGPoint(x: 1748, y: 0),
                      CGPoint(x: 3052, y: 1016), CGPoint(x: 308, y: 804)] {
            XCTAssertEqual(settled(point), point)
        }
        // Past an edge it comes back only as far as it must; under the camera housing it comes down.
        XCTAssertEqual(settled(CGPoint(x: 100, y: -20)), CGPoint(x: 308, y: 0))
        XCTAssertEqual(settled(CGPoint(x: 700, y: 890)), CGPoint(x: 700, y: 804))
        XCTAssertEqual(settled(CGPoint(x: 3300, y: 500)), CGPoint(x: 3052, y: 500))
        // With nothing kept it still starts above the Dock.
        XCTAssertEqual(RoomBarPlacement.settle(at: nil, screens: [laptop], roomOn: 1, laptop: 1, used: [], places: [:],
                                               bar: bar)?.point, CGPoint(x: 720, y: 94))
        // A place kept by a corner is found again.
        let corner = CGPoint(x: 308, y: 0)
        XCTAssertEqual(RoomBarPlacement.point(saved: RoomBarPlacement.saved(corner, screen: laptop.visible),
                                              screen: laptop.visible, bar: bar, reach: laptop.reach), corner)
    }

    func testTheSlimBarAndTheGShareOneMiddle() {
        let slim = CGSize(width: 600, height: RoomSlimBar.height)
        var size = RoomBarSize()
        let bar = CGPoint(x: 700, y: 200)
        let button = RoomBarSize.underButton(pointer: nil, bar: bar, pill: slim)
        let g = size.collapse(at: bar, button: button, saved: nil, screen: desk)
        XCTAssertEqual(g.y + 8 + RoomBarSize.box.height / 2, bar.y + 8 + slim.height / 2)
        size.dragged()
        let to = size.expand(at: CGPoint(x: g.x, y: 400), screen: desk, pill: slim)
        XCTAssertEqual(to.y + 8 + slim.height / 2, 400 + 8 + RoomBarSize.box.height / 2)
    }

    func testACardMovesOnlyAsFarAsItTakesToStayOnTheScreen() {
        func shift(_ card: CGFloat, _ leading: CGFloat, _ trailing: CGFloat) -> CGFloat {
            RoomSlimBar.shift(card: card, window: 920, leading: leading, trailing: trailing)
        }
        XCTAssertEqual(shift(420, 0, 0), 0)
        XCTAssertEqual(shift(420, 152, 0), 0, "it was on the screen already")
        XCTAssertEqual(shift(420, 300, 0), 58)
        XCTAssertEqual(shift(420, 0, 300), -58)
    }

    func testADragIsNeverAPress() {
        var grip = RoomBarGrip()
        grip.down(at: CGPoint(x: 100, y: 100), window: CGPoint(x: 40, y: 20))
        XCTAssertNil(grip.move(to: CGPoint(x: 102, y: 101)), "a hand that shakes")
        XCTAssertTrue(grip.up())
        grip.down(at: CGPoint(x: 100, y: 100), window: CGPoint(x: 40, y: 20))
        XCTAssertEqual(grip.move(to: CGPoint(x: 130, y: 90)), CGPoint(x: 70, y: 10))
        XCTAssertEqual(grip.move(to: CGPoint(x: 100, y: 100)), CGPoint(x: 40, y: 20), "and back again")
        XCTAssertFalse(grip.up())
        XCTAssertFalse(grip.up(), "no press without a press")
    }

    @MainActor func testTheGStillSaysWhatMatters() throws {
        var m = try XCTUnwrap(SampleRoomStore(state: "displays-you-share-your-screen").current)
        m.recording = RoomTake(seconds: 312)
        m.knocks = [RoomKnock(id: "a", name: "A", detail: ""), RoomKnock(id: "b", name: "B", detail: "")]
        m.micOn = true
        m.problem = nil
        XCTAssertEqual(RoomBarG(m).time, "5:12")
        XCTAssertTrue(RoomBarG(m).recording)
        XCTAssertEqual(RoomBarG(m).waiting, 2)
        XCTAssertFalse(RoomBarG(m).muted)
        XCTAssertEqual(RoomBarG(m).spoken, "Greenroom Rooms, recording 5 minutes, 2 people waiting. Open the toolbar")
        m.recording?.paused = true
        m.micOn = false
        m.knocks = []
        m.problem = RoomProblem(kind: .batteryLow, text: "Battery.", button: "OK")
        XCTAssertEqual(RoomBarG(m).time, "Paused")
        XCTAssertTrue(RoomBarG(m).muted)
        XCTAssertTrue(RoomBarG(m).needsYou)
        XCTAssertEqual(RoomBarG(m).spoken,
                       "Greenroom Rooms, recording paused, microphone off, something needs you. Open the toolbar")
        m.problem = nil
        m.chatPanel.unread = 2
        XCTAssertTrue(RoomBarG(m).newMessage)
        XCTAssertTrue(RoomBarG(m).spoken.contains(", New message"))
        m.chatPanel.unread = 0
        XCTAssertFalse(RoomBarG(m).newMessage)
    }
}

/// Day 10: People, Chat and Questions on the toolbar.
final class RoomToolbarTests: XCTestCase {
    private func person(_ id: String, you: Bool = false, mine: Bool = false) -> RoomPerson {
        var p = RoomPerson(id: id, name: id, tint: .sage, place: "")
        p.isYou = you
        p.isYourDevice = mine
        p.isRemote = !you && !mine
        return p
    }

    private func model() -> RoomModel {
        var m = RoomModel(room: SampleData.newRoom())
        m.people = [person("you", you: true)]
        return m
    }

    private func line(_ id: String, onScreen: Bool = false) -> RoomQuestionLine {
        RoomQuestionLine(id: id, text: id, asker: "Ravi", votes: 1, isOnScreen: onScreen)
    }

    func testTheCounts() {
        var m = model()
        XCTAssertEqual(RoomPillButton.allCases.map { m.pillCount($0) }, [0, 0, 0, 0])
        m.people += [person("phone", mine: true), person("maya"), person("omar")]
        m.chatPanel.unread = 3
        m.questions = [line("a", onScreen: true), line("b"), line("c")]
        XCTAssertEqual(m.pillCount(.people), 2, "you and your own phone are not counted")
        XCTAssertEqual(m.pillCount(.chat), 3)
        XCTAssertEqual(m.pillCount(.questions), 0, "off")
        m.room.questionsOn = true
        XCTAssertEqual(m.pillCount(.questions), 2, "the one on the picture is not waiting")
        XCTAssertEqual(m.pillSpoken(.chat, open: true), "Chat, 3 unread, open")
    }

    func testPeopleAndChatAreThereAloneAndAPressOpensAndCloses() {
        var m = model()
        XCTAssertEqual(m.tabs, [.people, .chat])
        for tab in [RoomTab.people, .chat, .questions] {
            XCTAssertFalse(m.panelShows(tab))
            m.tab = tab
            m.cardOpen = true
            XCTAssertTrue(m.panelShows(tab), "\(tab)")
            XCTAssertEqual(m.card, tab == .questions ? .questions : .people)
            XCTAssertEqual(RoomTab.allCases.filter { m.panelShows($0) }, [tab])
            m.cardOpen = false
        }
        XCTAssertFalse(m.room.questionsOn, "opening the panel turns nothing on")
    }

    func testTheSampleStoreOpensAndCloses() async {
        await MainActor.run {
            let store = SampleRoomStore(state: "room-on-your-own")
            store.actions.chooseTab(.questions)
            XCTAssertTrue(store.current?.panelShows(.questions) == true)
            XCTAssertFalse(store.current?.room.questionsOn == true)
            store.actions.closeCard()
            XCTAssertNil(store.current?.card)
            store.actions.chatPopOut()
            XCTAssertTrue(store.current?.chatPanel.isOut == true)
        }
    }

    func testMoreIsShortAndTakesWhatThePillFolds() {
        // Alone with nothing on and nothing plugged in, the room's tools are still here.
        var quiet = model()
        quiet.cameraOn = false
        XCTAssertEqual(quiet.moreRows(), [.questions, .recordSeparately, .displays, .reactions, .recordings,
                                            .roomSettings, .closeRoom])
        var m = quiet
        m.room.questionsOn = true
        m.people.append(person("maya"))
        XCTAssertEqual(m.moreRows(), [.gallery, .questions, .recordSeparately, .displays, .reactions, .recordings, .roomSettings, .closeRoom])
        XCTAssertEqual(Array(m.moreRows(folded: [.questions, .people]).prefix(3)), [.people, .questionsPanel, .gallery])
        var off = m
        off.room.questionsOn = false
        XCTAssertFalse(off.moreRows(folded: [.questions]).contains(.questionsPanel), "nothing to open")
        m.cameraOn = true
        m.audience = RoomAudience()
        m.audience?.peopleDisplayID = "lg"
        XCTAssertEqual(m.moreRows(), [.gallery, .questions, .recordSeparately, .displays, .reactions, .background,
                                      .recordings, .roomSettings, .closeRoom])
    }

    func testNarrowWindowsFoldQuestionsThenPeopleAndNeverChat() {
        let levels = RoomPillRules.levels
        XCTAssertEqual(levels.map(\.folded), [[], [], [.questions], [.questions, .people], [.questions, .people, .feedback],
                                                  [.questions, .people, .feedback], [.questions, .people, .feedback]])
        XCTAssertEqual(levels.map(\.endsAsIcon), [false, false, false, false, false, false, true], "the icon only at the last")
        XCTAssertFalse(levels.contains { $0.folded.contains(.chat) })
        // The stage in the smallest window with the panel open, and Record's words at their widest usual.
        let stage = 524.0, words = 55.0
        XCTAssertGreaterThan(RoomPillRules.width(levels[0], words: words, draw: false), stage)
        XCTAssertGreaterThan(RoomPillRules.width(levels[1], words: words, draw: false), stage)
        XCTAssertLessThanOrEqual(RoomPillRules.width(levels[3], words: words, draw: false), stage, "People in More")
        XCTAssertLessThanOrEqual(RoomPillRules.width(levels[6], words: words, draw: true), stage, "sharing, End as its icon")
        XCTAssertLessThanOrEqual(RoomPillRules.width(levels[6], words: words, draw: true, feedback: true), stage, "Feedback too")
        // Panel closed, the whole pill has room at the smallest window, sharing too.
        XCTAssertLessThan(RoomPillRules.width(levels[0], words: words, draw: true), 860 - 2 * 16)
    }
}

/// Day 11: every side panel is the same panel (plans/rooms/UI-RULES.md).
final class RoomPanelTests: XCTestCase {
    private func model() -> RoomModel {
        var m = RoomModel(room: SampleData.newRoom())
        var you = RoomPerson(id: "you", name: "You", tint: .sage, place: "")
        you.isYou = true
        m.people = [you]
        return m
    }

    /// What was pressed, in order.
    private func pressed(_ press: (RoomActions) -> Void) -> [String] {
        final class Said { var all: [String] = [] }
        let said = Said()
        var a = RoomActions()
        a.chooseTab = { said.all.append("tab \($0.rawValue)") }
        a.closeCard = { said.all.append("closeCard") }
        a.chatBringBack = { said.all.append("chatBack") }
        a.recordingPanelBringBack = { said.all.append("recordingBack") }
        a.closeRecordingPanel = { said.all.append("hideRecording") }
        a.openRecordingLayout = { said.all.append("openRecording") }
        a.recordSeparately = { said.all.append("separate \($0)") }
        a.panelBringBack = { said.all.append("back \($0.rawValue)") }
        press(a)
        return said.all
    }

    func testAToolbarButtonClosesTheWindowItOpened() {
        var m = model()
        m.facesIsOut = true
        var closed = 0, opened = 0
        var a = RoomActions()
        a.faces.close = { closed += 1 }
        a.faces.show = { opened += 1 }
        a.toggleWindow(.faces, in: m)
        XCTAssertEqual([closed, opened], [1, 0])
        m.facesIsOut = false
        a.toggleWindow(.faces, in: m)
        XCTAssertEqual([closed, opened], [1, 1])
        m.chatPanel.isOut = true
        XCTAssertEqual(pressed { $0.toggleWindow(.chat, in: m) }, ["chatBack"])
    }

    func testWhichPanelsHaveAWindowOfTheirOwn() {
        XCTAssertEqual(RoomPanel.allCases.filter(\.popsOut),
                       [.people, .chat, .feedback, .questions, .recording, .audience, .reactions])
    }

    func testPutBackShowsThePanelAgainAndCloseDoesNot() {
        XCTAssertEqual(pressed { $0.putBack(.chat) }, ["chatBack", "tab chat"])
        XCTAssertEqual(pressed { $0.putBack(.questions) }, ["back questions", "tab questions"])
        XCTAssertEqual(pressed { $0.closeWindow(.chat, in: model()) }, ["chatBack"])
        var m = model()
        m.tab = .questions
        m.cardOpen = true
        XCTAssertEqual(pressed { $0.closeWindow(.questions, in: m) }, ["back questions", "closeCard"],
                       "the card that says it is out goes with it")
    }

    func testRecordOnlyThemOpensSomethingTheHostCanSee() {
        func presses(in m: RoomModel?) -> [String] {
            final class Said { var all: [String] = [] }
            let said = Said()
            var a = RoomActions()
            a.unfold = { said.all.append("unfold") }
            a.openRecordingLayout = { said.all.append("openRecording") }
            a.showRecordingLayout(in: m)
            return said.all
        }
        // From the People window over another app the room is folded: it opens, with the layout panel.
        XCTAssertEqual(presses(in: model()), ["unfold", "openRecording"])
        XCTAssertEqual(presses(in: nil), ["unfold", "openRecording"])
        var m = model()
        var view = RoomRecordingView()
        view.isOut = true
        m.separate = view
        XCTAssertEqual(presses(in: m), ["openRecording"], "its own window comes forward")
    }

    func testCloseOnRecordingKeepsTheSeparateLayout() {
        var m = model()
        m.separate = RoomRecordingView()
        XCTAssertEqual(m.card, .recordingView)
        m.separate?.isHidden = true
        XCTAssertNil(m.card)
        XCTAssertNotNil(m.separate)
        XCTAssertEqual(pressed { $0.putBack(.recording) }, ["recordingBack", "openRecording"])
        XCTAssertEqual(pressed { $0.closeWindow(.recording, in: m) }, ["hideRecording", "recordingBack"])
    }

    func testTheDoorsCardClosesAndComesBackForSomeoneNew() {
        var m = model()
        m.knocks = [RoomKnock(id: "a", name: "Sam", detail: "")]
        XCTAssertEqual(m.card, .knock)
        m.doorSeen = ["a"]
        XCTAssertNil(m.card)
        XCTAssertTrue(m.hasSomeoneAtTheDoor, "still waiting")
        m.knocks.append(RoomKnock(id: "b", name: "Omar", detail: ""))
        XCTAssertEqual(m.card, .knock)
    }

    func testTheSampleStoreClosesEveryPanel() async {
        await MainActor.run {
            let cases: [(String, (RoomActions) -> Void)] = [
                ("room-add-people", { $0.closeAdd() }), ("room-chat", { $0.closeCard() }),
                ("room-feedback", { $0.closeCard() }), ("room-hall-with-questions", { $0.closeCard() }),
                ("room-remote-people", { $0.closeDoor() }), ("after-past-sessions", { $0.closeRecordings() }),
                ("room-just-stopped", { $0.dismissSaved() }), ("room-recording-what", { $0.toggleRecordingCard() }),
                ("room-laptop-screen", { $0.closeAdd() }),
            ]
            for (state, close) in cases {
                let store = SampleRoomStore(state: state)
                XCTAssertNotNil(store.current?.card, state)
                close(store.actions)
                XCTAssertNil(store.current?.card, state)
            }
            let store = SampleRoomStore(state: "room-hall-with-questions")
            store.actions.popOut(.questions)
            XCTAssertTrue(store.current?.isOut(.questions) == true)
            store.actions.putBack(.questions)
            XCTAssertFalse(store.current?.isOut(.questions) == true)
        }
    }
}

/// Day 15.
@MainActor final class RoomTidyTests: XCTestCase {
    private func room() -> RoomModel {
        var m = RoomModel(room: SampleData.newRoom())
        var you = RoomPerson(id: "you", name: "You", tint: .sage, place: "")
        you.isYou = true
        m.people = [you]
        return m
    }

    func testMoreSaysWhereTheAudienceScreenAndTheLayoutStand() {
        var m = room()
        m.audience = RoomAudience()
        XCTAssertEqual(m.audienceLine, "Off")
        m.room.setup = RoomSetup()
        m.room.setup?.uses = RoomScreenUses(audience: true)
        XCTAssertEqual(m.audienceLine, "Ready", "set up, no screen yet")
        m.audience?.displays = [RoomAudienceDisplay(id: "lg", name: "LG TV")]
        XCTAssertEqual(m.audienceLine, "Off", "turned off, with the screen there")
        m.audience?.isOn = true
        XCTAssertEqual(m.audienceLine, "On")
        XCTAssertEqual(m.layoutLine, "Same as my view")
        m.separate = RoomRecordingView(mode: .everyone)
        XCTAssertEqual(m.layoutLine, "Gallery")
        m.separate = RoomRecordingView(mode: .screenAndSpeaker)
        XCTAssertEqual(m.layoutLine, "Screen + speaker")
        XCTAssertEqual(m.separate?.waitsForScreen, true)
        XCTAssertNil(m.offScreenLayoutWords, "it records what you see until a screen is shared")
        m.separate?.screen = true
        XCTAssertEqual(m.separate?.waitsForScreen, false)
        // Following the audience screen, whose own layout has a screen in it.
        var follows = RoomRecordingView(mode: .audience)
        XCTAssertFalse(follows.waitsForScreen, "your view")
        follows.followed = RoomOwnLayout(name: "Screen + chat", parts: [RoomLayoutPart(role: .screen, rect: UnitRect(x: 0, y: 0, w: 0.6, h: 1))])
        XCTAssertTrue(follows.waitsForScreen)
        follows.screen = true
        XCTAssertFalse(follows.waitsForScreen)
        // Its panel put away: the picture says the recording differs.
        m.separate?.isHidden = true
        XCTAssertNotNil(m.offScreenLayoutWords)
    }

    func testChoosingWhatToShowWithNoScreenSetsTheRoomUp() {
        let told = RoomAudienceRules.told
        XCTAssertEqual(told(nil, [.room], true), RoomScreenUses(audience: true))
        XCTAssertEqual(told(RoomScreenUses(second: true), [.code], true), RoomScreenUses(audience: true, second: true))
        XCTAssertNil(told(RoomScreenUses(audience: true), [.room], true), "told already")
        XCTAssertNil(told(nil, [], true), "nothing chosen")
        XCTAssertNil(told(nil, [.room], false), "with a screen there, Turn it on decides")
    }

    func testThePictureHasNoChatPillWhileTheChatButtonShows() {
        let m = room()
        XCTAssertTrue(m.showsControls)
        XCTAssertFalse(m.showsChatPill(inRoom: true))
        XCTAssertTrue(m.showsChatPill(inRoom: false), "a page with no Chat button")
    }

    func testTheFullPillFitsTheSmallestWindow() {
        // 900 wide, less the room's two edges; 60 is generous for the word Record.
        XCTAssertLessThanOrEqual(RoomPillRules.width(RoomPillRules.levels[0], words: 60, draw: true), 900 - 2 * 20)
    }
}

/// Day 16: what a room's recording keeps of the questions.
final class RoomQuestionStorageTests: XCTestCase {
    private func question(_ id: String, _ status: QuestionStatus = .new) -> AudienceQuestion {
        AudienceQuestion(id: id, text: "words " + id, name: "", votes: 0, status: status, created: "2026-12-25T10:00:00Z")
    }

    func testWaitingOnesAreLeftOutButTheOneOnScreenIsIn() {
        let all = [question("1"), question("2", .shown)]
        let room = RoomQuestionStorage.begin(all, onScreen: "2", room: true)
        XCTAssertEqual(room.seeded.map(\.id), ["2"])
        XCTAssertEqual(room.unstored, ["1"])
        let everyday = RoomQuestionStorage.begin(all, onScreen: "2", room: false)
        XCTAssertEqual(everyday.seeded.map(\.id), ["1", "2"])
        XCTAssertTrue(everyday.unstored.isEmpty)
    }

    func testAWaitingOneIsLoggedOnlyFromWhenTheRecordingShowsOrAnswersIt() {
        let old = [question("1")]
        var edited = question("1")
        edited.text = "other words"
        let edit = QuestionLogRules.events(from: old, to: [edited], by: "Host")
        XCTAssertTrue(RoomQuestionStorage.keeping(edit, unstored: ["1"]).events.isEmpty)
        for status in [QuestionStatus.shown, .answered] {
            let events = QuestionLogRules.events(from: old, to: [question("1", status)], by: "Host")
            let kept = RoomQuestionStorage.keeping(events, unstored: ["1"])
            XCTAssertEqual(kept.events, events)
            XCTAssertTrue(kept.unstored.isEmpty)
        }
        let asked = QuestionLogRules.events(from: [], to: [question("3")], by: nil)
        XCTAssertEqual(RoomQuestionStorage.keeping(asked, unstored: ["1"]).events, asked, "asked while recording")
    }
}

/// Questions open with the room (day 16, part Q2).
final class RoomQuestionsAnytimeTests: XCTestCase {
    func testARoomAsksToTakeQuestionsAnyTimeAndEveryOtherSessionSendsNothing() {
        XCTAssertTrue(QuestionsRules.openBody(room: false, asking: true).isEmpty)
        XCTAssertEqual(QuestionsRules.openBody(room: true, asking: false) as NSDictionary, ["anytime": true, "questions": false])
        XCTAssertTrue(QuestionsRules.takesAnytime(Data(#"{"open":true,"anytime":true}"#.utf8)))
        XCTAssertFalse(QuestionsRules.takesAnytime(Data(#"{"open":true,"openedAt":1}"#.utf8)))
    }

    func testTheyOpenBeforeATakeUnlessTheServiceHasSaidItCannot() {
        func opens(recording: Bool, takesAnytime: Bool?, on: Bool = true) -> Bool {
            RoomPeopleRules.opensQuestionsNow(questionsOn: on, signedIn: true, recording: recording, serviceTakesAnytime: takesAnytime)
        }
        XCTAssertTrue(opens(recording: false, takesAnytime: nil))
        XCTAssertTrue(opens(recording: false, takesAnytime: true))
        XCTAssertFalse(opens(recording: false, takesAnytime: false))
        XCTAssertTrue(opens(recording: true, takesAnytime: false))
        XCTAssertFalse(opens(recording: false, takesAnytime: true, on: false))
    }

    func testTheHelpersSnapshotSaysItOnlyForSuchARoom() throws {
        var input = CoHostRules.Input()
        let plain = try XCTUnwrap(CoHostRules.encode(CoHostRules.snapshot(input, clock: nil, nowMs: 0, thumbs: [:]), rev: 1))
        XCTAssertFalse(String(decoding: plain, as: UTF8.self).contains("questionsAnytime"))
        input.questionsAnytime = true
        let room = try XCTUnwrap(CoHostRules.encode(CoHostRules.snapshot(input, clock: nil, nowMs: 0, thumbs: [:]), rev: 1))
        XCTAssertTrue(String(decoding: room, as: UTF8.self).contains("\"questionsAnytime\":true"))
    }
}

/// Day 18: warnings on the bar, the take on other pages, and questions that closing would lose.
final class RoomLeavingTests: XCTestCase {
    private func model() -> RoomModel { RoomModel(room: SavedRoom(name: "Room")) }
    private func question(_ id: String) -> RoomQuestionLine { RoomQuestionLine(id: id, text: id, asker: "Ravi", votes: 0) }

    func testARecordingProblemComesBeforeTheDoor() {
        var m = model()
        m.knocks = [RoomKnock(id: "1", name: "Sam", detail: "Waiting")]
        m.laptopAsking = "Maya"
        for problem in [RoomProblem(kind: .recordFailed, text: "Recording stopped", button: "OK"),
                        RoomProblem(kind: .recordFailed, text: "Recording didn\u{2019}t start.", button: "Try again", second: "OK"),
                        RoomProblem(kind: .diskNearlyFull, text: RoomRecordingRules.nearlyFullWords(12),
                                    button: "Free up space", second: "Later")] {
            m.problem = problem
            XCTAssertEqual(RoomBarCard.current(m, seenQuestions: []),
                           .problem(problem.text, button: problem.button, second: problem.second))
        }
        // With nothing to press it would never leave.
        m.problem = RoomProblem(kind: .recordFailed, text: "Participants aren\u{2019}t in it", button: "")
        XCTAssertEqual(RoomBarCard.current(m, seenQuestions: []), .door(m.knocks[0]))
        m.problem = RoomProblem(kind: .offline, text: "Offline", button: "OK")
        XCTAssertEqual(RoomBarCard.current(m, seenQuestions: []), .door(m.knocks[0]))
    }

    func testANewQuestionIsNewHoweverManyHaveGone() {
        var m = model()
        m.room.questionsOn = true
        m.questions = [question("a"), question("b")]
        XCTAssertEqual(RoomBarCard.current(m, seenQuestions: []), .questions(2))
        m.questions = [question("c")]
        XCTAssertEqual(RoomBarCard.current(m, seenQuestions: ["a", "b"]), .questions(1))
        XCTAssertNil(RoomBarCard.current(m, seenQuestions: ["a", "b", "c"]))
    }

    func testPutBackOpensTheRoomFirst() {
        var did: [String] = []
        var actions = RoomActions()
        actions.unfold = { did.append("unfold") }
        actions.chooseTab = { _ in did.append("tab") }
        actions.openRecordingLayout = { did.append("recording") }
        actions.audience.openCard = { did.append("audience") }
        for (panel, then) in [(RoomPanel.people, "tab"), (.chat, "tab"), (.questions, "tab"),
                              (.recording, "recording"), (.audience, "audience")] {
            did = []
            actions.putBack(panel)
            XCTAssertEqual(did, ["unfold", then], "\(panel)")
        }
    }

    func testOneLineAtATimeTheMostImportantFirst() {
        var m = model()
        m.toast = RoomToast(text: "Screen sharing stopped.", button: "OK", passes: true)
        m.slideShowOffer = true
        m.justSaved = RoomSavedTake(seconds: 12, line: "0:12", id: "1")
        m.add = RoomAddState(panel: .choose)
        m.cableAsking = "Maya"
        m.laptopAsking = "Maya"
        let disk = RoomProblem(kind: .diskNearlyFull, text: "Disk", button: "Free up space")
        m.problem = disk
        // Answering the first brings the next: none is lost by waiting.
        var said: [RoomNotice?] = []
        for answer: (inout RoomModel) -> Void in [{ $0.problem = nil }, { $0.laptopAsking = nil }, { $0.cableAsking = nil },
                                                  { $0.justSaved = nil }, { $0.slideShowOffer = false },
                                                  { $0.toast = nil }] {
            said.append(RoomNotice.current(m))
            answer(&m)
        }
        XCTAssertEqual(said, [.problem(disk), .laptop("Maya"), .cable("Maya"), .saved, .slideShow,
                              .news(RoomToast(text: "Screen sharing stopped.", button: "OK", passes: true))])
        XCTAssertNil(RoomNotice.current(m))
    }

    func testTheBarAndTheRoomKeepOneOrder() {
        var m = model()
        m.laptopAsking = "Maya"
        m.problem = RoomProblem(kind: .offline, text: "Offline", button: "OK")
        XCTAssertEqual(RoomNotice.current(m), .laptop("Maya"))
        XCTAssertEqual(RoomBarCard.current(m, seenQuestions: []), .laptop("Maya"))
        m.laptopAsking = nil
        m.problem = RoomProblem(kind: .recordFailed, text: "Participants aren\u{2019}t in it", button: "")
        m.toast = RoomToast(text: "News", button: "OK")
        XCTAssertEqual(RoomNotice.current(m), .news(m.toast!))
        m.slideShowOffer = true
        XCTAssertEqual(RoomNotice.current(m), .slideShow)
        XCTAssertEqual(RoomBarCard.current(m, seenQuestions: []), .slideShow)
    }

    func testOnlyPassingNewsIsDroppedForWaiting() {
        let passing = RoomToast(text: "Screen sharing stopped.", button: "OK", passes: true)
        var wait = RoomNewsWait()
        XCTAssertFalse(wait.drops(passing, waits: true, at: 0))
        XCTAssertFalse(wait.drops(passing, waits: true, at: 9))
        XCTAssertFalse(wait.drops(passing, waits: false, at: 9.5), "its turn came in time")
        XCTAssertFalse(wait.drops(passing, waits: false, at: 60), "what is being read stays")
        XCTAssertFalse(wait.drops(passing, waits: true, at: 61))
        XCTAssertTrue(wait.drops(passing, waits: false, at: 72), "too late to say")
        let kept = RoomToast(text: "Your note wasn\u{2019}t saved.", button: "OK")
        XCTAssertFalse(wait.drops(kept, waits: true, at: 0))
        XCTAssertFalse(wait.drops(kept, waits: true, at: 600))
    }

    func testNewsWaitsBehindTheDoorOnTheBar() {
        var m = model()
        m.toast = RoomToast(text: "News", button: "OK")
        XCTAssertFalse(RoomNotice.newsWaits(m, onBar: false))
        m.knocks = [RoomKnock(id: "1", name: "Sam", detail: "Waiting")]
        XCTAssertFalse(RoomNotice.newsWaits(m, onBar: false))
        XCTAssertTrue(RoomNotice.newsWaits(m, onBar: true))
    }

    func testTheTakeAndItsTroubleAreOnePill() {
        var m = model()
        XCTAssertNil(m.takePill)
        m.recording = RoomTake(seconds: 12)
        XCTAssertEqual(m.takePill?.words, "Recording 0:12")
        XCTAssertNil(m.takePill?.twoLines)
        m.problem = RoomProblem(kind: .diskNearlyFull, text: RoomRecordingRules.nearlyFullWords(12), button: "Free up space")
        XCTAssertEqual(m.takePill?.words, "Recording 0:12 \u{00B7} Disk space for 12 more minutes")
        m.recording = nil
        m.problem = RoomProblem(kind: .diskNearlyFull, text: RoomRecordingRules.fullWords, button: "OK")
        XCTAssertEqual(m.takePill?.words, "Recording stopped: this Mac is full")
        XCTAssertEqual(m.takePill?.short, "Recording stopped")
        XCTAssertEqual(m.takePill?.mark, .trouble)
    }

    func testQuestionsSayTheyAreOpeningWhereTheyNeedNoRecording() {
        var m = model()
        XCTAssertEqual(m.questionsNotYetWords, "Questions open when you record.")
        m.questionsAnytime = true
        XCTAssertEqual(m.questionsNotYetWords, "Opening questions\u{2026}")
    }

    func testOnlyAQuestionAskedWithNothingRecordingGoes() {
        var kept = RoomQuestionsKept()
        kept.follow([("before", true)], recording: false)
        kept.follow([("before", true), ("during", true)], recording: true)
        XCTAssertTrue(kept.loses(["before", "during"]))
        XCTAssertFalse(kept.loses(["during"]))
        XCTAssertFalse(kept.loses([]))
        // Shown while recording, and put back: the take has it.
        kept.follow([("before", false)], recording: true)
        XCTAssertFalse(kept.loses(["before", "during"]))
    }

    func testSavedIsSaidAboveAnOpenPanel() {
        var m = model()
        m.justSaved = RoomSavedTake(seconds: 12, title: "Take", line: "0:12", id: "1")
        XCTAssertFalse(m.saysSavedAbove, "its own card says it")
        m.cardOpen = true
        XCTAssertTrue(m.saysSavedAbove)
        m.recording = RoomTake(seconds: 1)
        XCTAssertFalse(m.saysSavedAbove)
    }

    func testOtherPagesSayOnlyTheTakesProblems() {
        var m = model()
        m.problem = RoomProblem(kind: .offline, text: "Offline", button: "OK")
        XCTAssertNil(m.recordingProblem)
        m.problem = RoomProblem(kind: .diskNearlyFull, text: "Disk", button: "Free up space")
        XCTAssertEqual(m.recordingProblem, m.problem)
    }

    func testWaitingQuestionsAreSaidAndAskedAbout() {
        XCTAssertEqual(RoomSessionRules.waitingWords(0, go: true), "")
        XCTAssertEqual(RoomSessionRules.waitingWords(3, go: false), "3 questions are waiting.")
        XCTAssertEqual(RoomSessionRules.waitingWords(1, go: true),
                       "1 question is waiting. It goes when you end the room.")
        let words = RoomSessionRules.waitingWords(3, go: true)
        XCTAssertEqual(words, "3 questions are waiting. They go when you end the room.")

        let alone = RoomSessionRules.closeQuestion(recording: false, here: RoomPeopleHere(), waiting: words)
        XCTAssertEqual(alone.choices, [.end, .leave, .stay])
        XCTAssertTrue(alone.text.hasPrefix(words + " Or keep it running"))
        let both = RoomSessionRules.closeQuestion(recording: false, here: RoomPeopleHere(guests: ["Maya"]), waiting: words)
        XCTAssertTrue(both.text.hasPrefix("Maya will be disconnected. \(words) Or keep"))

        let quit = RoomSessionRules.quitQuestion(recording: false, disconnects: ["Maya"], uploading: false, waiting: words)
        XCTAssertEqual(quit.text, "Maya will be disconnected. \(words)")

        var m = model()
        m.waitingQuestions = words
        XCTAssertEqual(m.closeSheetText, "\(words) The room keeps its setup for next time.")
    }
}
