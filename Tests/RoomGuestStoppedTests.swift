import XCTest

final class RoomGuestStoppedTests: XCTestCase {
    func testSaidAfterFiveSecondsAndGoneWhenItComesBack() {
        var a = GuestArriving()
        a.look(sound: 100, picture: 50, now: 0)
        a.look(sound: 100, picture: 60, now: 4)
        XCTAssertFalse(a.soundStopped)
        a.look(sound: 100, picture: 70, now: 5)
        XCTAssertTrue(a.soundStopped)
        XCTAssertFalse(a.pictureStopped)
        a.look(sound: 101, picture: 70, now: 6)
        XCTAssertFalse(a.soundStopped)
    }

    func testMutedOrNeverArrivedIsNeverStopped() {
        var a = GuestArriving()
        a.look(sound: 100, picture: nil, now: 0)
        a.look(sound: nil, picture: nil, now: 60)
        a.look(sound: 100, picture: nil, now: 61)
        XCTAssertFalse(a.soundStopped)
        for t in 0..<20 { a.look(sound: 0, picture: 0, now: Double(t) + 70) }
        XCTAssertFalse(a.soundStopped || a.pictureStopped)
    }

    func testWordsAndRank() {
        XCTAssertNil(GuestArriving.words([]))
        XCTAssertEqual(GuestArriving.words([("Omar", true, false)]), "Omar\u{2019}s sound has stopped.")
        XCTAssertEqual(GuestArriving.words([("Omar", true, true)]), "Omar\u{2019}s sound and picture have stopped.")
        XCTAssertEqual(GuestArriving.words([("Omar", false, true), ("Asha", false, true)]), "2 participants\u{2019} picture has stopped.")
        var trouble = RoomTrouble()
        var f = RoomTrouble.Facts()
        f.up = true
        f.guestStopped = "Omar\u{2019}s sound has stopped."
        XCTAssertEqual(trouble.problems(f).map(\.kind), [.guestStopped])
        XCTAssertEqual(trouble.problems(f).first?.button, "")
        f.guestStopped = nil
        XCTAssertEqual(trouble.problems(f), [])
    }
}
