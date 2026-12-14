import XCTest

final class PictureLookTests: XCTestCase {
    // Spec: R71 — one rounding rule at every size: a 1080p corner box and a thumbnail box of the same shape round alike.
    func testTheCornerRadiusScalesWithTheBox() {
        XCTAssertEqual(PictureLook.cornerRadius(box: CGSize(width: 480, height: 270)), 27, accuracy: 0.001)
        XCTAssertEqual(PictureLook.cornerRadius(box: CGSize(width: 48, height: 27)), 2.7, accuracy: 0.001)
        XCTAssertEqual(PictureLook.cornerRadius(box: CGSize(width: 480, height: 270), flush: true), 0)
    }

    // Spec: R71 — the border is 3 px on a 1080-high picture and scales with it.
    func testTheBorderScalesWithThePicture() {
        XCTAssertEqual(PictureLook.borderWidth(canvasHeight: 1080), 3, accuracy: 0.001)
        XCTAssertEqual(PictureLook.borderWidth(canvasHeight: 2160), 6, accuracy: 0.001)
        XCTAssertEqual(PictureLook.borderWidth(canvasHeight: 180), 1, accuracy: 0.001)
        XCTAssertEqual(PictureLook.borderWidthUnclamped(canvasHeight: 180), 0.5, accuracy: 0.001)
    }

    // Spec: R71 — the backdrop is Ink, and the corner camera is the standard one.
    func testOneBackdropAndOneCorner() {
        XCTAssertTrue(PictureLook.backdrop == ShotColour.ink.rgb)
        XCTAssertEqual(PictureLook.cornerCamera, ShotStandard.cornerCamera)
    }
}
