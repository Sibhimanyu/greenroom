import AppKit
import XCTest

/// The rule for panels over other apps: only something that needs keys takes them, and gives them back.
@MainActor final class RoomPanelKeysTests: XCTestCase {
    /// Never on screen: what would be asked of AppKit is only noted.
    private final class Stub: RoomsPressPanel {
        var key = false
        var shown = true
        var asked: [String] = []
        override var isKeyWindow: Bool { key }
        override var isVisible: Bool { shown }
        override func makeKey() { key = true; asked.append("key") }
        override func orderOut(_ sender: Any?) { super.orderOut(sender); key = false; asked.append("out") }
        override func orderFrontRegardless() { asked.append("front") }
    }

    private func panel() -> Stub {
        Stub(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
    }

    func testAPlainPanelNeverTakesTheKeyboard() {
        XCTAssertFalse(panel().canBecomeKey)
    }

    func testAMenuTakesItAndClosingGivesItBack() {
        let panel = panel()
        panel.needsKeys("menu", true)
        XCTAssertTrue(panel.canBecomeKey)
        XCTAssertEqual(panel.asked, ["key"])
        panel.needsKeys("menu", false)
        XCTAssertEqual(panel.asked, ["key", "out", "front"])
        XCTAssertFalse(panel.canBecomeKey)
    }

    func testItKeepsItWhileAnotherThingIsOpen() {
        let panel = panel()
        panel.needsKeys("more", true)
        panel.needsKeys("menu", true)
        panel.needsKeys("more", false)
        XCTAssertEqual(panel.asked, ["key"])
    }

    /// The bar was hidden first (the room opened): it is not brought back.
    func testAHiddenPanelStaysHidden() {
        let panel = panel()
        panel.needsKeys("menu", true)
        panel.shown = false
        panel.needsKeys("menu", false)
        XCTAssertEqual(panel.asked, ["key"])
    }

    func testClosingWhatNeverAskedDoesNothing() {
        let panel = panel()
        panel.needsKeys("menu", false)
        XCTAssertEqual(panel.asked, [])
    }
}
