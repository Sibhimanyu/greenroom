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
        XCTAssertTrue(R.caption(session: .meeting, mode: .one).contains("Everyone in the meeting"))
        XCTAssertTrue(R.caption(session: .meeting, mode: .one).contains("Cutout always uses your plain camera"))
        let record = R.caption(session: .record, mode: .one)
        XCTAssertEqual(record, "The recording shows this background.")
        XCTAssertFalse(record.lowercased().contains("meeting"))
        XCTAssertFalse(R.caption(session: .record, mode: .two).lowercased().contains("meeting"))
        XCTAssertTrue(R.caption(session: .record, mode: .two).hasSuffix("first camera."))
        XCTAssertFalse(R.caption(session: .meeting, mode: .auto).contains("first camera"))
    }

    // Spec: studio-recording R68.5
    func testHiddenWithCameraOff() {
        XCTAssertFalse(R.showsSection(cameraOff: true))
        XCTAssertTrue(R.showsSection(cameraOff: false))
    }

    // Spec: studio-recording R68.4
    func testSlotsAndMissingPicture() {
        XCTAssertEqual(R.slots(customChosen: false, customFileExists: false).count, CameraBackgroundPreset.offered.count)
        XCTAssertEqual(R.slots(customChosen: false, customFileExists: true).last, .yours(exists: true))
        XCTAssertEqual(R.slots(customChosen: true, customFileExists: false).last, .yours(exists: false))
        let ocean = CameraBackgroundPreset.shown("ocean")
        XCTAssertTrue(R.isSelected(.preset(ocean), choice: "ocean"))
        XCTAssertFalse(R.isSelected(.preset(ocean), choice: "forest"))
        XCTAssertTrue(R.isSelected(.yours(exists: false), choice: "custom-1700000000"))
    }

    func testTheEverydayAppKeepsItsFiveAndRoomsHasNineOfItsOwn() {
        XCTAssertEqual(CameraBackgroundPreset.offered(rooms: false).map(\.rawValue), ["studio", "sunset", "ocean", "forest", "slate"])
        XCTAssertEqual(CameraBackgroundPreset.offered(rooms: false).map(\.fileName),
                       ["bg-1-studio", "bg-2-sunset", "bg-3-ocean", "bg-4-forest", "bg-5-slate"])
        XCTAssertEqual(CameraBackgroundPreset.offered(rooms: true).map(\.label),
                       ["Green room", "Wood wall", "Bookshelves", "Brick wall", "Terracotta wall", "Garden window",
                        "Plant wall", "Meeting room", "Blue room"])
        XCTAssertEqual(CameraBackgroundPreset.offered(rooms: true).first?.fileName, "bg-greenroom")
    }

    func testRoomsShowsASavedEverydayPictureAsOneOfItsOwn() {
        for (saved, shown) in [("studio", "bg-greenroom"), ("sunset", "bg-terracotta"), ("ocean", "bg-blue"), ("forest", "bg-plants"),
                               ("slate", "bg-meeting"), ("bg-brick", "bg-brick"), ("custom-1", "custom-1")] {
            XCTAssertEqual(CameraBackgroundPreset.shown(saved, rooms: true), shown)
            XCTAssertEqual(CameraBackgroundPreset.shown(saved, rooms: false), saved)
        }
    }
}
