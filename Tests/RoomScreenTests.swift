import XCTest

/// The Room screen piece: codec, where it may be added, the palette's reasons,
/// where it is placed and which source feeds it.
final class RoomScreenTests: XCTestCase {
    private let room = LayoutPiece.Kind.roomScreen
    private let meeting = LayoutPiece.Kind.meeting(fillsDisplay: false, startsHidden: false)
    private let main = LayoutScreen(id: "MAIN", name: "Built-in", visibleFrame: CGRect(x: 0, y: 0, width: 1440, height: 875), isMain: true)
    private let second = LayoutScreen(id: "SECOND", name: "Audience screen", visibleFrame: CGRect(x: 1440, y: 0, width: 1920, height: 1080), isMain: false)

    private func piece(_ kind: LayoutPiece.Kind) -> LayoutPiece { LayoutPiece(kind: kind, rect: .full) }
    private func twoDisplay(second pieces: [LayoutPiece] = [], main mainPieces: [LayoutPiece] = []) -> LayoutTemplate {
        LayoutTemplate(name: "T", oneDisplay: mainPieces, twoDisplays: TwoDisplay(second: pieces))
    }

    // MARK: Codec

    func testRoundTripAndShape() throws {
        let p = piece(room)
        let data = try JSONEncoder().encode(p)
        XCTAssertEqual(try JSONDecoder().decode(LayoutPiece.self, from: data), p)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let kind = try XCTUnwrap(json["kind"] as? [String: Any])
        XCTAssertEqual(kind["type"] as? String, "roomScreen")
    }

    func testTemplateRoundTripKeepsIt() throws {
        let t = twoDisplay(second: [piece(room)])
        let back = try JSONDecoder().decode(LayoutTemplate.self, from: JSONEncoder().encode(t))
        XCTAssertEqual(back.twoDisplays?.second.first?.kind, room)
    }

    /// An older build has no such case: its decoder throws on the type and the
    /// lossy array drops just that piece. The same path drops any unknown type.
    func testUnknownTypeIsSkippedNotFatal() throws {
        let good = String(data: try JSONEncoder().encode(piece(.chat)), encoding: .utf8)!
        let json = """
        {"name":"T","oneDisplay":[{"kind":{"type":"futureThing"},"rect":{"x":0,"y":0,"w":1,"h":1}},\(good)]}
        """
        let t = try JSONDecoder().decode(LayoutTemplate.self, from: Data(json.utf8))
        XCTAssertEqual(t.oneDisplay.map(\.kind), [.chat])
    }

    func testDefaultsAndLooks() {
        XCTAssertTrue(room.isRoomScreen)
        let cells = LayoutGeometry.defaultCells(for: room)
        XCTAssertEqual(cells.cols, LayoutGeometry.divisions)
        XCTAssertEqual(cells.rows, LayoutGeometry.divisions)
        XCTAssertEqual(RoomScreenRules.title, "Audience screen")
        XCTAssertEqual(RoomScreenRules.hint, "Just the screen, full frame, for a screen in the room")
    }

    // MARK: canAdd

    func testOnlyTheSecondSlotOfATwoDisplayVersion() {
        let t = twoDisplay()
        XCTAssertTrue(t.canAdd(room, to: .second))
        XCTAssertFalse(t.canAdd(room, to: .main))
    }

    func testAtMostOnePerVersion() {
        let t = twoDisplay(second: [piece(room)])
        XCTAssertFalse(t.canAdd(room, to: .second))
    }

    func testDoesNotDisturbOtherPieces() {
        let t = twoDisplay(second: [piece(room)], main: [piece(meeting)])
        XCTAssertFalse(t.canAdd(meeting, to: .second))   // the Meeting limit still counts across the pair
        XCTAssertTrue(t.canAdd(.chat, to: .main))
    }

    // MARK: Palette

    func testPaletteReasons() {
        XCTAssertNil(RoomScreenRules.blockReason(slot: .second, existing: [], hasSecondDisplay: true))
        XCTAssertEqual(RoomScreenRules.blockReason(slot: .second, existing: [room], hasSecondDisplay: true), "Already in this workspace")
        let one = RoomScreenRules.blockReason(slot: .main, existing: [], hasSecondDisplay: false)
        XCTAssertTrue(one?.contains("second display") == true)
        XCTAssertTrue(one?.contains("extended, not mirrored") == true)
        XCTAssertNotNil(RoomScreenRules.blockReason(slot: .main, existing: [], hasSecondDisplay: false))
    }

    // R31.4: with a second display the reason is where the Room screen goes, not "add a second display".
    func testMainWithASecondDisplayTellsWhereTheRoomScreenGoes() {
        XCTAssertEqual(RoomScreenRules.blockReason(slot: .main, existing: [], hasSecondDisplay: true),
                       "The audience screen goes on another display, not the main one")
    }

    // MARK: Placement

    func testPlacedOnTheSecondDisplayOnly() {
        let t = twoDisplay(second: [piece(room)])
        let two = LayoutResolver.resolve(t, screens: [main, second], primaryHeight: 875)
        XCTAssertEqual(two.roomScreen?.screen.id, "SECOND")
        XCTAssertEqual(two.roomScreen?.frames.ns, CGRect(x: 1440, y: 0, width: 1920, height: 1080))
    }

    func testMirroredOrUnpluggedPlacesNothing() {
        // Mirrored: the OS shows one display, so the one-display version is used.
        let t = twoDisplay(second: [piece(room)])
        XCTAssertNil(LayoutResolver.resolve(t, screens: [main], primaryHeight: 875).roomScreen)
    }

    func testARoomScreenInAOneDisplayVersionNeverShows() {
        // Reached only by editing a file by hand: it would show itself.
        let t = LayoutTemplate(name: "T", oneDisplay: [piece(room)])
        XCTAssertNil(LayoutResolver.resolve(t, screens: [main, second], primaryHeight: 875).roomScreen)
    }

    // MARK: What the Projector shows (R54)

    func testThePictureIsPlaceholderWithoutAProgramAndLiveWithOne() {
        XCTAssertEqual(RoomScreenRules.picture(windowOpen: true, hidden: false, programExists: false), .placeholder)
        XCTAssertEqual(RoomScreenRules.picture(windowOpen: true, hidden: false, programExists: true), .live)
        XCTAssertEqual(RoomScreenRules.picture(windowOpen: false, hidden: false, programExists: true), .none)
        XCTAssertEqual(RoomScreenRules.picture(windowOpen: true, hidden: true, programExists: true), .none)
    }

    // R54.x: Start and Stop. The picture depends on two explicit moments only (the window placed, the program made
    // and let go), so walking the sequence never shows anything but placeholder -> live -> placeholder.
    func testStartAndStopNeverFlash() {
        var seen: [RoomScreenRules.Picture] = []
        func step(open: Bool, program: Bool) { seen.append(RoomScreenRules.picture(windowOpen: open, hidden: false, programExists: program)) }
        step(open: false, program: false)   // before Start
        step(open: true, program: false)    // Start places the window
        step(open: true, program: true)     // the program is made
        step(open: true, program: true)
        step(open: true, program: false)    // Stop lets the program go
        step(open: false, program: false)   // the layout closes it
        XCTAssertEqual(seen, [.none, .placeholder, .live, .live, .placeholder, .none])
    }

    // R54: the camera never reaches the Projector; the screen and the other people stay.
    func testTheProjectorsSourcesLeaveTheOwnCameraOut() {
        let all = DirectorSources(people: [3], ownerCameraOn: true, ownerScreenOn: true, camera2On: true)
        let out = all.withoutOwnCamera
        XCTAssertFalse(out.ownerCameraOn)
        XCTAssertFalse(out.camera2On)
        XCTAssertTrue(out.ownerScreenOn)
        XCTAssertEqual(out.people, [3])
    }

    // R54, R60.8: what Me draws, in every state. Me is the camera picture and never the screen.
    func testMeScene() {
        XCTAssertEqual(MeScene.decide(camera: true), .cameraFull)
        XCTAssertEqual(MeScene.decide(camera: false), .card)
        // The Projector: no camera, so Me is the calm card; Share + camera with my screen is the screen alone.
        XCTAssertEqual(ShareCameraScene.decide(sharing: true, camera: false), .screenOnly)
    }

    func testTheOldShowMyCameraKeyIsIgnored() throws {
        let old = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","kind":{"type":"roomScreen"},"rect":{"x":0,"y":0,"w":1,"h":1},"showsMyCamera":false}"#
        let p = try JSONDecoder().decode(LayoutPiece.self, from: Data(old.utf8))
        XCTAssertTrue(p.kind.isRoomScreen)
        XCTAssertFalse(try XCTUnwrap(String(data: JSONEncoder().encode(p), encoding: .utf8)).contains("showsMyCamera"))
    }

    func testTheWordsAreProjector() {
        XCTAssertEqual(RoomScreenRules.title, "Audience screen")
        XCTAssertEqual(RoomScreenRules.hint, "Just the screen, full frame, for a screen in the room")
    }

    func testTheLayoutsHideNeverHidesTheRoomScreen() {
        XCTAssertFalse(RoomScreenRules.isHidden(layoutHidden: true))
        XCTAssertFalse(RoomScreenRules.isHidden(layoutHidden: false))
    }

    // Owner bug list R14: Greenroom's own capture still never films the Room screen: it is fixed off
    // in the one rule for every share, and the exception list only holds registered windows.
    func testRoomScreenIsNeverInGreenroomsOwnCapture() {
        let piece = LayoutPiece(kind: .roomScreen, rect: .full)
        for target: Visibility.Target in [.wholeScreen, .whiteboard, .justMe, .window(bundleID: "com.apple.Safari")] {
            XCTAssertFalse(Visibility.everyoneSees(piece: piece, target: target).isOn, "\(target)")
        }
        XCTAssertFalse(ShareableWindow.allCases.map { "\($0)".lowercased() }.contains { $0.contains("room") })
        XCTAssertEqual(ShowOnShare.exceptionIDs(kind: .display, registry: [3], alwaysShared: [7]), [3, 7])
    }

    // MARK: Fills the whole display (owner bug list, Room screen item)

    func testFullRectIsFullDisplayAndSmallerIsNot() {
        XCTAssertTrue(RoomScreenRules.isFullDisplay(.full))
        XCTAssertTrue(RoomScreenRules.isFullDisplay(UnitRect(x: 0.001, y: 0, w: 0.999, h: 1)))
        XCTAssertFalse(RoomScreenRules.isFullDisplay(UnitRect(x: 0, y: 0, w: 1, h: 0.9)))
        XCTAssertFalse(RoomScreenRules.isFullDisplay(UnitRect(x: 0.1, y: 0.1, w: 0.5, h: 0.5)))
    }
}

/// R46: the Room screen is a real macOS window, native full screen included, and once the owner
/// moves, resizes or changes its full screen by hand, Greenroom leaves it there.
final class RoomScreenWindowControlTests: XCTestCase {
    private let piece = CGRect(x: 1500, y: 100, width: 800, height: 450)
    private let visible = CGRect(x: 1440, y: 0, width: 1920, height: 1055)
    private let small = UnitRect(x: 0.1, y: 0.1, w: 0.4, h: 0.4)

    func testAFullPieceGoesNativeFullScreenOnItsDisplay() {
        XCTAssertEqual(RoomScreenRules.placeSteps(rect: .full, pieceFrame: visible, currentFrame: piece,
                                                  isFullScreen: false, ownerTookOver: false),
                       [.setFrame(visible), .enterFullScreen])
    }

    func testAlreadyFullScreenIsLeftAlone() {
        XCTAssertEqual(RoomScreenRules.placeSteps(rect: .full, pieceFrame: visible, currentFrame: visible,
                                                  isFullScreen: true, ownerTookOver: false), [])
    }

    func testASmallerPieceIsAWindowAtItsRect() {
        XCTAssertEqual(RoomScreenRules.placeSteps(rect: small, pieceFrame: piece, currentFrame: visible,
                                                  isFullScreen: false, ownerTookOver: false), [.setFrame(piece)])
        XCTAssertEqual(RoomScreenRules.placeSteps(rect: small, pieceFrame: piece, currentFrame: piece,
                                                  isFullScreen: false, ownerTookOver: false), [])
        XCTAssertEqual(RoomScreenRules.placeSteps(rect: small, pieceFrame: piece, currentFrame: visible,
                                                  isFullScreen: true, ownerTookOver: false),
                       [.leaveFullScreen, .setFrame(piece)])
    }

    func testOnceTheOwnerTookOverNothingMovesIt() {
        for full in [true, false] {
            XCTAssertEqual(RoomScreenRules.placeSteps(rect: full ? .full : small, pieceFrame: piece, currentFrame: visible,
                                                      isFullScreen: !full, ownerTookOver: true), [])
        }
    }

    func testOurOwnMovesAndFullScreenAreNotTheOwners() {
        var o = RoomScreenRules.Ownership()
        o.beginPlacing(); o.windowChanged(.moveOrResize); o.endPlacing()
        XCTAssertFalse(o.ownerTookOver)
        o.expectOurFullScreenChange()
        o.windowChanged(.fullScreenWillChange)
        o.windowChanged(.moveOrResize)                      // the animation resizes it
        o.windowChanged(.fullScreenDidChange)
        XCTAssertFalse(o.ownerTookOver)
    }

    /// The real window reports its resize through one shared value while we are placing it (setFrame posts
    /// windowDidResize synchronously). Placing must not hold that value open across the resize: it crashed at
    /// Start (exclusivity conflict, 2026-11-26).
    func testOurResizeReportedThroughTheSharedValueIsNotTheOwners() {
        SharedOwnership.value = RoomScreenRules.Ownership()
        SharedOwnership.value.beginPlacing()
        SharedOwnership.value.windowChanged(.moveOrResize)  // what windowDidResize does mid-setFrame
        SharedOwnership.value.endPlacing()
        XCTAssertFalse(SharedOwnership.value.ownerTookOver)
        SharedOwnership.value.windowChanged(.moveOrResize)  // after placing: the owner's
        XCTAssertTrue(SharedOwnership.value.ownerTookOver)
    }

    func testTheOwnersDragOrGreenButtonIsTheOwners() {
        var drag = RoomScreenRules.Ownership()
        drag.windowChanged(.moveOrResize)
        XCTAssertTrue(drag.ownerTookOver)

        var green = RoomScreenRules.Ownership()
        green.expectOurFullScreenChange()
        green.windowChanged(.fullScreenWillChange)
        green.windowChanged(.fullScreenDidChange)         // ours, done
        green.windowChanged(.fullScreenWillChange)        // then the owner leaves full screen (⌃⌘F)
        XCTAssertTrue(green.ownerTookOver)
    }
}

private enum SharedOwnership { static var value = RoomScreenRules.Ownership() 
    // MARK: fitRect

    func testFitRectSameAspectFillsTheFrame() {
        XCTAssertEqual(RoomScreenRules.fitRect(content: CGSize(width: 1280, height: 720), in: CGSize(width: 1920, height: 1080)),
                       CGRect(x: 0, y: 0, width: 1920, height: 1080))
    }

    func testFitRectWiderContentIsBarredTopAndBottom() {
        let r = RoomScreenRules.fitRect(content: CGSize(width: 2000, height: 500), in: CGSize(width: 1920, height: 1080))
        XCTAssertEqual(r, CGRect(x: 0, y: 270, width: 1920, height: 480))
    }

    func testFitRectTallerContentIsBarredLeftAndRight() {
        let r = RoomScreenRules.fitRect(content: CGSize(width: 1024, height: 768), in: CGSize(width: 1920, height: 1080))
        XCTAssertEqual(r, CGRect(x: 240, y: 0, width: 1440, height: 1080))
    }

    func testFitRectSmallContentIsScaledUpNeverCropped() {
        let r = RoomScreenRules.fitRect(content: CGSize(width: 192, height: 108), in: CGSize(width: 1920, height: 1080))
        XCTAssertEqual(r, CGRect(x: 0, y: 0, width: 1920, height: 1080))
    }

    func testFitRectEmptyContentGivesAnEmptyRect() {
        XCTAssertTrue(RoomScreenRules.fitRect(content: .zero, in: CGSize(width: 1920, height: 1080)).isEmpty)
    }

    /// stage-mode S15.8: an own slide on air shows on the room screen; switched away, it goes back to what it showed.
    func testOwnSlideOnAirIsTheRoomScreenPictureAndSwitchingAwayRestoresIt() {
        typealias R = RoomScreenRules
        XCTAssertEqual(R.picture(feedPictureFirst: true, layoutShowsScreen: true), .feed)
        XCTAssertEqual(R.picture(feedPictureFirst: true, layoutShowsScreen: false), .feed)
        XCTAssertEqual(R.picture(feedPictureFirst: false, layoutShowsScreen: true), .screen)
        XCTAssertEqual(R.picture(feedPictureFirst: false, layoutShowsScreen: false), .waiting)
    }
}
