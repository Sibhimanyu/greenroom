import XCTest

final class LabLiveRulesTests: XCTestCase {
    func testFullScreenPictureKeepsTheTesterShape() {
        let wide = LabFullScreenRules.pictureRect(aspect: 16.0 / 10, in: CGSize(width: 1920, height: 1080))
        XCTAssertEqual(wide.height, 1080, accuracy: 0.5)
        XCTAssertEqual(wide.width, 1728, accuracy: 0.5)
        XCTAssertEqual(wide.minX, 96, accuracy: 0.5, "black bars left and right")
        // Input maps through that rect: its centre and corners are the tester's.
        let centre = LabControlInputRules.unit(CGPoint(x: 960, y: 540), in: wide)!
        XCTAssertEqual(centre.x, 0.5, accuracy: 0.001); XCTAssertEqual(centre.y, 0.5, accuracy: 0.001)
        let corner = LabControlInputRules.unit(CGPoint(x: wide.maxX, y: wide.maxY), in: wide)!
        XCTAssertEqual(corner.x, 1, accuracy: 0.001); XCTAssertEqual(corner.y, 1, accuracy: 0.001)
    }

    func testTheTopBarAppearsAtTheEdgeAndStaysWhileUnderThePointer() {
        XCTAssertFalse(LabFullScreenRules.showsBar(pointerFromTop: 20, barShown: false))
        XCTAssertTrue(LabFullScreenRules.showsBar(pointerFromTop: 0, barShown: false))
        XCTAssertTrue(LabFullScreenRules.showsBar(pointerFromTop: 30, barShown: true))
        XCTAssertFalse(LabFullScreenRules.showsBar(pointerFromTop: 80, barShown: true))
    }

    func testOnlyControlCommandFIsKeptInFullScreen() {
        XCTAssertTrue(LabControlInputRules.isFullScreenChord(keyCode: 3, modifiers: ["control", "command"]))
        XCTAssertFalse(LabControlInputRules.isFullScreenChord(keyCode: 3, modifiers: ["command"]))
    }
}
