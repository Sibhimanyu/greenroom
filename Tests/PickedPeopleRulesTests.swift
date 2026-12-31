import XCTest

/// The spotlight that could not be taken off (owner, 2026-12-23): Zoom's list was read as empty while someone was in it.
final class PickedPeopleRulesTests: XCTestCase {
    func testAListIsReadWhateverItHolds() {
        struct Person { var id: UInt32 }
        let list: [Any] = [NSNumber(value: 1), "2", Person(id: 3), "x"]
        XCTAssertEqual(PickedPeople.ids(list) { ($0 as? Person)?.id }, [1, 2, 3])
        XCTAssertEqual(PickedPeople.ids(nil), [])
    }

    func testWhoThisMacSpotlightedStaysUntilTakenOff() {
        var p = PickedPeople()
        p.accepted(true, 7)
        XCTAssertEqual(p.current(list: []) { _ in true }, [7], "the list says nobody, Zoom still can take them off")
        p.accepted(false, 7)
        XCTAssertEqual(p.current(list: []) { _ in true }, [])
    }

    func testTakenOffElsewhereLeavingAndTheNextMeetingForgetThem() {
        var p = PickedPeople()
        p.accepted(true, 7)
        XCTAssertEqual(p.current(list: [9]) { _ in false }, [9], "another host took them off")
        XCTAssertEqual(p.current(list: []) { _ in true }, [])
        p.accepted(true, 7); p.left([7])
        XCTAssertTrue(p.asked.isEmpty)
        p.accepted(true, 8); p.reset()
        XCTAssertTrue(p.asked.isEmpty)
    }
}
