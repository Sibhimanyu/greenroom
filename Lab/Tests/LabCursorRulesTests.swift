import AppKit
import XCTest

final class LabCursorRulesTests: XCTestCase {
    func testOverThePicture() {
        XCTAssertEqual(LabCursorRules.cursor(.view, overPicture: true), .arrow)
        XCTAssertEqual(LabCursorRules.cursor(.control(captured: true), overPicture: true), .hidden)
        XCTAssertEqual(LabCursorRules.cursor(.control(captured: false), overPicture: true), .arrow)
        XCTAssertEqual(LabCursorRules.cursor(.draw, overPicture: true), .crosshair)
        XCTAssertEqual(LabCursorRules.cursor(.pointer, overPicture: true), .dot)
    }

    func testOffThePictureAndOverHostControls() {
        for mode in [LabCursorRules.Mode.view, .control(captured: true), .draw, .pointer] {
            XCTAssertEqual(LabCursorRules.cursor(mode, overPicture: false), .arrow)
            XCTAssertEqual(LabCursorRules.cursor(mode, overPicture: true, overHostUI: true), .arrow)
            XCTAssertEqual(LabCursorRules.cursor(mode, overPicture: true, overHostUI: true, overButton: true), .pointingHand)
        }
    }

    func testBarsHideOnceAndComeBackAsTheyWere() {
        var state = LabPresentationState()
        XCTAssertNil(state.restore())
        let before: NSApplication.PresentationOptions = [.autoHideDock]
        let hidden = state.hide(current: before)
        XCTAssertEqual(hidden, [.hideDock, .hideMenuBar])
        XCTAssertEqual(state.hide(current: hidden), hidden)   // key again: the first saved value is kept
        XCTAssertEqual(state.restore(), before)
        XCTAssertNil(state.restore())
        XCTAssertEqual(state.hide(current: []), [.hideDock, .hideMenuBar])
        XCTAssertEqual(state.restore(), [])
    }
}
