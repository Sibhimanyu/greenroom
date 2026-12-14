import XCTest

// Spec: studio-recording R25, R62.1 (Home's live preview: the Meeting board; the Recording tab is the program's own picture).
final class PreviewModeRulesTests: XCTestCase {
    private func inputs(camera: PreviewCamera = .live, sharing: Bool = false, screenReady: Bool = true) -> PreviewModeRules.Inputs {
        .init(camera: camera, sharing: sharing, screenReady: screenReady)
    }

    // R57.3: two cameras are one picture, drawn as the meeting gets it (both real cameras): one tile, never two halves
    // and never a placeholder card for the second camera.
    func testMeetingShowsTheTwoCameraPictureAsOneTile() {
        let b = PreviewModeRules.meeting(inputs())
        XCTAssertEqual(b.tiles.map(\.role), [.camera])
        XCTAssertEqual(b.tiles[0].face, .picture)
        XCTAssertEqual(b.tiles[0].rect, CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertTrue(b.needsCameraFeed)
    }

    // R36.2: with a share the whole camera picture shrinks into the small camera area, beside the screen.
    func testMeetingArrangementSharesTheCameraArea() {
        let b = PreviewModeRules.meeting(inputs(sharing: true))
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

    // R36.3: Home in Record mode previews the Recording only.
    func testRecordModePreviewsTheRecordingOnly() {
        XCTAssertEqual(PreviewModeRules.mode(recordMode: true, remembered: .meeting), .recording)
        XCTAssertEqual(PreviewModeRules.mode(recordMode: false, remembered: .meeting), .meeting)
        XCTAssertEqual(PreviewModeRules.modes(recordMode: true), [.recording])
        XCTAssertEqual(PreviewModeRules.modes(recordMode: false), [.meeting, .recording])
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
        let b = PreviewModeRules.meeting(inputs())
        XCTAssertEqual(b.tiles.map(\.role), [.camera])
        XCTAssertEqual(b.tiles[0].face, .picture)
        XCTAssertNil(b.tiles[0].label) // R25.5: nothing written over the preview
        XCTAssertTrue(b.needsCameraFeed)
        XCTAssertFalse(b.needsScreenFeed)
    }

    // R25.2: camera off and no camera are cards, and need no camera picture.
    func testMeetingCameraCards() {
        let off = PreviewModeRules.meeting(inputs(camera: .videoOff))
        XCTAssertEqual(off.tiles[0].face, .card("Video off", nil))
        XCTAssertFalse(off.needsCameraFeed)
        let none = PreviewModeRules.meeting(inputs(camera: .noDevice))
        XCTAssertEqual(none.tiles[0].face, .card("No camera", nil))
        XCTAssertFalse(none.needsCameraFeed)
    }

    // R25.2, R25.5: sharing puts the screen large and the camera as a small separate tile, unlabelled, no overlap.
    func testMeetingSharing() {
        let b = PreviewModeRules.meeting(inputs(sharing: true))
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
        let off = PreviewModeRules.meeting(inputs(camera: .videoOff, sharing: true))
        XCTAssertEqual(off.tiles[1].face, .card("Video off", nil))
        XCTAssertFalse(off.needsCameraFeed)
        XCTAssertTrue(off.needsScreenFeed)
        let denied = PreviewModeRules.meeting(inputs(sharing: true, screenReady: false))
        XCTAssertEqual(denied.tiles[0].face, .card("No screen", "Allow Screen Recording in System Settings"))
        XCTAssertFalse(denied.needsScreenFeed)
    }

    func testSummary() {
        XCTAssertEqual(PreviewModeRules.summary(.meeting, inputs()), "The meeting gets your camera.")
        XCTAssertEqual(PreviewModeRules.summary(.meeting, inputs(camera: .videoOff, sharing: true)),
                       "The meeting gets no video and, separately, your screen.")
        XCTAssertEqual(PreviewModeRules.summary(.recording, inputs(), startingShot: .everyone), "The recording starts on Everyone.")
    }
}
