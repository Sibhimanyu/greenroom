import XCTest

/// Sections: the pure rules (SectionRules.swift, SectionStore.swift; docs/specs/sections.md SC1 to SC8, SC10). The fixture is a ledger mirror's text,
/// in the shape the service writes (the same rows the server's section-rules tests fold).
final class SectionRulesTests: XCTestCase {

    private let ledger = """
    {"id":"r1","seq":"10","kind":"rec.start","take_no":1,"take_ms":0}
    {"id":"s0000000a","eid":"s0000000a","ver":1,"kind":"section.start","take_no":1,"take_ms":0,"data":{"name":"Opening","source":"auto"}}
    {"id":"s0000000b","eid":"s0000000b","ver":1,"kind":"section.start","take_no":1,"take_ms":120000,"data":{"name":"Asha","source":"auto","slot":1}}
    {"id":"s0000000b","eid":"s0000000b","ver":2,"kind":"section.edit","take_no":1,"take_ms":120000,"data":{"name":"Asha's talk","source":"auto","slot":1}}
    {"id":"s0000000b","eid":"s0000000b","ver":3,"kind":"section.assign","take_no":1,"take_ms":120000,"data":{"name":"Asha's talk","source":"auto","slot":1,"assignee":{"email":"asha@x.com","name":"Asha"}}}
    {"id":"s0000000c","eid":"s0000000c","ver":1,"kind":"section.start","take_no":1,"take_ms":600000,"data":{"name":"Ravi","source":"manual"}}
    {"id":"s0000000c","eid":"s0000000c","ver":2,"kind":"section.edit","take_no":1,"take_ms":600000,"deleted":true,"data":{"name":"Ravi","source":"manual"}}
    {"id":"r2","seq":"11","kind":"rec.stop","take_no":1,"take_ms":900000}
    {"id":"s0000000d","eid":"s0000000d","ver":1,"kind":"section.start","take_no":2,"take_ms":0,"data":{"name":"Take two","source":"manual"}}
    not json
    """

    func testFoldsVersionsByEidAndHighestVerWins() {
        let s = SectionRules.sections(ledgerText: ledger)
        XCTAssertEqual(s.map(\.id), ["s0000000a", "s0000000b", "s0000000d"])
        XCTAssertEqual(s[1].name, "Asha's talk")
        XCTAssertEqual(s[1].assignee, SectionRules.Assignee(email: "asha@x.com", name: "Asha"))
        XCTAssertEqual(s[1].slot, 1)
        XCTAssertEqual(s[1].source, .auto)
    }

    func testEndsWhereTheNextStartsElseAtTheTakeEnd() {
        let s = SectionRules.sections(ledgerText: ledger, recordingLengthMs: 5_000)
        XCTAssertEqual(s[0].endMs, 120_000)
        XCTAssertEqual(s[1].endMs, 900_000, "the removed section leaves Asha's to the rec.stop")
        XCTAssertEqual(s[2].endMs, 5_000, "take 2 has no rec.stop: the recording length")
    }

    func testAHandSetEndWinsOnlyWhenEarlier() {
        let text = """
        {"eid":"s00000001","ver":1,"kind":"section.start","take_no":1,"take_ms":0,"end_ms":50000,"data":{"name":"A","source":"manual"}}
        {"eid":"s00000002","ver":1,"kind":"section.start","take_no":1,"take_ms":100000,"end_ms":900000,"data":{"name":"B","source":"manual"}}
        {"id":"x","kind":"rec.stop","take_no":1,"take_ms":300000}
        """
        let s = SectionRules.sections(ledgerText: text)
        XCTAssertEqual(s[0].endMs, 50_000)
        XCTAssertEqual(s[1].endMs, 300_000, "a later manual end is ignored")
    }

    func testSectionsNeverOverlapAndAnOldLedgerHasNone() {
        let s = SectionRules.sections(ledgerText: ledger)
        for (a, b) in zip(s, s.dropFirst()) where a.takeNo == b.takeNo { XCTAssertLessThanOrEqual(a.endMs, b.startMs) }
        XCTAssertTrue(SectionRules.sections(ledgerText: "").isEmpty)
        XCTAssertTrue(SectionRules.sections(ledgerText: "{\"kind\":\"rec.start\",\"take_no\":1}").isEmpty)
    }

    func testNames() {
        XCTAssertEqual(SectionRules.name(typed: "  ", existing: 2), "Section 3")
        XCTAssertEqual(SectionRules.name(typed: " Asha\n talk ", existing: 0), "Asha  talk")
        XCTAssertEqual(SectionRules.clean(String(repeating: "x", count: 90)).count, 60)
        XCTAssertTrue(SectionRules.isEid(SectionRules.newEid { 0xAB12 }))
        XCTAssertEqual(SectionRules.newEid { 0xAB12 }, "s0000ab12")
        XCTAssertFalse(SectionRules.isEid("sABCDEF12"))
    }

    // MARK: SC5, SC6, SC8

    private let asha = SectionRules.Presenter(slot: 1, name: "Asha")
    private let ravi = SectionRules.Presenter(slot: 2, name: "")

    func testAutoStartsWhenAnotherPresenterGoesOnAir() {
        XCTAssertEqual(SectionRules.autoAction(prev: asha, next: ravi, lastAutoAt: nil, now: 100, recording: true), .start(name: "Presenter 2", slot: 2))
        XCTAssertEqual(SectionRules.autoAction(prev: nil, next: asha, lastAutoAt: nil, now: 100, recording: true), .start(name: "Asha", slot: 1))
    }

    func testAutoNeverStartsWithNobodyOnAirTheSamePresenterTheSwitchOffOrNotRecording() {
        XCTAssertEqual(SectionRules.autoAction(prev: asha, next: nil, lastAutoAt: nil, now: 1, recording: true), .none)
        XCTAssertEqual(SectionRules.autoAction(prev: asha, next: asha, lastAutoAt: nil, now: 1, recording: true), .none)
        XCTAssertEqual(SectionRules.autoAction(prev: asha, next: ravi, lastAutoAt: nil, now: 1, recording: true, enabled: false), .none)
        XCTAssertEqual(SectionRules.autoAction(prev: asha, next: ravi, lastAutoAt: nil, now: 1, recording: false), .none)
    }

    func testSwitchingAgainWithinEightSecondsRenamesInsteadOfStartingAThird() {
        XCTAssertEqual(SectionRules.autoAction(prev: ravi, next: asha, lastAutoAt: 100, now: 107.9, recording: true), .renameLast(name: "Asha", slot: 1))
        XCTAssertEqual(SectionRules.autoAction(prev: ravi, next: asha, lastAutoAt: 100, now: 108.5, recording: true), .start(name: "Asha", slot: 1))
    }

    func testOpeningSectionNamedAfterWhoIsOnAirElseOpening() {
        XCTAssertEqual(SectionRules.openingAction(onAir: asha, enabled: true), .start(name: "Asha", slot: 1))
        XCTAssertEqual(SectionRules.openingAction(onAir: nil, enabled: true), .start(name: "Opening", slot: 0))
        XCTAssertEqual(SectionRules.openingAction(onAir: asha, enabled: false), .none)
    }

    func testHeldUntilRecordingAndTheLines() {
        XCTAssertTrue(SectionRules.heldUntilRecording(recording: false))
        XCTAssertFalse(SectionRules.heldUntilRecording(recording: true))
        XCTAssertEqual(SectionRules.heldLine, "Starts when recording starts.")
        XCTAssertEqual(SectionRules.nowLine("Asha"), "Now: Asha")
        XCTAssertNil(SectionRules.nowLine(nil))
        XCTAssertEqual(SectionRules.nowLine("Section 2", since: "12:04"), "Now: Section 2 \u{00B7} from 12:04")
        XCTAssertEqual(SectionRules.clock(ms: 724_000), "12:04")
        XCTAssertEqual(SectionRules.clock(ms: 3_729_000), "1:02:09")
        XCTAssertEqual(SectionSettings.title, "New section when the presenter changes")
        XCTAssertFalse((SectionRules.heldLine + SectionRules.laneTitle).contains("\u{2014}"), "no em dashes (SC24)")
    }

    // MARK: SC10, the editor's edits

    private func base() -> [SectionRules.Section] { SectionRules.sections(ledgerText: ledger).filter { $0.takeNo == 1 } }

    func testEditsFoldOverTheLedger() {
        let edits = [
            SectionRules.Edit(cid: "1", action: .rename, id: "s0000000a", name: "Intro", startMs: nil, endMs: nil, takeNo: nil, email: nil),
            SectionRules.Edit(cid: "2", action: .move, id: "s0000000b", name: nil, startMs: 100_000, endMs: nil, takeNo: nil, email: nil),
            SectionRules.Edit(cid: "3", action: .assign, id: "s0000000a", name: nil, startMs: nil, endMs: nil, takeNo: nil, email: "kim@x.com"),
            SectionRules.Edit(cid: "4", action: .add, id: "s0000000e", name: "", startMs: 500_000, endMs: nil, takeNo: 1, email: nil),
        ]
        let s = SectionRules.applying(edits, to: base()) { _ in 900_000 }
        XCTAssertEqual(s.map(\.name), ["Intro", "Asha's talk", "Section 3"])
        XCTAssertEqual(s[0].endMs, 100_000, "moving a start moves the earlier one's end")
        XCTAssertEqual(s[0].assignee?.email, "kim@x.com")
        XCTAssertEqual(s[1].endMs, 500_000)
        XCTAssertEqual(s[2].endMs, 900_000)
        let removed = SectionRules.applying([SectionRules.Edit(cid: "5", action: .remove, id: "s0000000a", name: nil, startMs: nil, endMs: nil, takeNo: nil, email: nil)],
                                            to: base()) { _ in 900_000 }
        XCTAssertEqual(removed.map(\.id), ["s0000000b"])
    }

    func testAnEditForAMissingSectionIsIgnoredAndAssignEmptyClears() {
        let ghost = SectionRules.Edit(cid: "1", action: .rename, id: "s00000099", name: "x", startMs: nil, endMs: nil, takeNo: nil, email: nil)
        XCTAssertEqual(SectionRules.applying([ghost], to: base()) { _ in 900_000 }.count, 2)
        let clear = SectionRules.Edit(cid: "2", action: .assign, id: "s0000000b", name: nil, startMs: nil, endMs: nil, takeNo: nil, email: "")
        XCTAssertNil(SectionRules.applying([clear], to: base()) { _ in 900_000 }[1].assignee)
    }

    func testStoreFoldsSavedEditsOverTheMirror() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sec-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data(ledger.utf8).write(to: dir.appendingPathComponent(LedgerRules.mirrorFileName))
        XCTAssertEqual(SectionStore.sections(folder: dir).count, 3)
        let edit = SectionRules.Edit(cid: "1", action: .rename, id: "s0000000a", name: "Intro", startMs: nil, endMs: nil, takeNo: nil, email: nil)
        SectionStore.save([SectionStore.Entry(edit: edit, sent: true)], folder: dir)
        XCTAssertEqual(SectionStore.sections(folder: dir).first?.name, "Intro")
        XCTAssertEqual(SectionStore.loadEntries(folder: dir), [SectionStore.Entry(edit: edit, sent: true)])
    }

    // MARK: The outbox (LedgerRules)

    func testSectionOutboxItemCarriesEidDataAndEnd() throws {
        let item = LedgerRules.sectionItem(eid: "s0000000a", name: "Asha", source: .auto, slot: 1, takeMs: 5000, takeNo: 2, macAt: 9, cid: "c1")
        let body = try XCTUnwrap(LedgerRules.eventBody(item))
        let o = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(o["kind"] as? String, "section.start")
        XCTAssertEqual(o["eid"] as? String, "s0000000a")
        XCTAssertEqual(o["take_ms"] as? Int, 5000)
        XCTAssertEqual(o["take_no"] as? Int, 2)
        let data = try XCTUnwrap(o["data"] as? [String: Any])
        XCTAssertEqual(data["name"] as? String, "Asha")
        XCTAssertEqual(data["source"] as? String, "auto")
        XCTAssertEqual(data["slot"] as? Int, 1)
        XCTAssertEqual(data["macAt"] as? Int, 9)
        XCTAssertNil(o["deleted"])
        let held = LedgerRules.sectionItem(eid: "s0000000a", name: "X", source: .manual, slot: nil, takeMs: nil, takeNo: 1, macAt: 1, cid: "c2")
        XCTAssertNil((try JSONSerialization.jsonObject(with: try XCTUnwrap(LedgerRules.eventBody(held))) as? [String: Any])?["take_ms"])
    }

    func testAnOldOutboxFileStillDecodes() {
        let old = #"{"cid":"a","kind":"rec.start","macAt":1,"takeNo":1,"takeMs":0}"#
        XCTAssertEqual(LedgerRules.decodeOutbox(old).first?.cid, "a")
        let item = LedgerRules.sectionItem(eid: "s0000000a", name: "A", source: .manual, slot: nil, takeMs: 0, takeNo: 1, macAt: 1, cid: "z")
        XCTAssertEqual(LedgerRules.decodeOutbox(LedgerRules.encodeOutbox([item])), [item])
    }
}
