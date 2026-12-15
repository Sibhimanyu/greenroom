import XCTest
import CoreGraphics

final class PreviewFrameRulesTests: XCTestCase {
    // A 16:10 display drawn aspect-fitted on the 16:9 canvas: 1728 x 1080, bars either side.
    private let content = CGRect(x: 96, y: 0, width: 1728, height: 1080)

    func testCropIsContentAsUnitRect() {
        let c = PreviewFrameRules.crop(content: content, presenter: false)
        XCTAssertEqual(c.minX, 0.05, accuracy: 1e-9)
        XCTAssertEqual(c.width, 0.9, accuracy: 1e-9)
        XCTAssertEqual(c.height, 1, accuracy: 1e-9)
        XCTAssertEqual(PreviewFrameRules.aspect(canvasAspect: 16.0 / 9, crop: c), 1.6, accuracy: 1e-9)
    }

    func testNoContentOrPresenterShowsWholeCanvas() {
        let whole = CGRect(x: 0, y: 0, width: 1, height: 1)
        XCTAssertEqual(PreviewFrameRules.crop(content: nil, presenter: false), whole)
        XCTAssertEqual(PreviewFrameRules.crop(content: content, presenter: true), whole)
    }

    func testCanvasRectBehindFrameFillsFrameWithCrop() {
        let frame = CGRect(x: 0, y: 0, width: 800, height: 500)
        let crop = PreviewFrameRules.crop(content: content, presenter: false)
        let canvas = PreviewFrameRules.canvasRect(frame: frame, crop: crop)
        XCTAssertEqual(canvas.width, 800 / 0.9, accuracy: 1e-6)
        // The content's left edge lands on the frame's left edge.
        XCTAssertEqual(canvas.minX + crop.minX * canvas.width, 0, accuracy: 1e-6)
        XCTAssertEqual(canvas.minY, 0, accuracy: 1e-6)
    }

}

final class PreviewCardWidthTests: XCTestCase {
    func testCardWidthFollowsAspect() {
        XCTAssertEqual(PreviewFrameRules.cardWidth(columnHeight: 320, eyebrow: 20, aspect: 1.6), 480)
        XCTAssertEqual(PreviewFrameRules.cardWidth(columnHeight: 320, eyebrow: 20, aspect: 16.0 / 9), 533)
        XCTAssertEqual(PreviewFrameRules.cardWidth(columnHeight: 320, eyebrow: 20, aspect: 9), 700)  // held to 21:9
        XCTAssertEqual(PreviewFrameRules.cardWidth(columnHeight: 320, eyebrow: 20, aspect: .nan), 480)
        XCTAssertEqual(PreviewFrameRules.defaultAspect(screen: CGSize(width: 1440, height: 900)), 1.6, accuracy: 1e-9)
        XCTAssertEqual(PreviewFrameRules.defaultAspect(screen: nil), 1.6, accuracy: 1e-9)
    }
}

// Spec: owner 2026-12-14, Home's preview is bigger by default (not by much).
final class HomeRowHeightTests: XCTestCase {
    func testTheRowIsTallEnoughForThePictureAndItsEyebrow() {
        XCTAssertEqual(PreviewFrameRules.homeRowHeight(column: 258, eyebrow: 76, picture: 288), 364)
    }
    func testATallerColumnIsNeverCut() {
        XCTAssertEqual(PreviewFrameRules.homeRowHeight(column: 400, eyebrow: 76, picture: 288), 400)
    }
}

final class PreviewHeldAspectTests: XCTestCase {
    func testNoPictureKeepsTheLastRealAspect() {
        XCTAssertEqual(PreviewFrameRules.heldAspect(current: 1.6, live: nil), 1.6)
    }
    func testARealPictureMovesIt() {
        XCTAssertEqual(PreviewFrameRules.heldAspect(current: 1.6, live: 16.0 / 9.0), 16.0 / 9.0, accuracy: 0.0001)
    }
    func testReturnWidthNeverBelowTheContentsNeed() {
        XCTAssertEqual(PreviewFrameRules.returnWidth(remembered: 700, current: 1180, floor: 744), 744)
        XCTAssertEqual(PreviewFrameRules.returnWidth(remembered: 900, current: 1180, floor: 744), 900)
        XCTAssertEqual(PreviewFrameRules.returnWidth(remembered: nil, current: 800, floor: 744), 800)
    }
}

final class PreviewRateTests: XCTestCase {
    func testHomeOutsideAMeetingRunsAtTheCompositorRate() {
        XCTAssertEqual(PreviewRate.framesPerSecond(meetingLive: false), 30)
    }

    func testLiveMeetingHalvesIt() {
        XCTAssertEqual(PreviewRate.framesPerSecond(meetingLive: true), 15)
    }

    func testProgramCardIsTheRecordingsFixedShape() {
        // The program picture is the 1920x1080 recording: its card never takes a trimmed or odd shape.
        XCTAssertEqual(PreviewFrameRules.programAspect, 1920.0 / 1080.0, accuracy: 0.0001)
        XCTAssertLessThan(PreviewFrameRules.cardWidth(columnHeight: 400, eyebrow: 40, aspect: PreviewFrameRules.programAspect),
                          PreviewFrameRules.cardWidth(columnHeight: 400, eyebrow: 40, aspect: 21.0 / 9.0))
    }
}
