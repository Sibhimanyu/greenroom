import AppKit
import XCTest
@testable import Greenroom_Lab

/// Dragging (CR45): press, moves in order, the last one before the release, also past the picture's edge.
@MainActor
final class LabDragTests: XCTestCase {
    private func event(_ type: NSEvent.EventType, _ x: Double, _ y: Double, t: Double, clicks: Int = 1) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: y), modifierFlags: [], timestamp: t, windowNumber: 0, context: nil,
                           eventNumber: 0, clickCount: clicks, pressure: 1)!
    }

    private func view() -> (LabControlCaptureView, () -> [LabControlInput]) {
        final class Sent { var all: [LabControlInput] = [] }
        let sent = Sent()
        let view = LabControlCaptureView()
        view.frame = CGRect(x: 0, y: 0, width: 100, height: 100)
        view.onInput = { sent.all.append($0) }
        view.startCapture()
        return (view, { sent.all })
    }

    private func words(_ input: LabControlInput) -> String {
        switch input {
        case .move(let x, _): return "move \(Int((x * 100).rounded()))"
        case .button(let x, _, _, let action): return "\(action) \(Int((x * 100).rounded()))"
        default: return "other"
        }
    }

    func testTheLastMoveGoesBeforeTheReleaseAndStaysAtTheEdge() {
        let (view, sent) = view()
        view.mouseDown(with: event(.leftMouseDown, 10, 50, t: 1))
        view.mouseDragged(with: event(.leftMouseDragged, 30, 50, t: 1.5))
        view.mouseDragged(with: event(.leftMouseDragged, 60, 50, t: 1.5001))   // too soon to send
        view.mouseUp(with: event(.leftMouseUp, 250, 50, t: 1.5002))
        XCTAssertEqual(sent().map(words), ["down 10", "move 30", "move 100", "up 100"])
    }

    func testEachPressAndReleaseOfATripleClickIsSent() {
        let (view, sent) = view()
        for n in 1...3 {
            view.mouseDown(with: event(.leftMouseDown, 40, 50, t: Double(n), clicks: n))
            view.mouseUp(with: event(.leftMouseUp, 40, 50, t: Double(n) + 0.05, clicks: n))
        }
        XCTAssertEqual(sent().map(words), ["down 40", "up 40", "down 40", "up 40", "down 40", "up 40"])
    }
}
