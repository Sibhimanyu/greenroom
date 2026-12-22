import XCTest

final class LabNoteTagRulesTests: XCTestCase {
    func testAtTwoTagsTesterTwo() {
        let p = LabNoteTagRules.parse("@2 hesitated at Orders", testerCount: 3, focusedIndex: nil)
        XCTAssertEqual(p.testerIndex, 1)
        XCTAssertEqual(p.text, "hesitated at Orders")
        XCTAssertEqual(LabNoteTagRules.parse("@2: colon form", testerCount: 3, focusedIndex: 0).testerIndex, 1)
    }

    func testFocusedTileTagsWhenThereIsNoAt() {
        let p = LabNoteTagRules.parse("  looked lost ", testerCount: 2, focusedIndex: 1)
        XCTAssertEqual(p.testerIndex, 1)
        XCTAssertEqual(p.text, "looked lost")
        XCTAssertNil(LabNoteTagRules.parse("whole room laughed", testerCount: 2, focusedIndex: nil).testerIndex)
    }

    func testAtWinsOverTheFocusedTile() {
        XCTAssertEqual(LabNoteTagRules.parse("@1 x", testerCount: 2, focusedIndex: 1).testerIndex, 0)
    }

    func testNotATag() {
        // No such tester, a longer number, or an @ in the middle: plain text, tagged by focus.
        XCTAssertEqual(LabNoteTagRules.parse("@5 x", testerCount: 2, focusedIndex: nil), .init(testerIndex: nil, text: "@5 x"))
        XCTAssertEqual(LabNoteTagRules.parse("@2x", testerCount: 3, focusedIndex: nil).text, "@2x")
        XCTAssertEqual(LabNoteTagRules.parse("ask @2", testerCount: 3, focusedIndex: nil).testerIndex, nil)
        XCTAssertEqual(LabNoteTagRules.parse("@0 x", testerCount: 3, focusedIndex: nil).testerIndex, nil)
    }

    func testChipAndPlaceholder() {
        XCTAssertEqual(LabNoteTagRules.chip("@2 hi", labels: ["Ana", "Ravi"], focusedIndex: nil), "Ravi")
        XCTAssertNil(LabNoteTagRules.chip("hi", labels: ["Ana", "Ravi"], focusedIndex: nil))
        XCTAssertTrue(LabNoteTagRules.placeholder(focusedLabel: "Ana").contains("Ana"))
        XCTAssertTrue(LabNoteTagRules.placeholder(focusedLabel: nil).contains("@2"))
    }

    func testANoteEventKeepsItsTester() {
        let e = LabEventRules.note(id: "n1", at: 10, device: "dev2")
        XCTAssertEqual(e.device, "dev2")
        let note = ScreenroomNote(id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, atMs: 10, text: "x", markedAt: Date())
        var e2 = LabEventRules.note(id: note.id.uuidString, at: 10, device: "dev2"); e2.id = "e"
        let items = LabTimelineRules.items(events: [e2], notes: [note], deviceNames: ["dev2": "Ana"])
        XCTAssertEqual(items.count, 1)
        XCTAssertEqual(items[0].device, "dev2")
        XCTAssertEqual(LabTimelineRules.filtered(items, device: "dev1").count, 0)
        XCTAssertEqual(LabTimelineRules.filtered(items, device: "dev2").count, 1)
    }
}
