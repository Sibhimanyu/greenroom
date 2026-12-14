import XCTest
import CoreVideo

// Spec: studio-recording R49.1, R49.4
final class CameraPictureRulesTests: XCTestCase {
    typealias R = CameraPictureRules

    func testOneAndAutoNeedNoSecondCamera() {
        XCTAssertEqual(R.resolve(mode: .one, arrangement: nil, secondAvailable: false), .init(plan: .one, fallback: nil))
        XCTAssertEqual(R.resolve(mode: .auto, arrangement: nil, secondAvailable: false), .init(plan: .auto, fallback: nil))
    }

    func testTwoUsesTheArrangementAndDefaultsToSideBySide() {
        XCTAssertEqual(R.resolve(mode: .two, arrangement: .corner, secondAvailable: true).plan, .two(.corner))
        XCTAssertEqual(R.resolve(mode: .two, arrangement: nil, secondAvailable: true).plan, .two(.sideBySide))
    }

    func testTwoWithTheSecondUnpluggedFallsBackToOneWithALine() {
        let r = R.resolve(mode: .two, arrangement: .sideBySide, secondAvailable: false)
        XCTAssertEqual(r.plan, .one)
        XCTAssertEqual(r.fallback, .secondCameraOff)
        XCTAssertNotNil(R.sentence(r.fallback))
        XCTAssertNil(R.notice(old: .secondCameraOff, new: .secondCameraOff))
        XCTAssertNotNil(R.notice(old: nil, new: .secondCameraOff))
        XCTAssertNil(R.notice(old: .secondCameraOff, new: nil))
    }

    func testSavedArrangementStrings() {
        XCTAssertNil(R.arrangement(saved: ""))
        XCTAssertEqual(R.arrangement(saved: "corner"), .corner)
        XCTAssertEqual(R.arrangement(saved: "nonsense"), .sideBySide)
    }

    func testOldMeetingCameraMigrates() {
        XCTAssertEqual(R.migratedArrangement(saved: "", oldMeetingCameraID: "meAndCamera2"), "sideBySide")
        XCTAssertEqual(R.migratedArrangement(saved: "", oldMeetingCameraID: "camera2"), "")
        XCTAssertEqual(R.migratedArrangement(saved: "", oldMeetingCameraID: "custom-1"), "")
        XCTAssertEqual(R.migratedArrangement(saved: "", oldMeetingCameraID: ""), "")
        XCTAssertEqual(R.migratedArrangement(saved: "corner", oldMeetingCameraID: "meAndCamera2"), "corner")
    }

    func testWordsByMode() {
        XCTAssertEqual(R.caption(mode: .one, arrangement: nil, session: .meeting), "The meeting sees this camera.")
        XCTAssertEqual(R.caption(mode: .two, arrangement: .sideBySide, session: .meeting), "The meeting sees both, side by side.")
        XCTAssertEqual(R.caption(mode: .two, arrangement: .corner, session: .meeting), "The meeting sees both, one in the corner.")
        XCTAssertEqual(R.caption(mode: .auto, arrangement: nil, session: .meeting), "The meeting sees the camera you\u{2019}re facing.")
        XCTAssertEqual(R.caption(mode: .one, arrangement: nil, session: .record), "The recording shows this camera.")
        // Spec: studio-recording R61.2
        XCTAssertEqual(R.caption(mode: .two, arrangement: .corner, session: .record), "The recording shows two camera boxes. Drag them on the preview.")
    }

    // Spec: studio-recording R71.5: the two-camera corner is the one corner camera place (intended change: it had its own margins).
    func testTheCornerArrangementUsesTheOneCornerCamera() {
        XCTAssertEqual(CameraArrangement.corner.rects.second, ShotStandard.cornerCamera)
        XCTAssertEqual(ShotStandard.cornerCamera.x + ShotStandard.cornerCamera.w, 1 - ShotStandard.margin, accuracy: 1e-9)
        XCTAssertEqual(ShotStandard.cornerCamera.y + ShotStandard.cornerCamera.h, 1 - ShotStandard.marginY, accuracy: 1e-9)
    }

    func testArrangementGeometry() {
        let side = CameraArrangement.sideBySide.rects
        // R85 (intended change: was two halves 0.5 x 1): two 16:9 boxes, centred, a standard gap apart.
        XCTAssertEqual(side.first.w, side.first.h, accuracy: 1e-9)
        XCTAssertEqual(side.second.x - side.first.maxX, ShotStandard.gap, accuracy: 1e-9)
        XCTAssertTrue(CameraArrangement.sideBySide.firstIsFramed)
        let corner = CameraArrangement.corner.rects
        XCTAssertEqual(corner.first.w, 1)
        XCTAssertLessThan(corner.second.x + corner.second.w, 1)
        XCTAssertLessThan(corner.second.y + corner.second.h, 1)
        XCTAssertTrue(CameraArrangement.corner.secondIsFramed)
        XCTAssertFalse(CameraArrangement.sideBySide.secondIsFramed)
    }

    func testTwoIsDrawnOnlyWhileTheSecondCameraIsFresh() {
        XCTAssertFalse(R.drawsTwo(secondAge: nil))
        XCTAssertTrue(R.drawsTwo(secondAge: 0.5))
        XCTAssertFalse(R.drawsTwo(secondAge: 2))
        XCTAssertTrue(R.needsSecondCamera(.two(.corner)))
        XCTAssertFalse(R.needsSecondCamera(.auto))
    }

    // Spec: studio-recording R49.4
    func testRecordModeSummaryNeverMentionsAMeeting() {
        XCTAssertFalse(CameraPictureRules.panelSummary(session: .record).contains("meeting"))
        XCTAssertTrue(CameraPictureRules.panelSummary(session: .meeting).contains("meeting"))
    }

    // MARK: What to draw (R57.2)

    // Spec: studio-recording R57.2
    func testThePictureIsNeverBlackWhileAnyChosenCameraHasAPicture() {
        let two = CameraArrangement.sideBySide
        XCTAssertEqual(R.pane(arrangement: two, firstHasPicture: true, secondHasPicture: true), .both(two))
        XCTAssertEqual(R.pane(arrangement: two, firstHasPicture: false, secondHasPicture: true), .secondOnly, "a silent phone first: the second alone")
        XCTAssertEqual(R.pane(arrangement: two, firstHasPicture: true, secondHasPicture: false), .firstOnly)
        XCTAssertEqual(R.pane(arrangement: nil, firstHasPicture: true, secondHasPicture: false), .firstOnly)
        XCTAssertEqual(R.pane(arrangement: nil, firstHasPicture: true, secondHasPicture: true), .firstOnly, "One ignores the second")
    }

    // Spec: studio-recording R57.2, R54.3
    func testWithNoPictureAtAllItIsTheCalmCardNeverBlack() {
        XCTAssertEqual(R.pane(arrangement: .corner, firstHasPicture: false, secondHasPicture: false), .noCamera)
        XCTAssertEqual(R.pane(arrangement: nil, firstHasPicture: false, secondHasPicture: false), .noCamera)
    }

    // Spec: studio-recording R57.2
    func testHomesPreviewShowsTheCardOnlyAfterTheFirstCameraHasBeenSilentAWhile() {
        XCTAssertFalse(R.previewShowsCard(firstCameraPicture: false, silentFor: 0.5), "a camera's first picture takes a moment")
        XCTAssertTrue(R.previewShowsCard(firstCameraPicture: false, silentFor: R.silentCardAfter))
        XCTAssertFalse(R.previewShowsCard(firstCameraPicture: true, silentFor: 60))
        XCTAssertFalse(R.previewShowsCard(firstCameraPicture: nil, silentFor: 60), "no camera chosen is not a silent camera")
        XCTAssertEqual(R.previewCardNote(cameraName: "Sibhi\u{2019}s iPhone (Wi-Fi)"), "No picture from Sibhi\u{2019}s iPhone (Wi-Fi) yet.")
    }

    // MARK: A usable second-camera picture (R83)

    // Spec: studio-recording R83.1
    func testNoFrameIsNoPicture() {
        XCTAssertFalse(R.hasUsablePicture(age: nil, looksBlack: false))
    }

    // Spec: studio-recording R83.1
    func testStaleFrameIsNoPicture() {
        XCTAssertFalse(R.hasUsablePicture(age: R.staleAfter + 0.1, looksBlack: false))
    }

    // Spec: studio-recording R83.1
    func testFreshFrameIsAPicture() {
        XCTAssertTrue(R.hasUsablePicture(age: 0.03, looksBlack: false))
        XCTAssertTrue(R.hasUsablePicture(age: R.staleAfter, looksBlack: false))
    }

    // Spec: studio-recording R83.1
    func testFreshButAllBlackFrameIsNoPicture() {
        XCTAssertFalse(R.hasUsablePicture(age: 0.03, looksBlack: true))
    }

    // Spec: studio-recording R83.1
    func testBlacknessFromSamples() {
        XCTAssertTrue(R.looksBlack(samples: [UInt8](repeating: 0, count: 144)))
        XCTAssertTrue(R.looksBlack(samples: [UInt8](repeating: R.blackLevel, count: 144)))
        var dim = [UInt8](repeating: 2, count: 144)
        dim[70] = R.blackLevel + 1
        XCTAssertFalse(R.looksBlack(samples: dim), "one lit sample is a picture (a dark room is not black)")
        XCTAssertFalse(R.looksBlack(samples: [UInt8](repeating: 90, count: 144)))
        XCTAssertTrue(R.looksBlack(samples: []), "nothing to read is nothing to show")
    }

    // Spec: studio-recording R83.2
    func testSecondCameraCardWords() {
        XCTAssertEqual(R.secondCardName("Sibhi\u{2019}s iPhone Camera"), "Sibhi\u{2019}s iPhone Camera")
        XCTAssertEqual(R.secondCardName(nil), "Camera 2")
        XCTAssertEqual(R.secondCardName("  "), "Camera 2")
        XCTAssertEqual(R.cardNote, "Not sending a picture")
    }
}

// Spec: studio-recording R83.1
final class FrameBlacknessTests: XCTestCase {
    private func frame(fill: (inout [UInt8]) -> Void) -> CVPixelBuffer {
        var b: CVPixelBuffer?
        CVPixelBufferCreate(nil, 64, 36, kCVPixelFormatType_32BGRA, nil, &b)
        let buffer = b!
        CVPixelBufferLockBaseAddress(buffer, [])
        let rows = CVPixelBufferGetHeight(buffer), stride = CVPixelBufferGetBytesPerRow(buffer)
        var bytes = [UInt8](repeating: 0, count: rows * stride)
        fill(&bytes)
        memcpy(CVPixelBufferGetBaseAddress(buffer)!, bytes, bytes.count)
        CVPixelBufferUnlockBaseAddress(buffer, [])
        return buffer
    }

    func testAllZeroFrameIsBlack() { XCTAssertTrue(FrameBlackness.isBlack(frame { _ in })) }

    func testLitFrameIsNot() { XCTAssertFalse(FrameBlackness.isBlack(frame { $0 = [UInt8](repeating: 120, count: $0.count) })) }

    func testNonBGRAFrameCountsAsAPicture() {
        var b: CVPixelBuffer?
        CVPixelBufferCreate(nil, 16, 16, kCVPixelFormatType_OneComponent8, nil, &b)
        XCTAssertFalse(FrameBlackness.isBlack(b!))
    }
}
