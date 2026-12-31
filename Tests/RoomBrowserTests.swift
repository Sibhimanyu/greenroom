import XCTest

/// Day 18: what the people in a browser are told, decided on the Mac.
final class RoomBrowserTests: XCTestCase {
    private func object(_ data: Data?) throws -> [String: Any] {
        try XCTUnwrap(data.flatMap { try JSONSerialization.jsonObject(with: $0) as? [String: Any] })
    }

    func testTheScreenIsInTheTakeOnlyWhileRecordingAndDrawn() {
        XCTAssertTrue(StageRoomFacts.make(recording: true, shown: true, separate: false, mode: .auto).taken)
        XCTAssertFalse(StageRoomFacts.make(recording: false, shown: true, separate: false, mode: .auto).taken)
        XCTAssertFalse(StageRoomFacts.make(recording: true, shown: false, separate: false, mode: .auto).taken)
        XCTAssertTrue(StageRoomFacts.make(recording: true, shown: true, separate: true, mode: .screenOnly).taken)
    }

    func testAHelperIsOfferedOnlyWhatWorksInARoom() {
        var input = CoHostRules.Input()
        input.cameras = [.init(id: "a", name: "Mac", symbol: "", on: false, detail: ""),
                         .init(id: "b", name: "Phone", symbol: "", on: true, detail: "")]
        let room = CoHostRules.inRoom(input, shown: true, inTake: false)
        XCTAssertEqual(room.cameras.map(\.id), ["b"])
        let snapshot = CoHostRules.snapshot(room, clock: nil, nowMs: 0, thumbs: [:])
        XCTAssertEqual(snapshot.room, true)
        XCTAssertEqual(snapshot.roomShown, true)
        XCTAssertFalse(snapshot.presenter.inRecording)
        // The everyday snapshot says nothing about a room.
        XCTAssertNil(CoHostRules.snapshot(input, clock: nil, nowMs: 0, thumbs: [:]).room)
    }

    func testOnlyARoomSaysItIsOne() throws {
        XCTAssertNil(try object(CrewInviteRules.inviteBody(email: "a@x.com", role: "operator"))["room"])
        XCTAssertEqual(try object(CrewInviteRules.inviteBody(email: "a@x.com", role: "operator", room: true))["room"] as? Bool, true)
        XCTAssertNil(try object(CarrierRules.shareBody(email: "a@x.com", role: .viewer))["room"])
        XCTAssertEqual(try object(CarrierRules.shareBody(email: "a@x.com", role: .viewer, room: true))["room"] as? Bool, true)
    }
}
