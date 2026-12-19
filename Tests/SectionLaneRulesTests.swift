import XCTest

/// The Sections lane (SectionLaneRules.swift, TimelineLaneRules.swift): placing, edge changes, clamping, the lane's place in the stack.
final class SectionLaneRulesTests: XCTestCase {
    private func sec(_ id: String, _ take: Int, _ start: Int, _ end: Int) -> SectionRules.Section {
        SectionRules.Section(id: id, name: id, takeNo: take, startMs: start, endMs: end, assignee: nil, source: .manual, slot: nil, manualEndMs: nil)
    }
    private var list: [SectionRules.Section] { [sec("s0000000a", 1, 0, 60_000), sec("s0000000b", 1, 60_000, 120_000), sec("s0000000c", 2, 0, 30_000)] }

    func testPlacedKeepsOneTakeAndCutsToItsLength() {
        let blocks = SectionLane.placed(list, takeNo: 1, duration: 90, selected: "s0000000b")
        XCTAssertEqual(blocks.map(\.id), ["s0000000a", "s0000000b"])
        XCTAssertEqual(blocks[1].end, 90, "cut to the take")
        XCTAssertTrue(blocks[1].selected)
        XCTAssertTrue(SectionLane.placed(list, takeNo: 3, duration: 90).isEmpty)
    }

    func testTheLaneSitsAboveClipsAndOnlyShowsWithSections() {
        let with = LanePlan.make(hasSections: true, hasClips: true, noteRows: 0, voiceCount: 0, voicesOpen: false)
        XCTAssertEqual(with.rows.first?.kind, .sections)
        XCTAssertEqual(with.rows[1].kind, .clips)
        XCTAssertEqual(with.rows.first?.height, SectionLane.height)
        let without = LanePlan.make(hasClips: true, noteRows: 0, voiceCount: 0, voicesOpen: false)
        XCTAssertNil(without.row(.sections))
        XCTAssertEqual(with.total, without.total + SectionLane.height + LanePlan.gap)
    }

    func testDraggingASharedEdgeEditsTheLaterStart() {
        let c = SectionLane.change(70_000, id: "s0000000a", isLead: false, in: list)
        XCTAssertEqual(c, SectionLane.EdgeChange(id: "s0000000b", startMs: 70_000, endMs: nil))
        XCTAssertEqual(SectionLane.change(20_000, id: "s0000000b", isLead: true, in: list), SectionLane.EdgeChange(id: "s0000000b", startMs: 20_000, endMs: nil))
    }

    func testDraggingTheLastEdgeSetsAHandEnd() {
        XCTAssertEqual(SectionLane.change(100_000, id: "s0000000b", isLead: false, in: list), SectionLane.EdgeChange(id: "s0000000b", startMs: nil, endMs: 100_000))
    }

    func testEdgesStayAtLeastASecondFromTheirNeighboursAndInsideTheTake() {
        XCTAssertEqual(SectionLane.clamp(500, id: "s0000000b", isLead: true, in: list, takeEndMs: 120_000), 1_000 , "not before the previous start plus 1 s")
        XCTAssertEqual(SectionLane.clamp(-5, id: "s0000000a", isLead: true, in: list, takeEndMs: 120_000), 0)
        XCTAssertEqual(SectionLane.clamp(119_900, id: "s0000000a", isLead: false, in: list, takeEndMs: 120_000), 119_000, "the shared edge stops 1 s before the next one's end")
        XCTAssertEqual(SectionLane.clamp(999_999, id: "s0000000b", isLead: false, in: list, takeEndMs: 120_000), 120_000)
    }

    func testAddAtThePlayheadNotOnAnotherStart() {
        XCTAssertTrue(SectionLane.canAdd(at: 30_000, in: list, takeNo: 1, takeEndMs: 120_000))
        XCTAssertFalse(SectionLane.canAdd(at: 60_400, in: list, takeNo: 1, takeEndMs: 120_000))
        XCTAssertFalse(SectionLane.canAdd(at: -1, in: list, takeNo: 1, takeEndMs: 120_000))
    }

    func testSnapCandidatesLeaveOutTheDraggedBlock() {
        let blocks = SectionLane.placed(list, takeNo: 1, duration: 200)
        XCTAssertEqual(SectionLane.snapCandidates(blocks, dragging: "s0000000a", playhead: 5), [5, 60, 120])
    }

    func testTheInspectorShowsASectionPage() {
        var f = InspectorFacts(); f.sectionSelected = true
        XCTAssertEqual(InspectorRules.subject(f), .section)
        XCTAssertEqual(InspectorRules.title(.section), "Section")
    }
}
