import XCTest

final class RoomLetAllTests: XCTestCase {
    private func knock(_ id: String, _ name: String) -> RoomKnock { RoomKnock(id: id, name: name, detail: "Waiting to come in") }

    func testAListOfForty() {
        let knocks = (0..<GuestLinkRules.waitingCap).map { knock("direct:\($0)", "Guest \($0)") }
        XCTAssertEqual(RoomLetAll.list(knocks)?.count, GuestLinkRules.waitingCap)
        XCTAssertEqual(RoomLetAll.asked(knocks.map(\.id), of: knocks), knocks)
        XCTAssertEqual(RoomLetAll.button(knocks.count), "Let all \(GuestLinkRules.waitingCap) in")
    }

    func testOnlyThoseListedAtThePressComeIn() {
        let shown = [knock("zoom:1", "Asha"), knock("direct:a", "Omar")]
        let later = shown + [knock("zoom:2", "Stranger")]
        XCTAssertEqual(RoomLetAll.asked(shown.map(\.id), of: later), shown)
        XCTAssertEqual(RoomLetAll.asked(shown.map(\.id), of: [shown[1]]), [shown[1]])
    }

    func testNeedsTwoGuestsAndNeverTakesAHelper() {
        let helper = knock("crew:1", "Dev")
        XCTAssertNil(RoomLetAll.list([knock("zoom:1", "Asha")]))
        XCTAssertNil(RoomLetAll.list([helper, knock("zoom:1", "Asha")]))
        XCTAssertEqual(RoomLetAll.list([helper, knock("zoom:1", "Asha"), knock("laptop:1", "Omar")])?.map(\.name),
                       ["Asha", "Omar"])
    }

    func testSomeoneTurnedAwayIsNotInTheListWhenTheyKnockAgain() {
        var door = RoomDoor()
        door.refused("Ravi")
        var knocks = [knock("zoom:9", "ravi "), knock("zoom:2", "Asha"), knock("zoom:3", "Omar")]
        _ = door.sort(&knocks)
        XCTAssertEqual(RoomLetAll.list(knocks)?.map(\.name), ["Asha", "Omar"])
        door.welcomed("Ravi")
        _ = door.sort(&knocks)
        XCTAssertEqual(RoomLetAll.list(knocks)?.count, 3)
    }

    func testWords() {
        XCTAssertEqual(RoomLetAll.words(["Asha", "Omar"]), "Asha and Omar are waiting")
        XCTAssertEqual(RoomLetAll.words(["Asha", "Omar", "Mei"]), "Asha, Omar and Mei are waiting")
        XCTAssertEqual(RoomLetAll.words(["Asha", "Omar", "a", "b", "c", "d"]), "Asha, Omar and 4 more are waiting")
        XCTAssertNil(RoomLetAll.said(failed: []))
        XCTAssertEqual(RoomLetAll.said(failed: ["Asha", "Omar"]), "Asha and Omar couldn\u{2019}t be let in. Try again.")
    }

    func testAnEmptyRoomClosesWithoutAsking() {
        XCTAssertFalse(RoomSessionRules.asksBeforeClosing(recording: false, saving: false, anyoneHere: false))
        XCTAssertTrue(RoomSessionRules.asksBeforeClosing(recording: true, saving: false, anyoneHere: false))
        XCTAssertTrue(RoomSessionRules.asksBeforeClosing(recording: false, saving: true, anyoneHere: false))
        XCTAssertTrue(RoomSessionRules.asksBeforeClosing(recording: false, saving: false, anyoneHere: true))
    }
}
