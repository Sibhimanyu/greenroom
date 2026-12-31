import AppKit
import XCTest

/// Night 4, bar: what rooms must not change for the everyday app.
final class RoomBarEverydayTests: XCTestCase {
    private final class Panel: RoomsPressPanel {
        var allows = false
        var asked = 0
        override var canBecomeKey: Bool { allows && super.canBecomeKey }
        override func makeKey() { asked += 1 }
    }

    /// Never shown: the panel is only asked.
    @MainActor func testAPanelThatCannotBecomeKeyIsNeverMadeKey() {
        let panel = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.needsKeys("menu", true)   // night 5, hands: takeKeys is gone
        XCTAssertEqual(panel.asked, 0)
        panel.allows = true
        panel.needsKeys("menu", true)   // night 5, hands: takeKeys is gone
        XCTAssertEqual(panel.asked, 1)
    }

    func testNothingSharedKeepsACameraError() {
        func after(_ error: String?) -> String? {
            ShareSurfaceRules.errorAfterNothingShared(error, screenPermission: "no screen")
        }
        XCTAssertEqual(after("Couldn\u{2019}t open the camera."), "Couldn\u{2019}t open the camera.")
        XCTAssertNil(after("no screen"))
        XCTAssertNil(after(nil))
    }
}
