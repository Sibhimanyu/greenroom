import CoreGraphics
import XCTest

/// docs/specs/stage-mode.md S15: the host's own slides.
final class OwnSlideRulesTests: XCTestCase {
    private typealias R = OwnSlideRules

    private let a = R.Item(id: "a", name: "Intro", file: "a.png")
    private let b = R.Item(id: "b", name: "Agenda", file: "b.png")

    func testAcceptsImagesAndPDFsOnly() {
        for e in ["png", "JPG", "jpeg", "HEIC", "heif", "pdf", "PDF"] { XCTAssertTrue(R.accepts(fileExtension: e), e) }
        for e in ["gif", "txt", "key", ""] { XCTAssertFalse(R.accepts(fileExtension: e), e) }
        XCTAssertTrue(R.isPDF(fileExtension: "Pdf"))
        XCTAssertFalse(R.isPDF(fileExtension: "png"))
    }

    func testNamesComeFromTheFileName() {
        XCTAssertEqual(R.baseName(fileName: "Intro.png"), "Intro")
        XCTAssertEqual(R.baseName(fileName: "Opening slide.v2.jpg"), "Opening slide.v2")
        XCTAssertEqual(R.baseName(fileName: ".png"), "Slide")
        XCTAssertEqual(R.baseName(fileName: "  .pdf"), "Slide")
    }

    func testPDFPagesAreNumberedOnlyWhenThereAreSeveral() {
        XCTAssertEqual(R.names(base: "Intro", pages: 1), ["Intro"])
        XCTAssertEqual(R.names(base: "Intro", pages: 3), ["Intro \u{00B7} 1", "Intro \u{00B7} 2", "Intro \u{00B7} 3"])
        XCTAssertEqual(R.names(base: "Intro", pages: 0), ["Intro"])
    }

    func testFitSizeKeepsTheShapeInsideTheProgram() {
        XCTAssertEqual(R.fitSize(page: CGSize(width: 612, height: 792)), CGSize(width: 835, height: 1080))   // portrait
        XCTAssertEqual(R.fitSize(page: CGSize(width: 960, height: 540)), CGSize(width: 1920, height: 1080))
        XCTAssertEqual(R.fitSize(page: CGSize(width: 4000, height: 1000)), CGSize(width: 1920, height: 480))
        XCTAssertEqual(R.fitSize(page: .zero), R.drawBox)
    }

    func testCardsMarkTheOneOnAirAndItsLook() {
        let none = R.cards([a, b], onAir: nil)
        XCTAssertEqual(none.map(\.title), ["Intro", "Agenda"])
        XCTAssertTrue(none.allSatisfy { !$0.onAir && !$0.withCamera })
        let live = R.cards([a, b], onAir: .init(id: "b", withCamera: true))
        XCTAssertEqual(live.map(\.onAir), [false, true])
        XCTAssertEqual(live.map(\.withCamera), [false, true])
    }

    func testLayoutCardsGoQuietWhileASlideIsOnAir() {
        XCTAssertTrue(R.layoutSelected(true, onAir: nil))
        XCTAssertFalse(R.layoutSelected(true, onAir: .init(id: "a", withCamera: false)))
        XCTAssertFalse(R.layoutSelected(false, onAir: nil))
    }

    func testPickingStartsFullAndPickingAgainKeepsTheLook() {
        XCTAssertEqual(R.picking("a", current: nil), .init(id: "a", withCamera: false))
        XCTAssertEqual(R.picking("b", current: .init(id: "a", withCamera: true)), .init(id: "b", withCamera: false))
        XCTAssertEqual(R.picking("a", current: .init(id: "a", withCamera: true)), .init(id: "a", withCamera: true))
    }

    func testCameraOptionTogglesAndDrawsAloneIsTheFullLook() {
        let full = R.OnAir(id: "a", withCamera: false)
        XCTAssertTrue(R.drawsAlone(full))
        let with = R.togglingCamera(full)
        XCTAssertEqual(with, .init(id: "a", withCamera: true))
        XCTAssertFalse(R.drawsAlone(with))
        XCTAssertNil(R.togglingCamera(nil))
        XCTAssertFalse(R.drawsAlone(nil))
    }

    func testRemovingTheOnAirSlideGoesBackToTheLayouts() {
        let r1 = R.removing("a", from: [a, b], onAir: .init(id: "a", withCamera: false))
        XCTAssertEqual(r1.items, [b]); XCTAssertNil(r1.onAir)
        let r2 = R.removing("b", from: [a, b], onAir: .init(id: "a", withCamera: true))
        XCTAssertEqual(r2.items, [a]); XCTAssertEqual(r2.onAir, .init(id: "a", withCamera: true))
    }

    func testAMissingFileDropsItsSlide() {
        XCTAssertEqual(R.keeping([a, b], existing: ["b.png"]), [b])
    }

    func testLookFollowsWhatIsOnAir() {
        XCTAssertEqual(R.look(nil), .off)
        XCTAssertEqual(R.look(.init(id: "a", withCamera: false)), .alone)
        XCTAssertEqual(R.look(.init(id: "a", withCamera: true)), .withCamera)
    }
}
