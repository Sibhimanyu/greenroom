//
//  LabMenuTests.swift
//
//  Lab's menu in a window that is never put on screen: keys, pages, one at a time, and that a tester's computer gets
//  nothing while it is up (the capture view gives up the keyboard and takes it back).
//
import AppKit
import SwiftUI
import XCTest

@MainActor
final class LabMenuTests: XCTestCase {
    private var window: NSWindow!
    private var button: NSView!

    override func setUp() async throws {
        _ = NSApplication.shared
        window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        button = NSView(frame: CGRect(x: 20, y: 540, width: 60, height: 30))
        window.contentView?.addSubview(button)
    }

    override func tearDown() async throws {
        LabMenus.shared.close()
        window.close()
    }

    private func show(_ rows: [LabMenuRow], closed: @escaping () -> Void = {}) {
        LabMenus.shared.show(name: "Test", content: .rows { rows }, from: button.bounds, of: button, closed: closed)
    }

    private func press(_ code: UInt16, _ characters: String = "") {
        LabMenus.shared.key(code: code, characters: characters)
    }

    func testKeysPagesAndEscape() {
        var picked: [String] = [], closes = 0
        show([LabMenuRow("Open") { picked.append("Open") }, .page("Power") { [LabMenuRow("Lock") { picked.append("Lock") }] }]) { closes += 1 }
        XCTAssertTrue(LabMenus.shared.isOpen(in: window))
        press(125); press(125)                       // Power
        press(124)                                   // into it
        XCTAssertEqual(LabMenus.shared.rows().map(\.title), ["Lock"])
        XCTAssertEqual(LabMenus.shared.lit, "Lock")
        press(53)                                    // Escape goes back first
        XCTAssertEqual(LabMenus.shared.lit, "Power")
        XCTAssertEqual(closes, 0)
        press(31, "o"); press(36)
        XCTAssertEqual(picked, ["Open"])
        XCTAssertEqual(closes, 1)
        XCTAssertNil(LabMenus.shared.open)
    }

    func testASwitchStaysAndASliderMoves() {
        var on = false, level = 0.5
        show([.toggle("Keep awake", isOn: false) { on = $0 }, .level("Volume", value: 0.5) { value, _ in level = value }])
        press(125); press(36)
        XCTAssertTrue(on)
        XCTAssertNotNil(LabMenus.shared.open)
        press(125); press(124)
        XCTAssertEqual(level, 0.6, accuracy: 0.001)
    }

    func testOneAtATime() {
        var first = 0
        show([LabMenuRow("A")]) { first += 1 }
        show([LabMenuRow("B")])
        XCTAssertEqual(first, 1)
        XCTAssertEqual(LabMenus.shared.rows().map(\.title), ["B"])
        XCTAssertEqual(window.contentView?.superview?.subviews.filter { String(describing: type(of: $0)).contains("LabMenuHost") }.count, 1)
    }

    func testTheTesterGetsNothingWhileItIsUp() throws {
        let capture = LabControlCaptureView(frame: window.contentView!.bounds)
        var sent: [LabControlInput] = []
        capture.onInput = { sent.append($0) }
        capture.isKey = { _ in true }
        window.contentView?.addSubview(capture)
        capture.startCapture()
        XCTAssertTrue(capture.isCaptured)

        show([LabMenuRow("A")])
        XCTAssertFalse(capture.isCaptured)
        XCTAssertFalse(window.firstResponder === capture)
        // A press or a scroll anywhere lands on the menu's layer, not on the picture.
        let frame = try XCTUnwrap(window.contentView?.superview)
        let hit = try XCTUnwrap(frame.hitTest(CGPoint(x: 400, y: 300)))
        XCTAssertFalse(hit === capture)
        XCTAssertTrue(String(describing: type(of: hit)).contains("LabMenu") || hit.isDescendant(of: frame.subviews.last!))
        XCTAssertTrue(sent.isEmpty)

        LabMenus.shared.close()
        XCTAssertTrue(capture.isCaptured)
        XCTAssertTrue(window.firstResponder === capture)
        capture.tearDown()
    }

    func testEmptyRowsOpenNothing() {
        show([])
        XCTAssertNil(LabMenus.shared.open)
    }
}
