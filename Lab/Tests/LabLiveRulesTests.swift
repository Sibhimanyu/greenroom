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

    func testFullScreenOpensViewingAndFollowsControlBothWays() {
        XCTAssertNil(LabFullScreenRules.openBlockReason(name: "Mac", connected: true, hasScreen: true, inControl: false), "no need to take control")
        XCTAssertNil(LabFullScreenRules.openBlockReason(name: "Mac", connected: false, hasScreen: false, inControl: true))
        XCTAssertEqual(LabFullScreenRules.openBlockReason(name: "Mac", connected: false, hasScreen: true, inControl: false), "Mac is not connected.")
        XCTAssertNotNil(LabFullScreenRules.openBlockReason(name: "Mac", connected: true, hasScreen: false, inControl: false))

        let view = LabFullScreenRules.mode(inControl: false, pending: false)
        let asking = LabFullScreenRules.mode(inControl: false, pending: true)
        let control = LabFullScreenRules.mode(inControl: true, pending: false)
        XCTAssertEqual([view, asking, control], [.view, .asking, .control])
        XCTAssertNil(LabFullScreenRules.captureChange(from: view, to: asking))
        XCTAssertEqual(LabFullScreenRules.captureChange(from: asking, to: control), true)
        XCTAssertEqual(LabFullScreenRules.captureChange(from: view, to: control), true)
        XCTAssertNil(LabFullScreenRules.captureChange(from: control, to: control))
        XCTAssertEqual(LabFullScreenRules.captureChange(from: control, to: view), false)
        XCTAssertNil(LabFullScreenRules.captureChange(from: asking, to: view), "refused")
    }

    func testKeysWhileViewingInFullScreen() {
        func key(_ letter: String = "", escape: Bool = false, chord: Bool = false, command: Bool = false, drawing: Bool = false) -> LabViewKey {
            LabFullScreenRules.viewKey(escape: escape, fullScreenChord: chord, commandOrControl: command, letter: letter, drawing: drawing)
        }
        XCTAssertEqual(key("p"), .pointer)
        XCTAssertEqual(key("D"), .draw)
        XCTAssertEqual(key("a"), .drop)
        XCTAssertEqual(key("p", drawing: true), .pass)
        XCTAssertEqual(key("z", command: true), .pass)
        XCTAssertEqual(key(" "), .talk)
        XCTAssertEqual(key("M"), .listen)
        XCTAssertEqual(key(" ", drawing: true), .talk, "no pen has these keys")
        XCTAssertEqual(key("m", drawing: true), .listen)
        XCTAssertEqual(key("m", command: true), .pass, "Minimize")
        XCTAssertEqual(key(escape: true, drawing: true), .escape)
        XCTAssertEqual(key("f", chord: true, command: true), .exit)
    }

    func testEndingOrRefusingControlLeavesFullScreenAndFIsFullScreen() {
        XCTAssertTrue(LabFullScreenRules.closes(from: .control, to: .view))
        XCTAssertTrue(LabFullScreenRules.closes(from: .asking, to: .view))
        XCTAssertFalse(LabFullScreenRules.closes(from: .view, to: .asking))
        XCTAssertFalse(LabFullScreenRules.closes(from: .view, to: .view))
        XCTAssertEqual(LabFullScreenRules.viewKey(escape: false, fullScreenChord: false, commandOrControl: false, letter: "f", drawing: false), .exit)
        XCTAssertEqual(LabFullScreenRules.viewKey(escape: false, fullScreenChord: false, commandOrControl: false, letter: "l", drawing: false), .pointer)
    }
}
