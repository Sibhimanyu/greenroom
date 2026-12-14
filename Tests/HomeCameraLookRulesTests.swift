import XCTest

// Spec: studio-recording R68, the camera look on Home's Camera pop-out (tiles, captions, rows).
final class HomeCameraLookRulesTests: XCTestCase {
    typealias R = HomeCameraLookRules

    // Spec: studio-recording R68.1
    func testSelectedTileFollowsTheSetting() {
        XCTAssertNil(R.selected(.normal))
        XCTAssertEqual(R.selected(.blur), .blur)
        XCTAssertEqual(R.selected(.image), .image)
    }

    // Spec: studio-recording R68.1
    func testTapSelectsAndTapAgainTurnsOff() {
        XCTAssertEqual(R.tapped(.blur, current: .normal), .blur)
        XCTAssertEqual(R.tapped(.image, current: .blur), .image)
        XCTAssertEqual(R.tapped(.blur, current: .blur), .normal)
        XCTAssertEqual(R.tapped(.image, current: .image), .normal)
    }

    // Spec: studio-recording R68.1
    func testThereAreOnlyTwoTilesAndNoNoneTile() {
        XCTAssertEqual(R.Tile.allCases.map(\.title), ["Blur", "Image"])
    }

    // Spec: studio-recording R68.2
    func testPicturesShowOnlyForImage() {
        XCTAssertTrue(R.showsPictures(.image))
        XCTAssertFalse(R.showsPictures(.blur))
        XCTAssertFalse(R.showsPictures(.normal))
    }

    // Spec: studio-recording R68.3
    func testCaptionByMode() {
        XCTAssertTrue(R.caption(recordMode: false, mode: .one).contains("Everyone in the meeting"))
        XCTAssertTrue(R.caption(recordMode: false, mode: .one).contains("Cutout always uses your plain camera"))
        let record = R.caption(recordMode: true, mode: .one)
        XCTAssertEqual(record, "The recording shows this background.")
        XCTAssertFalse(record.lowercased().contains("meeting"))
        XCTAssertFalse(R.caption(recordMode: true, mode: .two).lowercased().contains("meeting"))
        XCTAssertTrue(R.caption(recordMode: true, mode: .two).hasSuffix("first camera."))
        XCTAssertFalse(R.caption(recordMode: false, mode: .auto).contains("first camera"))
    }

    // Spec: studio-recording R68.5
    func testHiddenWithCameraOff() {
        XCTAssertFalse(R.showsSection(cameraOff: true))
        XCTAssertTrue(R.showsSection(cameraOff: false))
    }

    // Spec: studio-recording R68.4
    func testSlotsAndMissingPicture() {
        XCTAssertEqual(R.slots(customChosen: false, customFileExists: false).count, CameraBackgroundPreset.allCases.count)
        XCTAssertEqual(R.slots(customChosen: false, customFileExists: true).last, .yours(exists: true))
        XCTAssertEqual(R.slots(customChosen: true, customFileExists: false).last, .yours(exists: false))
        XCTAssertTrue(R.isSelected(.preset("ocean"), choice: "ocean"))
        XCTAssertFalse(R.isSelected(.preset("ocean"), choice: "forest"))
        XCTAssertTrue(R.isSelected(.yours(exists: false), choice: "custom-1700000000"))
    }
}
