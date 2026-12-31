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
        XCTAssertEqual(b.tiles[0].rect.width, b.tiles[0].rect.height, accuracy: 1e-9) // a 16:9 tile on the 16:9 board
        XCTAssertTrue(b.needsCameraFeed)
    }

    // R36.2: with a share the whole camera picture shrinks into the small camera area, beside the screen.
    func testMeetingArrangementSharesTheCameraArea() {
        let b = PreviewModeRules.meeting(inputs(sharing: true))
        XCTAssertEqual(b.tiles.map(\.role), [.screen, .camera])
        for t in b.tiles.dropFirst() { XCTAssertFalse(b.tiles[0].rect.intersects(t.rect)) }
        for t in b.tiles { XCTAssertTrue(CGRect(x: 0, y: 0, width: 1, height: 1).contains(t.rect)) }
    }

    // R36.3: Home in Record mode previews the Recording only.
    func testRecordModePreviewsTheRecordingOnly() {
        XCTAssertEqual(PreviewModeRules.mode(recordStyle: true, remembered: .meeting), .recording)
        XCTAssertEqual(PreviewModeRules.mode(recordStyle: false, remembered: .meeting), .meeting)
        XCTAssertEqual(PreviewModeRules.mode(recordStyle: false, remembered: .recording), .recording)
        XCTAssertEqual(PreviewModeRules.modes(recordStyle: true), [.recording])
        XCTAssertEqual(PreviewModeRules.modes(recordStyle: false), [.meeting, .recording])
        XCTAssertEqual(PreviewModeRules.namePlaceholder(recordStyle: true), "Session name (optional)")
        XCTAssertEqual(PreviewModeRules.namePlaceholder(recordStyle: false), "Meeting name (optional)")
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
        XCTAssertEqual(PreviewModeRules.summary(.meeting, inputs()), "Everyone sees your camera as your video.")
        XCTAssertEqual(PreviewModeRules.summary(.meeting, inputs(camera: .videoOff, sharing: true)),
                       "Everyone sees your screen as a share and, separately, no video from you.")
        XCTAssertEqual(PreviewModeRules.summary(.recording, inputs(), startingSceneName: "Everyone"), "The recording starts on Everyone.")
        // studio-recording R136: the meeting gets the scene, and both the line and VoiceOver say which.
        XCTAssertEqual(PreviewModeRules.summary(.meeting, inputs(sharing: true), startingSceneName: "Talk", meetingSeesProgram: true),
                       "Everyone sees your scene: Talk.")
        XCTAssertNil(PreviewModeRules.sceneLine(.recording, meetingSeesProgram: true, sceneName: "Talk"))
        XCTAssertNil(PreviewModeRules.sceneLine(.meeting, meetingSeesProgram: false, sceneName: "Talk"))
    }

    // Spec: studio-recording R79.2 (owner, 2026-12-14: "why this padding"): nothing shared, your video is the whole
    // card, edge to edge (flush: square, no border), with no caption and no margin.
    func testNoShareIsYourVideoFillingTheCard() {
        let b = PreviewModeRules.meeting(inputs())
        XCTAssertEqual(b.tiles.count, 1)
        XCTAssertEqual(b.tiles[0].rect, CGRect(x: 0, y: 0, width: 1, height: 1))
        XCTAssertNil(b.tiles[0].caption)
        XCTAssertNil(b.tiles[0].captionRect)
        XCTAssertNil(b.strip)
    }

    func testShareAndVideoAreSeparateAndCaptioned() {
        let b = PreviewModeRules.meeting(inputs(sharing: true))
        let screen = b.tiles[0], camera = b.tiles[1], strip = b.strip!
        XCTAssertEqual(screen.caption, "Your screen share")
        XCTAssertEqual(camera.caption, "Your video")
        // The video tile and its caption sit inside the strip; the share and its caption sit wholly outside it.
        XCTAssertTrue(strip.contains(camera.rect)); XCTAssertTrue(strip.contains(camera.captionRect!))
        XCTAssertFalse(strip.intersects(screen.rect)); XCTAssertFalse(strip.intersects(screen.captionRect!))
        // No tile or caption overlaps another, and all stay on the board.
        let all = [screen.rect, screen.captionRect!, camera.rect, camera.captionRect!]
        for (n, r) in all.enumerated() {
            XCTAssertTrue(CGRect(x: 0, y: 0, width: 1, height: 1).contains(r))
            for m in all.indices where m > n { XCTAssertFalse(r.intersects(all[m]), "\(n) overlaps \(m)") }
        }
        // The video tile is a 16:9 participant tile; the share is the bigger thing.
        XCTAssertEqual(camera.rect.width, camera.rect.height, accuracy: 1e-9)
        XCTAssertGreaterThan(screen.rect.width, camera.rect.width * 2)
    }

    func testShareIsDrawnInItsOwnShape() {
        for aspect in [CGFloat(16.0 / 10.0), 4.0 / 3.0, 21.0 / 9.0, 0.75] {
            let r = PreviewModeRules.meeting(.init(camera: .live, sharing: true, screenReady: true, screenAspect: aspect)).tiles[0].rect
            XCTAssertEqual((r.width * 16) / (r.height * 9), aspect, accuracy: 1e-6)
            XCTAssertTrue(r.maxX <= 0.785)
        }
    }

    func testShareWithCameraOffStillCaptionsBoth() {
        let b = PreviewModeRules.meeting(inputs(camera: .videoOff, sharing: true))
        XCTAssertEqual(b.tiles.map(\.caption), ["Your screen share", "Your video"])
        XCTAssertEqual(b.tiles[1].face, .card("Video off", nil))
    }

    // Spec: studio-recording R106.1, R106.2
    func testEachTabShowsWhatItsAudienceGets() {
        // The recording always shows the program with chat and reactions (as the finished video will have them).
        XCTAssertEqual(PreviewModeRules.picture(.recording, meetingSeesProgram: false), .program(chatAndReactions: true))
        XCTAssertEqual(PreviewModeRules.picture(.recording, meetingSeesProgram: true), .program(chatAndReactions: true))
        // As a share: the meeting gets separate things (R79).
        XCTAssertEqual(PreviewModeRules.picture(.meeting, meetingSeesProgram: false), .board)
        // In my video: the meeting gets the program WITHOUT chat and reactions (Zoom shows its own chat).
        XCTAssertEqual(PreviewModeRules.picture(.meeting, meetingSeesProgram: true), .program(chatAndReactions: false))
    }
}
