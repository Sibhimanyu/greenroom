import XCTest

// Spec: studio-recording R61, Record mode: pieces arranged on the live preview.
final class RecordArrangementRulesTests: XCTestCase {
    private let one = RecordCombo(twoCameras: false, screen: false)
    private let two = RecordCombo(twoCameras: true, screen: false)
    private let screenOne = RecordCombo(twoCameras: false, screen: true)
    private let screenTwo = RecordCombo(twoCameras: true, screen: true)
    private let full = UnitRect(x: 0, y: 0, w: 1, h: 1)

    // Spec: studio-recording R61.1
    func testPiecesAreBackToFrontWithTheScreenFirst() {
        XCTAssertEqual(one.pieces, [.camera1])
        XCTAssertEqual(two.pieces, [.camera1, .camera2])
        XCTAssertEqual(screenOne.pieces, [.screen, .camera1])
        XCTAssertEqual(screenTwo.pieces, [.screen, .camera1, .camera2])
        XCTAssertEqual(RecordPiece.camera1.title, "Camera 1")
        XCTAssertEqual(RecordPiece.camera2.title, "Camera 2")
        XCTAssertEqual(RecordPiece.screen.title, "Screen")
    }

    // Spec: studio-recording R61.1, R61.7
    func testTheComboFollowsThePlanTheSecondCameraAndSharing() {
        func combo(_ plan: CameraPictureRules.Plan, _ second: Bool, _ sharing: Bool) -> RecordCombo {
            RecordArrangementRules.combo(cameraPlan: plan, secondCameraAvailable: second, sharing: sharing)
        }
        XCTAssertEqual(combo(.one, true, false), one)
        XCTAssertEqual(combo(.auto, true, false), one, "Auto-switch is one camera piece")
        XCTAssertEqual(combo(.two(.sideBySide), true, false), two)
        XCTAssertEqual(combo(.two(.corner), true, true), screenTwo)
        XCTAssertEqual(combo(.two(.sideBySide), false, true), screenOne, "Two with no second camera is one")
        XCTAssertEqual(combo(.one, false, true), screenOne)
    }

    // Spec: studio-recording R61.3
    func testStartingArrangements() {
        let m = ShotStandard.margin, g = ShotStandard.gap
        XCTAssertEqual(RecordArrangementRules.defaults(one), [.camera1: full])
        // R85 (intended change: was two full-height halves 0.5 x 1): two 16:9 boxes side by side, centred.
        let pair = ShotStandard.row(count: 2)
        XCTAssertEqual(RecordArrangementRules.defaults(two), [.camera1: pair[0], .camera2: pair[1]])
        XCTAssertEqual(RecordArrangementRules.defaults(screenOne), [.screen: full, .camera1: ShotStandard.cornerCamera])
        let d = RecordArrangementRules.defaults(screenTwo)
        XCTAssertEqual(d[.screen], full)
        let c1 = d[.camera1]!, c2 = d[.camera2]!
        XCTAssertEqual(c2, ShotStandard.cornerCamera)
        XCTAssertEqual(c1.y, c2.y, accuracy: 1e-9)
        XCTAssertEqual(c1.w, c2.w, accuracy: 1e-9)
        XCTAssertEqual(c2.x - c1.maxX, g, accuracy: 1e-9, "the standard gap between")
        XCTAssertLessThanOrEqual(c2.maxX, 1 - m + 0.01)
        XCTAssertLessThan(c1.maxX, c2.x)
    }

    // Spec: studio-recording R61.4
    func testEachComboRemembersItsOwnPlace() {
        let moved = UnitRect(x: 0.1, y: 0.1, w: 0.3, h: 0.3)
        let a = RecordArrangement().setting(.camera1, moved, screenOne)
        XCTAssertEqual(a.rects(for: screenOne)[.camera1], moved)
        XCTAssertEqual(a.rects(for: screenTwo)[.camera1], RecordArrangementRules.defaults(screenTwo)[.camera1])
        XCTAssertEqual(a.rects(for: one)[.camera1], full)
        XCTAssertEqual(a.rects(for: screenOne)[.screen], full, "an untouched piece keeps its default")
    }

    // Spec: studio-recording R61.4
    func testResetPutsOnlyTheCurrentComboBack() {
        let moved = UnitRect(x: 0.1, y: 0.1, w: 0.3, h: 0.3)
        var a = RecordArrangement().setting(.camera1, moved, screenOne).setting(.camera1, moved, two)
        a = a.resetting(screenOne)
        XCTAssertEqual(a.rects(for: screenOne), RecordArrangementRules.defaults(screenOne))
        XCTAssertEqual(a.rects(for: two)[.camera1], moved)
        XCTAssertFalse(a.differsFromDefaults(screenOne))
        XCTAssertTrue(a.differsFromDefaults(two))
    }

    // Spec: studio-recording R61.4
    func testDifferingFromDefaultsIgnoresASavedDefault() {
        let a = RecordArrangement().setting(.camera1, ShotStandard.cornerCamera, screenOne)
        XCTAssertFalse(a.differsFromDefaults(screenOne))
    }

    // Spec: studio-recording R61.4
    func testSavesAndLoadsAsJSON() throws {
        let a = RecordArrangement().setting(.camera2, UnitRect(x: 0.2, y: 0.2, w: 0.3, h: 0.3), screenTwo)
        let back = try JSONDecoder().decode(RecordArrangement.self, from: JSONEncoder().encode(a))
        XCTAssertEqual(back, a)
        XCTAssertEqual(back.cameraOnTop(for: screenTwo), .camera2)
        // An empty or older object still loads.
        XCTAssertEqual(try JSONDecoder().decode(RecordArrangement.self, from: Data("{}".utf8)), RecordArrangement())
    }

    // Spec: studio-recording R61.7
    func testAPieceDraggedToTheEdgeIsClamped() {
        let a = RecordArrangement().setting(.camera1, UnitRect(x: 0.95, y: -0.2, w: 0.4, h: 0.3), screenOne)
        let r = a.rects(for: screenOne)[.camera1]!
        XCTAssertEqual(r.maxX, 1, accuracy: 1e-9)
        XCTAssertEqual(r.y, 0, accuracy: 1e-9)
        let tiny = RecordArrangement().setting(.camera1, UnitRect(x: 0.2, y: 0.2, w: 0.001, h: 0.001), screenOne)
        XCTAssertGreaterThanOrEqual(tiny.rects(for: screenOne)[.camera1]!.w, ShotBox.minimum)
    }

    // Spec: studio-recording R61.5
    func testTheLastTouchedCameraIsOnTopAndTheScreenStaysAtTheBack() {
        var a = RecordArrangement()
        XCTAssertEqual(a.drawOrder(screenTwo), [.screen, .camera1, .camera2])
        a = a.setting(.camera1, UnitRect(x: 0.2, y: 0.2, w: 0.3, h: 0.3), screenTwo)
        XCTAssertEqual(a.drawOrder(screenTwo), [.screen, .camera2, .camera1])
        a = a.setting(.screen, full, screenTwo)
        XCTAssertEqual(a.drawOrder(screenTwo), [.screen, .camera2, .camera1], "touching the screen changes nothing")
        XCTAssertEqual(a.drawOrder(two), [.camera1, .camera2], "another combo keeps its own order")
        XCTAssertEqual(a.cameraOnTop(for: screenTwo), .camera1)
    }

    // Spec: studio-recording R61.1, R61.3
    func testTheDesignHasOneBoxPerPieceWithRecordRoles() {
        let d = RecordArrangementRules.design(combo: screenTwo, arrangement: RecordArrangement())
        XCTAssertEqual(d.boxes.map(\.role), [.share, .mainCamera, .secondCamera])
        XCTAssertEqual(d.boxes[0].rect, full)
        XCTAssertEqual(d.boxes[0].fit, .fit, "the screen is shown whole")
        XCTAssertEqual(d.boxes[1].fit, .fill)
        XCTAssertTrue(ShotStandard.isStandard(d))
        XCTAssertEqual(RecordArrangementRules.design(combo: one, arrangement: RecordArrangement()).boxes.map(\.role), [.mainCamera])
        XCTAssertEqual(RecordArrangementRules.design(combo: screenOne, arrangement: RecordArrangement()).boxes.map(\.role), [.share, .mainCamera])
    }

    // Spec: studio-recording R61.5
    func testTheDesignStacksTheTouchedCameraLast() {
        let a = RecordArrangement().setting(.camera1, UnitRect(x: 0.1, y: 0.1, w: 0.3, h: 0.3), two)
        XCTAssertEqual(RecordArrangementRules.design(combo: two, arrangement: a).boxes.map(\.role), [.secondCamera, .mainCamera])
    }

    // Spec: studio-recording R61.1
    func testTheNewRolesNeedNoMeetingAndDecodeUnderTheirOwnNames() throws {
        XCTAssertTrue(ShotRole.mainCamera.existsWithoutMeeting)
        XCTAssertTrue(ShotRole.secondCamera.existsWithoutMeeting)
        XCTAssertEqual(ShotStandard.layer(.mainCamera), 1)
        let main = try JSONDecoder().decode(ShotRole.self, from: Data("\"mainCamera\"".utf8))
        let second = try JSONDecoder().decode(ShotRole.self, from: Data("\"secondCamera\"".utf8))
        XCTAssertEqual(main, .mainCamera)
        XCTAssertEqual(second, .secondCamera)
        // The legacy names still mean My camera.
        XCTAssertEqual(try JSONDecoder().decode(ShotRole.self, from: Data("\"camera1\"".utf8)), .myCamera)
    }

    // Spec: studio-recording R61.1
    func testEachCameraRoleDrawsItsOwnCameraAndCamera2NeedsNoMeeting() {
        let on = DirectorSources(ownerCameraOn: true)
        XCTAssertEqual(ShotDesignRules.sources(for: .mainCamera, on), [.camera1])
        XCTAssertEqual(ShotDesignRules.sources(for: .mainCamera, DirectorSources()), [], "camera off: no camera piece")
        XCTAssertEqual(ShotDesignRules.sources(for: .secondCamera, on), [.camera2])
    }

    // Spec: studio-recording R60.4, R61.5
    func testACameraIsOverTheScreenOnlyWhenItSitsOverIt() {
        // R115.6: the one rule the drawing uses (`ShotOutlineRules`), asked of the design.
        func shaped(_ combo: RecordCombo) -> Bool {
            ShotOutlineRules.hasShapedCamera(in: RecordArrangementRules.design(combo: combo, arrangement: RecordArrangement()))
        }
        XCTAssertTrue(shaped(screenOne))
        XCTAssertFalse(shaped(one))
    }
}
