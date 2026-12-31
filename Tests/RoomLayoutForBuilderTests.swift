import XCTest

/// The layout editor for a room that is not made yet ("Describe it").
@MainActor final class RoomLayoutForBuilderTests: XCTestCase {
    private let kept = RoomOwnLayout(name: "My talk", parts: [
        RoomLayoutPart(id: "me", role: .me, rect: UnitRect(x: 0, y: 0, w: 1, h: 1)),
    ])

    private func request(_ ask: RoomLayoutAsk, keep: @escaping (RoomOwnLayout) -> Void = { _ in }) -> RoomLayoutEditRequest {
        .forBuilder(ask, own: [kept], secondCamera: true, pictures: [], keep: keep)
    }

    func testSaveHasSomewhereToGo() {
        var saved: [RoomOwnLayout] = []
        let new = request(.make(.auto)) { saved.append($0) }
        XCTAssertTrue(new.isNew && new.secondCamera && !new.fromSettings)
        XCTAssertFalse(new.layout.parts.isEmpty)
        XCTAssertFalse(request(.edit(kept)).isNew)
        new.keep?(new.layout)
        XCTAssertEqual(saved, [new.layout])
        XCTAssertEqual(new.unsavedPlace, .builderLayout)
        let own = RoomLayoutEditRequest.make(.edit(kept), room: UUID(), own: [kept], screen: true, others: 1, place: .recording)
        XCTAssertNil(own.keep)
        XCTAssertEqual(own.unsavedPlace, .layout)
    }

    func testLeavingTheBuilderClosesItsEditorOnly() {
        let door = RoomLayoutDoor()
        door.open(request(.make(.auto)))
        door.leaveBuilder()
        XCTAssertNil(door.editor)
        door.open(.make(.edit(kept), room: UUID(), own: [kept], screen: true, others: 1, place: .recording))
        door.leaveBuilder()
        XCTAssertNotNil(door.editor)
    }
}
