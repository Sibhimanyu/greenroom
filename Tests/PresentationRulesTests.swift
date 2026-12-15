import XCTest
import CoreGraphics
@testable import GreenroomTests

final class PresentationRulesTests: XCTestCase {
    func testSlideRequestsAreClampedIntoTheDeck() {
        XCTAssertEqual(PresentationRules.clampedSlide(-3, count: 12), 0)
        XCTAssertEqual(PresentationRules.clampedSlide(4, count: 12), 4)
        XCTAssertEqual(PresentationRules.clampedSlide(99, count: 12), 11)
        XCTAssertNil(PresentationRules.clampedSlide(0, count: 0), "no deck, no slide")
    }

    func testAPageIsDrawnInItsOwnShape() {
        XCTAssertEqual(PresentationRules.drawSize(page: CGSize(width: 960, height: 540), width: 1920), CGSize(width: 1920, height: 1080))
        XCTAssertEqual(PresentationRules.drawSize(page: CGSize(width: 612, height: 792), width: 1000), CGSize(width: 1000, height: 1294))
        XCTAssertEqual(PresentationRules.drawSize(page: .zero, width: 1920), CGSize(width: 1920, height: 1080))
    }

    func testRequestedWidthStaysInRange() {
        XCTAssertEqual(PresentationRules.requestedWidth(1), 64)
        XCTAssertEqual(PresentationRules.requestedWidth(1280), 1280)
        XCTAssertEqual(PresentationRules.requestedWidth(100_000), 4096)
    }

    func testFitNeverCropsAndCentres() {
        let slot = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        // A 4:3 slide in a 16:9 slot is pillarboxed.
        let four3 = PresentationRules.fitRect(content: CGSize(width: 1024, height: 768), in: slot)
        XCTAssertEqual(four3.height, 1080, accuracy: 0.001)
        XCTAssertEqual(four3.width, 1440, accuracy: 0.001)
        XCTAssertEqual(four3.midX, slot.midX, accuracy: 0.001)
        // A portrait page is pillarboxed hard; it stays inside.
        let portrait = PresentationRules.fitRect(content: CGSize(width: 612, height: 792), in: slot)
        XCTAssertTrue(slot.contains(portrait))
        // A wide one in a square slot is letterboxed.
        let wide = PresentationRules.fitRect(content: CGSize(width: 1920, height: 1080), in: CGRect(x: 10, y: 20, width: 500, height: 500))
        XCTAssertEqual(wide.width, 500, accuracy: 0.001)
        XCTAssertEqual(wide.midY, 270, accuracy: 0.001)
        XCTAssertEqual(PresentationRules.fitRect(content: .zero, in: slot), .zero)
    }

    func testStatusLines() {
        XCTAssertEqual(PresentationRules.statusText(.waiting), "Waiting for the presenter")
        XCTAssertEqual(PresentationRules.statusText(.slides(current: 3, count: 12)), "Slide 3 of 12")
        XCTAssertEqual(PresentationRules.statusText(.streaming), "Streaming from the presenter\u{2019}s browser")
        XCTAssertEqual(PresentationRules.statusText(.presenterLeft), "Presenter left \u{2014} last slide stays on screen")
        XCTAssertEqual(PresentationRules.linkText(nil), "Starting\u{2026}")
        XCTAssertEqual(PresentationRules.linkText(URL(string: "https://192.168.1.5:8443/present")), "https://192.168.1.5:8443/present")
    }

    func testStagePlansTheSlidesAsTheScreenWithoutCapture() {
        let plan = ShareSurfaceRules.plan(kind: .presentation)
        XCTAssertFalse(plan.capturesScreen, "no ScreenCaptureKit while slides are the source")
        XCTAssertTrue(plan.drawsPresentation)
        XCTAssertTrue(plan.plateHasPicture)
        XCTAssertEqual(ShareSurfaceRules.picked(plan, hasCapture: true, hasPage: true, hasPresentation: false), .nothing)
        XCTAssertEqual(ShareSurfaceRules.picked(plan, hasCapture: false, hasPage: false, hasPresentation: true), .presentation)
    }

    func testStageIsARecordStyleMode() {
        XCTAssertTrue(MeetingMode.stage.isRecordStyle)
        XCTAssertTrue(MeetingMode.record.isRecordStyle)
        XCTAssertFalse(MeetingMode.create.isRecordStyle)
        XCTAssertFalse(MeetingMode.join.isRecordStyle)
        XCTAssertEqual(MeetingMode.stage.shortLabel, "Stage")
        XCTAssertEqual(MeetingMode.allCases.last, .stage)
    }
}
