import XCTest

/// Share off is just me; one camera tile (docs/specs/studio-recording.md R18).
final class ShareOffTests: XCTestCase {
    private func target(_ kind: ShareTarget.Kind, app: String = "", name: String = "", title: String = "") -> ShareTarget {
        var t = ShareTarget()
        t.kind = kind; t.appBundleID = app; t.appName = name; t.windowTitle = title
        return t
    }

    // Spec: studio-recording R18.1
    func testShareHasNoJustMeChoice() {
        XCTAssertEqual(ScreenPanelRules.Tile.allCases, [.screen, .window, .whiteboard])
        XCTAssertNil(ScreenPanelRules.tile(for: .nothing), "off selects no tile")
        XCTAssertEqual(ScreenPanelRules.tile(for: .display), .screen)
        XCTAssertEqual(ScreenPanelRules.tile(for: .app), .screen)
    }

    // Spec: studio-recording R18.1
    func testOffIsKindNothingAndIsNotSharing() {
        let off = SharePopoutRules.settingShared(false, in: target(.display))
        XCTAssertEqual(off.kind, .nothing)
        XCTAssertTrue(off.sharesNothing)
        XCTAssertFalse(SharePopoutRules.isSharing(off))
        XCTAssertTrue(SharePopoutRules.isSharing(target(.whiteboard)))
    }

    // Spec: studio-recording R18.2
    func testTurningShareBackOnRestoresTheLastChoice() {
        for kind in [ShareTarget.Kind.display, .whiteboard] {
            let back = SharePopoutRules.settingShared(true, in: SharePopoutRules.settingShared(false, in: target(kind)))
            XCTAssertEqual(back.kind, kind)
            XCTAssertNil(back.kindBeforeOff, "nothing left to resume")
        }
        let win = target(.window, app: "com.apple.Keynote", name: "Keynote", title: "Deck")
        let back = SharePopoutRules.settingShared(true, in: SharePopoutRules.settingShared(false, in: win))
        XCTAssertEqual(back, win, "the window pick is kept through off and on")
    }

    // Spec: studio-recording R18.2
    func testAppReadsBackAsWholeScreenAndAnEmptyWindowFallsBack() {
        let app = SharePopoutRules.settingShared(true, in: SharePopoutRules.settingShared(false, in: target(.app, app: "a.b")))
        XCTAssertEqual(app.kind, .display)
        var gone = SharePopoutRules.settingShared(false, in: target(.window))
        XCTAssertEqual(gone.kindBeforeOff, .window)
        gone = SharePopoutRules.settingShared(true, in: gone)
        XCTAssertEqual(gone.kind, .display, "a window with nothing named would share nothing")
    }

    // Spec: studio-recording R18.2
    func testOnWithNothingRememberedIsTheWholeScreenAndOffTwiceKeepsTheMemory() {
        XCTAssertEqual(SharePopoutRules.settingShared(true, in: target(.nothing)).kind, .display)
        let once = SharePopoutRules.settingShared(false, in: target(.whiteboard))
        XCTAssertEqual(SharePopoutRules.settingShared(false, in: once), once)
        XCTAssertEqual(SharePopoutRules.settingShared(true, in: target(.whiteboard)).kind, .whiteboard, "on while on is a no-op")
    }

    // Spec: studio-recording R18.2
    func testTheMemoryIsSavedWithTheTarget() throws {
        let off = SharePopoutRules.settingShared(false, in: target(.whiteboard))
        let back = try JSONDecoder().decode(ShareTarget.self, from: JSONEncoder().encode(off))
        XCTAssertEqual(back, off)
        XCTAssertEqual(back.kindBeforeOff, .whiteboard)
        let old = try JSONDecoder().decode(ShareTarget.self, from: Data(#"{"kind":"nothing"}"#.utf8))
        XCTAssertNil(old.kindBeforeOff)
    }

    // Spec: studio-recording R18.3
    func testOffNeedsACameraDeviceAndSaysWhy() {
        XCTAssertFalse(CameraTileRules.shareOffEnabled(.noDevice))
        XCTAssertTrue(CameraTileRules.shareOffEnabled(.on))
        XCTAssertTrue(CameraTileRules.shareOffEnabled(.offBySetting))
        // Studio-recording R30.9: a camera that is off stays off when share goes off (no silent turn-on).
        XCTAssertEqual(CameraTileRules.shareOffNoDeviceHint, "Turning share off needs a camera. None is connected.")
    }

    // Spec: studio-recording R18.3
    func testTheToggleIsOnlyBlockedWhileSharingWithNoCamera() {
        XCTAssertFalse(SharePopoutRules.toggleEnabled(sharing: true, camera: .noDevice))
        XCTAssertTrue(SharePopoutRules.toggleEnabled(sharing: false, camera: .noDevice), "turning on never needs a camera")
        XCTAssertTrue(SharePopoutRules.toggleEnabled(sharing: true, camera: .on))
        XCTAssertEqual(SharePopoutRules.showsNoDeviceHint(sharing: true, camera: .noDevice), true)
        XCTAssertEqual(SharePopoutRules.showsNoDeviceHint(sharing: true, camera: .on), false)
    }

    // Spec: studio-recording R18.3 (the choices fold away with share off; the section list is what shows)
    func testOffFoldsTheChoicesAndKeepsTheToggle() {
        XCTAssertEqual(SharePopoutRules.sections(context: .thisMeeting, kind: .nothing, displayCount: 2, hasTwoDisplays: false,
                                                 browsingWindows: false, gone: false, permissionMissing: false), [.share])
        XCTAssertTrue(SharePopoutRules.showsChoices(sharing: true))
        XCTAssertFalse(SharePopoutRules.showsChoices(sharing: false))
    }

    // Spec: studio-recording R46.1: Home's Share pop-out has no switch; the tiles carry the state.
    func testHomeHasNoSwitchAndLayoutsKeepsIt() {
        XCTAssertFalse(SharePopoutRules.showsSwitch(.thisMeeting))
        XCTAssertTrue(SharePopoutRules.showsSwitch(.atStart))
        XCTAssertTrue(SharePopoutRules.showsChoices(.thisMeeting, sharing: false), "tiles stay, nothing checked")
        XCTAssertFalse(SharePopoutRules.showsChoices(.atStart, sharing: false))
        XCTAssertTrue(SharePopoutRules.showsChoices(.atStart, sharing: true))
    }

    // Spec: studio-recording R46.1, R46.3, R46.5: tapping a tile.
    func testTapSelectsOrDeselects() {
        typealias R = SharePopoutRules
        // Unselected: select it (the explicit choice, whatever was remembered).
        XCTAssertEqual(R.tapped(.screen, share: target(.nothing), camera: .on, context: .thisMeeting), .pick(.screen))
        XCTAssertEqual(R.tapped(.whiteboard, share: target(.display), camera: .on, context: .thisMeeting), .pick(.whiteboard))
        // A window waits for a pick: the list opens, nothing changes yet.
        XCTAssertEqual(R.tapped(.window, share: target(.nothing), camera: .on, context: .thisMeeting), .browseWindows)
        XCTAssertEqual(R.tapped(.window, share: target(.display), camera: .on, context: .thisMeeting), .browseWindows)
        // The selected one again: off.
        XCTAssertEqual(R.tapped(.screen, share: target(.display), camera: .on, context: .thisMeeting), .stopSharing)
        XCTAssertEqual(R.tapped(.screen, share: target(.app), camera: .on, context: .thisMeeting), .stopSharing, "One app reads as the screen")
        XCTAssertEqual(R.tapped(.window, share: target(.window, app: "a", name: "A"), camera: .on, context: .thisMeeting), .stopSharing)
        XCTAssertEqual(R.tapped(.whiteboard, share: target(.whiteboard), camera: .on, context: .thisMeeting), .stopSharing)
        // No camera device: share cannot be turned off (R18.3), so the selected tile does nothing.
        XCTAssertEqual(R.tapped(.screen, share: target(.display), camera: .noDevice, context: .thisMeeting), .nothing)
        XCTAssertEqual(R.tapped(.screen, share: target(.nothing), camera: .noDevice, context: .thisMeeting), .pick(.screen))
        // Layouts keeps its switch: a tap there only selects.
        XCTAssertEqual(R.tapped(.screen, share: target(.display), camera: .on, context: .atStart), .pick(.screen))
    }

    // Spec: studio-recording R46.2: words.
    func testOffAndTileWords() {
        typealias R = SharePopoutRules
        XCTAssertEqual(R.offCaption, "Not sharing. Pick what to share.")
        XCTAssertTrue(R.showsOffCaption(context: .thisMeeting, sharing: false, browsing: false))
        XCTAssertFalse(R.showsOffCaption(context: .thisMeeting, sharing: false, browsing: true), "a window list is open")
        XCTAssertFalse(R.showsOffCaption(context: .thisMeeting, sharing: true, browsing: false))
        XCTAssertFalse(R.showsOffCaption(context: .atStart, sharing: false, browsing: false))
        XCTAssertEqual(R.tileHelp("Whole screen", selected: true, deselects: true, camera: .on), "Whole screen. Click again to stop sharing")
        XCTAssertEqual(R.tileHelp("Whole screen", selected: false, deselects: true, camera: .on), "Whole screen")
        XCTAssertEqual(R.tileHelp("Whole screen", selected: true, deselects: true, camera: .noDevice), "Whole screen")
        XCTAssertEqual(ShareHintRules.tileLabel(kind: .nothing, appName: ""), "Not sharing")
    }

    // Spec: studio-recording R18.5, R23.1
    func testHomeHasNoLookTileAndTheOrderIsStable() {
        XCTAssertEqual(HomeDockRules.tiles, [.camera, .microphone, .share, .layout, .record, .more])
        XCTAssertFalse(HomeDockRules.tiles.map(\.rawValue).contains("look"))
    }

    // Spec: studio-recording R18.5, R18.6
    func testCameraLookFoldsShapeAndRemovalWithShareOff() {
        typealias R = CameraLookPanelRules
        XCTAssertEqual(R.sections(sharing: true, shape: .circle), [.shape, .background])
        XCTAssertEqual(R.sections(sharing: true, shape: .roundedRectangle), [.shape, .background])
        XCTAssertEqual(R.sections(sharing: true, shape: .cutout), [.shape, .removal])
        XCTAssertEqual(R.sections(sharing: true, shape: .presenterLarge), [.shape, .removal])
        for shape in WebcamShape.allCases {
            XCTAssertEqual(R.sections(sharing: false, shape: shape), [.background], "background stays, \(shape)")
        }
    }

    // Spec: studio-recording R18.6
    func testTheLastShapeIsKeptNotChangedByHiding() {
        // The rule reads the shape only to choose sections; it never produces a new one.
        XCTAssertEqual(CameraLookPanelRules.effectiveShape(sharing: false, saved: .cutout), .square)
        XCTAssertEqual(CameraLookPanelRules.effectiveShape(sharing: true, saved: .cutout), .cutout)
    }

    // Spec: studio-recording R18.7
    func testWithNothingSharedTheCameraIsAlwaysThePlainFullFrame() {
        for shape in WebcamShape.allCases {
            XCTAssertEqual(StageFrame.cameraShape(shape, showsContent: false), .square, "\(shape)")
            XCTAssertTrue(StageFrame.cameraFillsFrame(shape: shape, showsContent: false), "\(shape)")
            XCTAssertEqual(StageFrame.cameraShape(shape, showsContent: true), shape)
        }
        var layout = StageLayout(); layout.shape = .cutout; layout.showsContent = false
        XCTAssertEqual(layout.cameraShape, .square)
    }

    // Spec: studio-recording R18.8
    func testShareOffKeepsTheMeetingWindowAndNeverTheBar() {
        XCTAssertFalse(MeetingSurface.mayCollapse(sharesNothing: SharePopoutRules.settingShared(false, in: target(.display)).sharesNothing))
        XCTAssertTrue(MeetingSurface.mayCollapse(sharesNothing: SharePopoutRules.settingShared(true, in: target(.nothing)).sharesNothing))
        XCTAssertEqual(MeetingSurface.resolvedSurface(.bar, sharesNothing: true), .window)
    }
}
