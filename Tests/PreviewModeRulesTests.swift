import XCTest

// Spec: studio-recording R25 (Home's live preview: Meeting and Recording).
final class PreviewModeRulesTests: XCTestCase {
    private func inputs(camera: PreviewCamera = .live, sharing: Bool = false, screenReady: Bool = true,
                        shot: StartingShot = .myStage, overlays: OverlaySettings = OverlaySettings()) -> PreviewModeRules.Inputs {
        .init(camera: camera, sharing: sharing, screenReady: screenReady, startingShot: shot, overlays: overlays)
    }

    // R57.3: two cameras are one picture, drawn as the meeting gets it (both real cameras): one tile, never two halves
    // and never a placeholder card for the second camera.
    func testMeetingShowsTheTwoCameraPictureAsOneTile() {
        var i = inputs()
        i.arrangement = .sideBySide
        let b = PreviewModeRules.board(.meeting, i)
        XCTAssertEqual(b.tiles.map(\.role), [.camera])
        XCTAssertEqual(b.tiles[0].face, .picture)
        XCTAssertEqual(b.tiles[0].rect, CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertTrue(b.needsCameraFeed)
    }

    // R36.2: with a share the whole camera picture shrinks into the small camera area, beside the screen.
    func testMeetingArrangementSharesTheCameraArea() {
        var i = inputs(sharing: true)
        i.arrangement = .sideBySide
        let b = PreviewModeRules.board(.meeting, i)
        XCTAssertEqual(b.tiles.map(\.role), [.screen, .camera])
        for t in b.tiles.dropFirst() { XCTAssertFalse(b.tiles[0].rect.intersects(t.rect)) }
        for t in b.tiles { XCTAssertTrue(CGRect(x: 0, y: 0, width: 1, height: 1).contains(t.rect)) }
    }

    // R57.3: the second camera opens while the picture is Two and something draws it, Home's preview included.
    func testTheSecondCameraOpensForTheVisiblePreview() {
        let two = CameraPictureRules.Plan.two(.sideBySide)
        XCTAssertTrue(CameraPictureRules.secondCameraOpens(plan: two, meeting: false, program: false, preview: true))
        XCTAssertFalse(CameraPictureRules.secondCameraOpens(plan: two, meeting: false, program: false, preview: false), "preview hidden: closed, no CPU")
        XCTAssertFalse(CameraPictureRules.secondCameraOpens(plan: .one, meeting: true, program: true, preview: true))
        XCTAssertFalse(CameraPictureRules.secondCameraOpens(plan: .auto, meeting: true, program: true, preview: true), "auto-switch opens its own cameras")
        XCTAssertEqual(CameraPictureRules.secondCameraDrawers(meeting: true, program: false, preview: true), ["the meeting", "Home\u{2019}s preview"])
    }

    // R36.3: Home in Record mode previews the Recording only, with no overlay marks and a starting shot that fits.
    func testRecordModePreviewsTheRecordingOnly() {
        XCTAssertEqual(PreviewModeRules.mode(recordMode: true, remembered: .meeting), .recording)
        XCTAssertEqual(PreviewModeRules.mode(recordMode: false, remembered: .meeting), .meeting)
        XCTAssertEqual(PreviewModeRules.modes(recordMode: true), [.recording])
        XCTAssertEqual(PreviewModeRules.modes(recordMode: false), [.meeting, .recording])
        var chat = OverlaySettings(); chat.chatOn = true
        var i = inputs(shot: .everyone, overlays: chat)
        i.recordMode = true
        let b = PreviewModeRules.board(.recording, i)
        XCTAssertNil(b.overlays, "chat and reactions are not in a Record take")
        XCTAssertTrue(b.isLiveStage, "Everyone is about other people: My stage")
        i.recordMode = false
        XCTAssertNotNil(PreviewModeRules.board(.recording, i).overlays)
    }

    // R25.1
    func testModesAndDefault() {
        XCTAssertEqual(PreviewMode.allCases, [.meeting, .recording])
        XCTAssertEqual(PreviewMode.default, .meeting)
        XCTAssertEqual(PreviewMode.meeting.title, "Meeting")
        XCTAssertEqual(PreviewMode.recording.title, "Recording")
    }

    // R25.2: not sharing, Meeting is the plain camera as one video tile.
    func testMeetingCameraOnly() {
        let b = PreviewModeRules.board(.meeting, inputs())
        XCTAssertEqual(b.tiles.map(\.role), [.camera])
        XCTAssertEqual(b.tiles[0].face, .picture)
        XCTAssertNil(b.tiles[0].label) // R25.5: nothing written over the preview
        XCTAssertTrue(b.needsCameraFeed)
        XCTAssertFalse(b.needsScreenFeed)
        XCTAssertFalse(b.needsStageFeed)
    }

    // R25.2: camera off and no camera are cards, and need no camera picture.
    func testMeetingCameraCards() {
        let off = PreviewModeRules.board(.meeting, inputs(camera: .videoOff))
        XCTAssertEqual(off.tiles[0].face, .card("Video off", nil))
        XCTAssertFalse(off.needsCameraFeed)
        let none = PreviewModeRules.board(.meeting, inputs(camera: .noDevice))
        XCTAssertEqual(none.tiles[0].face, .card("No camera", nil))
        XCTAssertFalse(none.needsCameraFeed)
    }

    // R25.2, R25.5: sharing puts the screen large and the camera as a small separate tile, unlabelled, no overlap.
    func testMeetingSharing() {
        let b = PreviewModeRules.board(.meeting, inputs(sharing: true))
        XCTAssertEqual(b.tiles.map(\.role), [.screen, .camera])
        XCTAssertEqual(b.tiles.map(\.label), [nil, nil])
        let (screen, camera) = (b.tiles[0].rect, b.tiles[1].rect)
        XCTAssertGreaterThan(screen.width, camera.width * 2)
        XCTAssertFalse(screen.intersects(camera))
        for r in [screen, camera] { XCTAssertTrue(CGRect(x: 0, y: 0, width: 1, height: 1).contains(r)) }
        XCTAssertTrue(b.needsScreenFeed)
        XCTAssertTrue(b.needsCameraFeed)
    }

    // R25.2: sharing with the camera off keeps the screen and the camera card; no Screen Recording says so.
    func testMeetingSharingStates() {
        let off = PreviewModeRules.board(.meeting, inputs(camera: .videoOff, sharing: true))
        XCTAssertEqual(off.tiles[1].face, .card("Video off", nil))
        XCTAssertFalse(off.needsCameraFeed)
        XCTAssertTrue(off.needsScreenFeed)
        let denied = PreviewModeRules.board(.meeting, inputs(sharing: true, screenReady: false))
        XCTAssertEqual(denied.tiles[0].face, .card("No screen", "Allow Screen Recording in System Settings"))
        XCTAssertFalse(denied.needsScreenFeed)
    }

    // R25.2: the outlines, the chat and the reactions are recording things, never in Meeting.
    func testMeetingHasNoRecordingThings() {
        var o = OverlaySettings(); o.chatOn = true
        let b = PreviewModeRules.board(.meeting, inputs(sharing: true, overlays: o))
        XCTAssertFalse(b.showsOutlines)
        XCTAssertNil(b.overlays)
        XCTAssertFalse(b.isLiveStage)
    }

    // R25.3: My stage is the live Stage picture, with the outlines as today.
    func testRecordingMyStage() {
        let b = PreviewModeRules.board(.recording, inputs(sharing: false))
        XCTAssertTrue(b.isLiveStage)
        XCTAssertEqual(b.tiles.map(\.role), [.stage])
        XCTAssertTrue(b.showsOutlines)
        XCTAssertTrue(b.needsStageFeed)
        XCTAssertFalse(b.needsCameraFeed)
    }

    // R25.3: shots that need people show a name-card placeholder, because nobody has joined.
    func testRecordingPeopleShotsUsePlaceholders() {
        let speaker = PreviewModeRules.board(.recording, inputs(shot: .activeSpeaker))
        XCTAssertEqual(speaker.tiles.map(\.role), [.placeholder])
        XCTAssertEqual(speaker.tiles[0].face, .card("Whoever is speaking", "Nobody has joined yet"))
        let everyone = PreviewModeRules.board(.recording, inputs(shot: .everyone))
        XCTAssertEqual(everyone.tiles.map(\.role), [.camera, .placeholder])
        XCTAssertEqual(everyone.tiles[1].face, .card("A guest", "Nobody has joined yet"))
        XCTAssertTrue(everyone.needsCameraFeed)
        XCTAssertFalse(everyone.showsOutlines)
    }

    // R25.3: Everyone with the camera off is only the guest card (the owner has no picture to put in).
    func testRecordingEveryoneCameraOff() {
        let b = PreviewModeRules.board(.recording, inputs(camera: .videoOff, shot: .everyone))
        XCTAssertEqual(b.tiles.map(\.role), [.placeholder])
        XCTAssertFalse(b.needsCameraFeed)
    }

    // R25.3: Share + camera is the screen with the camera in the corner; not sharing is Me (R58.6).
    func testRecordingShareAndCamera() {
        let on = PreviewModeRules.board(.recording, inputs(sharing: true, shot: .shareAndCamera))
        XCTAssertEqual(on.tiles.map(\.role), [.screen, .camera])
        XCTAssertEqual(on.tiles[0].rect, CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertLessThan(on.tiles[1].rect.width, 0.5)
        XCTAssertTrue(on.needsScreenFeed)
        XCTAssertTrue(on.needsCameraFeed)
        let off = PreviewModeRules.board(.recording, inputs(sharing: false, shot: .shareAndCamera))
        XCTAssertEqual(off.tiles.map(\.role), [.camera], "R58.6: not sharing it shows Me, the camera picture")
        XCTAssertFalse(off.needsScreenFeed)
        let noPermission = PreviewModeRules.board(.recording, inputs(sharing: true, screenReady: false, shot: .shareAndCamera))
        XCTAssertEqual(noPermission.tiles[0].face, .card("No screen", "Allow Screen Recording in System Settings"))
    }

    // R25.4: chat and reactions placeholders follow the saved overlay settings, in Recording only.
    func testRecordingOverlays() {
        XCTAssertNil(PreviewModeRules.board(.recording, inputs()).overlays, "both off: nothing drawn")
        var o = OverlaySettings(); o.chatOn = true
        let on = PreviewModeRules.board(.recording, inputs(shot: .everyone, overlays: o))
        XCTAssertEqual(on.overlays, PreviewOverlayMarks(chat: true, reactions: false), "R44.6: the chat alone")
        var onlyReactions = OverlaySettings(); onlyReactions.reactionsChosen = true
        XCTAssertEqual(PreviewModeRules.board(.recording, inputs(overlays: onlyReactions)).overlays?.chat, false)
    }

    // R25.3: the recording has no labels on it.
    func testRecordingTilesHaveNoLabels() {
        for shot in StartingShot.allCases {
            let b = PreviewModeRules.board(.recording, inputs(sharing: true, shot: shot))
            XCTAssertTrue(b.tiles.allSatisfy { $0.label == nil }, "\(shot)")
        }
    }

    // R25.5: every tile of every state stays inside the board.
    func testEveryTileIsInsideTheBoard() {
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        for mode in PreviewMode.allCases {
            for shot in StartingShot.allCases {
                for sharing in [false, true] {
                    for camera in [PreviewCamera.live, .videoOff, .noDevice] {
                        let b = PreviewModeRules.board(mode, inputs(camera: camera, sharing: sharing, shot: shot))
                        XCTAssertFalse(b.tiles.isEmpty)
                        for t in b.tiles { XCTAssertTrue(unit.insetBy(dx: -0.0001, dy: -0.0001).contains(t.rect), "\(mode) \(shot) \(t)") }
                    }
                }
            }
        }
    }

    func testSummary() {
        XCTAssertEqual(PreviewModeRules.summary(.meeting, inputs()), "The meeting gets your camera.")
        XCTAssertEqual(PreviewModeRules.summary(.meeting, inputs(camera: .videoOff, sharing: true)),
                       "The meeting gets no video and, separately, your screen.")
        XCTAssertEqual(PreviewModeRules.summary(.recording, inputs(shot: .everyone)), "The recording starts on Everyone.")
    }

    // Spec: studio-recording R58.6 (revised). Me is the camera picture; Share + camera is the screen with it in the corner.
    func testScenePictureDecision() {
        XCTAssertEqual(HomePreviewScene.decide(shot: .myStage, sharing: false, twoCameras: false), .liveStage)
        XCTAssertEqual(HomePreviewScene.decide(shot: .myStage, sharing: false, twoCameras: true), .cameraFull)
        XCTAssertEqual(HomePreviewScene.decide(shot: .myStage, sharing: true, twoCameras: false), .cameraFull, "Me never shows the screen")
        XCTAssertEqual(HomePreviewScene.decide(shot: .myStage, sharing: true, twoCameras: true), .cameraFull)
        XCTAssertEqual(HomePreviewScene.decide(shot: .shareAndCamera, sharing: true, twoCameras: true), .screenWithCorner)
        XCTAssertEqual(HomePreviewScene.decide(shot: .shareAndCamera, sharing: false, twoCameras: false), .cameraFull, "Me until you share")
        XCTAssertNil(HomePreviewScene.decide(shot: .everyone, sharing: false, twoCameras: false))
        XCTAssertNil(HomePreviewScene.decide(shot: .activeSpeaker, sharing: true, twoCameras: true))
    }

    func testRecordingMeWithTwoCamerasIsTheCameraPictureFull() {
        var i = inputs(sharing: true); i.arrangement = .sideBySide; i.recordMode = true
        let b = PreviewModeRules.board(.recording, i)
        XCTAssertFalse(b.isLiveStage, "the Stage picture films the first camera only")
        XCTAssertEqual(b.tiles.map(\.role), [.camera])
        XCTAssertEqual(b.tiles[0].rect, CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertFalse(b.tiles[0].framed)
        XCTAssertTrue(b.needsCameraFeed)
        XCTAssertFalse(b.needsScreenFeed)
        XCTAssertFalse(b.needsStageFeed)
    }

    func testRecordingShareCameraSharingIsTheScreenWithTheCameraPictureInTheStandardCorner() {
        var i = inputs(sharing: true, shot: .shareAndCamera); i.arrangement = .corner; i.recordMode = true
        let b = PreviewModeRules.board(.recording, i)
        XCTAssertEqual(b.tiles.map(\.role), [.screen, .camera])
        XCTAssertEqual(b.tiles[0].rect, CGRect(x: 0, y: 0, width: 1, height: 1))
        let u = ShotStandard.cornerCamera
        XCTAssertEqual(b.tiles[1].rect, CGRect(x: u.x, y: u.y, width: u.w, height: u.h))
        XCTAssertTrue(b.tiles[1].framed)
        XCTAssertTrue(b.needsCameraFeed)
        XCTAssertTrue(b.needsScreenFeed)
    }

    func testRecordingShareCameraNotSharingShowsMe() {
        var i = inputs(sharing: false, shot: .shareAndCamera); i.arrangement = .sideBySide; i.recordMode = true
        XCTAssertEqual(PreviewModeRules.board(.recording, i).tiles.map(\.role), [.camera])
    }

    func testOneCameraNotSharingAndNoCameraStayTheLiveStage() {
        XCTAssertTrue(PreviewModeRules.board(.recording, inputs(sharing: false)).isLiveStage)
        var off = inputs(camera: .videoOff, sharing: false); off.arrangement = .sideBySide
        XCTAssertTrue(PreviewModeRules.board(.recording, off).isLiveStage, "no live camera: the Stage's calm card")
    }
}
