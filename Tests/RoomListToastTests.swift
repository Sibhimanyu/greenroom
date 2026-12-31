//
//  RoomListToastTests.swift
//
//  The one short message at the bottom of the rooms page.
//

import XCTest

final class RoomListToastTests: XCTestCase {
    private func list(_ change: (inout RoomsList) -> Void) -> RoomsList {
        var list = RoomsList(next: RoomsNext(room: SavedRoom(name: "R"), when: "", setUp: "", tags: []))
        change(&list)
        return list
    }

    private let gone = RoomsDeleted(id: UUID(), name: "Book Reading")

    func testOneThingToDoAtMost() {
        let deleted = RoomListToast.current(list { $0.justDeleted = gone })
        XCTAssertEqual(deleted?.text, "Book Reading was deleted.")
        XCTAssertEqual(deleted?.button, "Bring back")
        XCTAssertEqual(deleted?.stays, false)
        XCTAssertEqual(RoomListToast.current(list { $0.savedWords = "Saved" })?.button, "Watch")
        XCTAssertNil(RoomListToast.current(list { $0.message = "Copied." })?.button)
        XCTAssertNil(RoomListToast.current(list { _ in }))
    }

    func testWhatNeedsAnAnswerStays() {
        let failed = RoomListToast.current(list {
            $0.savedWords = "Not saved"; $0.savedFailed = true; $0.savedShowID = "/a"; $0.justDeleted = gone
        })
        XCTAssertEqual(failed?.press, .showFile("/a"))
        XCTAssertEqual(failed?.stays, true)
        XCTAssertEqual(RoomListToast.current(list { $0.message = RoomListToast.notSaved })?.stays, true)
    }

    func testANewOneTakesTheOldOnesPlace() {
        let saved = list { $0.savedWords = "Saved" }
        let both = list { $0.savedWords = "Saved"; $0.message = "Copied." }
        XCTAssertEqual(RoomListToast.replaced(saved, both), [.saved])
        XCTAssertEqual(RoomListToast.replaced(both, both), [])
        XCTAssertEqual(RoomListToast.replaced(both, saved), [])
        let failed = list { $0.savedWords = "Not saved"; $0.savedFailed = true }
        var after = failed
        after.message = "Copied."
        XCTAssertEqual(RoomListToast.replaced(failed, after), [], "it waits for its answer")
    }
}
