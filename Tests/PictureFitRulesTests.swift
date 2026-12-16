import XCTest

// Spec: studio-recording R55, a portrait camera is never cropped to fill a wide box.
final class PictureFitRulesTests: XCTestCase {
    // Spec: studio-recording R55.1
    func testSameShapeFills() {
        XCTAssertEqual(PictureFitRules.way(source: CGSize(width: 1280, height: 720), box: CGSize(width: 1920, height: 1080), wantsFill: true), .fill)
        XCTAssertEqual(PictureFitRules.way(source: CGSize(width: 640, height: 480), box: CGSize(width: 1920, height: 1080), wantsFill: true), .fill)
    }

    // Spec: studio-recording R55.1
    func testPortraitInAWideBoxIsShownWholeOverItsOwnBlur() {
        XCTAssertEqual(PictureFitRules.way(source: CGSize(width: 720, height: 1280), box: CGSize(width: 1920, height: 1080), wantsFill: true), .fitOverBlur)
        XCTAssertEqual(PictureFitRules.way(source: CGSize(width: 1920, height: 1080), box: CGSize(width: 540, height: 960), wantsFill: true), .fitOverBlur)
    }

    // Spec: studio-recording R55.1 (owner 2026-12-16: Stage layouts should fill the frame)
    func testWideCameraFillsTallAndSquarishBoxesByCroppingTheSides() {
        let camera = CGSize(width: 1920, height: 1080)
        XCTAssertEqual(PictureFitRules.sideCropTolerance, 2.4)
        XCTAssertEqual(PictureFitRules.way(source: camera, box: CGSize(width: 486, height: 483), wantsFill: true), .fill)
        XCTAssertEqual(PictureFitRules.way(source: camera, box: CGSize(width: 820, height: 1004), wantsFill: true), .fill)
        XCTAssertEqual(PictureFitRules.way(source: camera, box: CGSize(width: 744, height: 1003), wantsFill: true), .fill)
        XCTAssertEqual(PictureFitRules.way(source: camera, box: CGSize(width: 520, height: 1003), wantsFill: true), .fitOverBlur)
    }

    // Spec: studio-recording R55.2
    func testScreensStayFit() {
        XCTAssertEqual(PictureFitRules.way(source: CGSize(width: 720, height: 1280), box: CGSize(width: 1920, height: 1080), wantsFill: false), .fit)
        XCTAssertEqual(PictureFitRules.way(source: CGSize(width: 1920, height: 1080), box: CGSize(width: 1920, height: 1080), wantsFill: false), .fit)
    }

    // Spec: studio-recording R55.1
    func testEmptySizesNeverCrash() {
        XCTAssertEqual(PictureFitRules.way(source: .zero, box: CGSize(width: 10, height: 10), wantsFill: true), .fill)
    }

    // Spec: studio-recording R61.9
    func testScreensFillWhenCloseInShapeElseShowWholeOverBlur() {
        let box = CGSize(width: 1920, height: 1080)
        XCTAssertEqual(PictureFitRules.screenFillTolerance, 1.02)
        XCTAssertEqual(PictureFitRules.screenWay(source: CGSize(width: 16, height: 9), box: box), .fill)
        XCTAssertEqual(PictureFitRules.screenWay(source: CGSize(width: 16, height: 10), box: box), .fitOverBlur, "never cropped")
        XCTAssertEqual(PictureFitRules.screenWay(source: CGSize(width: 3, height: 2), box: box), .fitOverBlur)
        XCTAssertEqual(PictureFitRules.screenWay(source: CGSize(width: 4, height: 3), box: box), .fitOverBlur)
        XCTAssertEqual(PictureFitRules.screenWay(source: CGSize(width: 21, height: 9), box: box), .fitOverBlur)
    }
}
