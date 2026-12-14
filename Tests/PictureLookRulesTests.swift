import XCTest

// Spec: studio-recording R71 (previews): every SwiftUI drawing of a picture (Home previews, scene editor, thumbnails,
// scene cards) reads the one look through `PictureLookRules`.
final class PictureLookRulesTests: XCTestCase {
    private let canvas = CGSize(width: 1600, height: 900)

    func testAFlushBoxIsSquareWithoutBorder() {
        let look = PictureLookRules.boxLook(rect: UnitRect(x: 0, y: 0, w: 1, h: 1), canvas: canvas)
        XCTAssertEqual(look.radius, 0)
        XCTAssertEqual(look.borderWidth, 0)
    }

    func testABoxInsideTheCanvasIsRoundedByItsOwnSizeAndFramedByTheCanvasHeight() {
        let r = ShotStandard.cornerCamera
        let look = PictureLookRules.boxLook(rect: r, canvas: canvas)
        let box = CGSize(width: r.w * 1600, height: r.h * 900)
        XCTAssertEqual(look.radius, PictureLook.cornerRadius(box: box), accuracy: 0.001)
        XCTAssertGreaterThan(look.radius, 0)
        XCTAssertEqual(look.borderWidth, PictureLook.borderWidthUnclamped(canvasHeight: 900), accuracy: 0.001)
    }

    func testTheSameBoxHasTheSameLookScaledAtAnyPictureSize() {
        let r = UnitRect(x: 0.1, y: 0.1, w: 0.4, h: 0.4)
        let big = PictureLookRules.boxLook(rect: r, canvas: CGSize(width: 1920, height: 1080))
        let small = PictureLookRules.boxLook(rect: r, canvas: CGSize(width: 192, height: 108))
        XCTAssertEqual(big.radius / small.radius, 10, accuracy: 0.001)
        XCTAssertEqual(big.borderWidth / small.borderWidth, 10, accuracy: 0.001)
    }

    func testAnOverlayBoxIsSquareWithoutBorder() {
        let look = PictureLookRules.boxLook(rect: UnitRect(x: 0.1, y: 0.1, w: 0.3, h: 0.3), canvas: canvas, overlay: true)
        XCTAssertEqual(look.radius, 0)
        XCTAssertEqual(look.borderWidth, 0)
    }

    func testCameraOfOtherShapeIsFitOverBlurNeverBars() {
        XCTAssertEqual(PictureLookRules.way(.camera, source: CGSize(width: 1920, height: 1080), box: CGSize(width: 320, height: 180)), .fill)
        XCTAssertEqual(PictureLookRules.way(.camera, source: CGSize(width: 1080, height: 1920), box: CGSize(width: 320, height: 180)), .fitOverBlur)
    }

    func testScreenOfOtherShapeIsFitOverBlur() {
        XCTAssertEqual(PictureLookRules.way(.screen, source: CGSize(width: 1440, height: 900), box: CGSize(width: 700, height: 394)), .fitOverBlur)
        XCTAssertEqual(PictureLookRules.way(.screen, source: CGSize(width: 1920, height: 1080), box: CGSize(width: 700, height: 394)), .fill)
    }
}
