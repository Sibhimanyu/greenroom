import AppKit
import XCTest

/// Every kind of window of the table is gone in the turn its room is closed. No window is ever shown here: they are
/// stand-ins that write down what they were told.
@MainActor final class RoomsWindowsGoneTests: XCTestCase {
    private final class Window: NSWindow {
        var out = 0
        override func orderOut(_ sender: Any?) { out += 1 }
    }

    func testEveryKindOfTheRoomIsPutAwayAndTheAppsAreLeft() {
        let windows = RoomWindowKind.allCases.map { kind -> (RoomWindowKind, Window) in
            let window = Window(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10), styleMask: .borderless,
                                backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            RoomsWindows.add(window, kind)
            return (kind, window)
        }
        RoomsWindows.roomGone()
        for (kind, window) in windows {
            XCTAssertEqual(window.out, kind.goesWithRoom ? 1 : 0, "\(kind)")
        }
        XCTAssertEqual(RoomWindowKind.allCases.filter { !$0.goesWithRoom }, [.room, .island, .everyday])
    }

    func testNothingOfTheRoomComesBackWhileItCloses() {
        var going = true
        let had = RoomsWindows.roomIsGoing
        RoomsWindows.roomIsGoing = { going }
        defer { RoomsWindows.roomIsGoing = had }
        for kind in RoomWindowKind.allCases {
            let window = Window(contentRect: NSRect(x: 0, y: 0, width: 10, height: 10), styleMask: .borderless,
                                backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            RoomsWindows.add(window, kind)
            XCTAssertEqual(RoomsWindows.mayShow(window), !kind.waitsOutAClosing, "\(kind)")
            going = false
            XCTAssertTrue(RoomsWindows.mayShow(window), "\(kind)")
            going = true
        }
        let chat = RoomsWindows.panel(.sharedPanel, contentRect: NSRect(x: 0, y: 0, width: 10, height: 10),
                                      styleMask: .borderless)
        chat.orderFrontRegardless()
        chat.makeKeyAndOrderFront(nil)
        chat.order(.above, relativeTo: 0)
        XCTAssertFalse(chat.isVisible)
    }
}
