import XCTest

/// docs/specs/session-ledger.md L2 to L4, S2: the mirror (`ledger.jsonl`), what is new in an answer that repeats the newest rows, and the
/// recording events the Mac sends with an outbox.
final class LedgerRulesTests: XCTestCase {
    private typealias L = LedgerRules

    private func answer(_ records: [[String: Any]]) -> Data { try! JSONSerialization.data(withJSONObject: ["records": records, "last": 0]) }
    private func rec(_ id: String, _ seq: Int, kind: String = "note") -> [String: Any] { ["kind": kind, "id": id, "seq": seq, "text": "t"] }

    func testMirrorTakesEveryKindOnceInSeqOrder() {
        let lines = L.mirrorLines(from: answer([rec("e1", 9, kind: "rec.start"), rec("n1", 4), rec("n1", 6)]), seen: [])
        XCTAssertEqual(lines.map(\.key), ["n1#4", "n1#6", "e1#9"], "every version is a row; oldest first; rec events too")
        let again = L.mirrorLines(from: answer([rec("n1", 6), rec("e1", 9, kind: "rec.start"), rec("n2", 11)]), seen: Set(lines.map(\.key)))
        XCTAssertEqual(again.map(\.key), ["n2#11"], "the overlap repeats rows already mirrored: they are not written twice")
        XCTAssertTrue(L.mirrorLines(from: Data("nope".utf8), seen: []).isEmpty)
    }

    func testSeenKeysReadAnExistingFileAndSkipDamagedLines() {
        let text = "{\"id\":\"n1\",\"seq\":4}\nnot json\n{\"id\":\"e1\",\"seq\":9,\"kind\":\"rec.start\"}\n{\"id\":\"n1\"}"
        XCTAssertEqual(L.seenKeys(in: text), ["n1#4", "e1#9"])
        XCTAssertEqual(L.startCount(in: text), 1)
    }

    /// A ROWID (about 5.3e16, past 2^53) arrives as a decimal string and keeps every digit; two rows a Double cannot tell apart stay two rows.
    func testRealSizeSeqsAsStrings() {
        let json = #"{"records":[{"id":"n1","seq":"53069000530566407","kind":"note"},{"id":"n1","seq":"53069000530566408","kind":"note"}],"last":"53069000530566408"}"#
        let lines = L.mirrorLines(from: Data(json.utf8), seen: [])
        XCTAssertEqual(lines.map(\.key), ["n1#53069000530566407", "n1#53069000530566408"])
        XCTAssertEqual(L.seqs(in: Data(json.utf8)), [53_069_000_530_566_407, 53_069_000_530_566_408])
        XCTAssertEqual(L.newCount(seqs: L.seqs(in: Data(json.utf8)), cursor: 53_069_000_530_566_407), 1, "+1 is still news")
        XCTAssertEqual(L.newCount(seqs: L.seqs(in: Data(json.utf8)), cursor: 53_069_000_530_566_408), 0)
        XCTAssertEqual(L.seenKeys(in: lines.map(\.json).joined(separator: "\n")), Set(lines.map(\.key)))
    }

    func testSeqsOfEveryKind() {
        XCTAssertEqual(L.seqs(in: answer([rec("n1", 4), rec("e1", 9, kind: "rec.stop")])), [4, 9])
    }

    func testOnlyRowsPastTheCursorAreNews() {
        XCTAssertEqual(L.newCount(seqs: [7, 8, 9], cursor: 9), 0, "an answer that is all overlap ends the pull")
        XCTAssertEqual(L.newCount(seqs: [7, 8, 9, 12], cursor: 9), 1)
    }

    func testRecordingStateChangesBecomeRecEvents() {
        XCTAssertEqual(L.transitions(from: nil, to: .off), [])
        XCTAssertEqual(L.transitions(from: .off, to: .running), ["rec.start"])
        XCTAssertEqual(L.transitions(from: .running, to: .paused), ["rec.pause"])
        XCTAssertEqual(L.transitions(from: .paused, to: .running), ["rec.resume"])
        XCTAssertEqual(L.transitions(from: .paused, to: .off), ["rec.stop"])
        XCTAssertEqual(L.transitions(from: .running, to: .running), [])
        XCTAssertEqual(L.transitions(from: nil, to: .paused), ["rec.start", "rec.pause"], "attaching mid-take announces what is already true")
    }

    func testOutboxRoundTripsAndABodyCarriesTheCidAndTheTakeClock() {
        var n = 0
        let items = L.items(for: ["rec.start", "rec.pause"], takeMs: 5000, takeNo: 2, macAt: 1_700_000_000_000) { n += 1; return "c\(n)" }
        XCTAssertEqual(items.map(\.cid), ["c1", "c2"])
        XCTAssertEqual(items[0].takeMs, 0, "a start is time zero")
        XCTAssertEqual(items[1].takeMs, 5000)
        XCTAssertEqual(L.decodeOutbox(L.encodeOutbox(items)), items)
        XCTAssertEqual(L.decodeOutbox(L.encodeOutbox(items) + "{half"), items, "a half-written last line is dropped")
        let body = try! JSONSerialization.jsonObject(with: L.eventBody(items[1])!) as! [String: Any]
        XCTAssertEqual(body["cid"] as? String, "c2")
        XCTAssertEqual(body["kind"] as? String, "rec.pause")
        XCTAssertEqual(body["take_ms"] as? Int, 5000)
        XCTAssertEqual(body["take_no"] as? Int, 2)
        XCTAssertEqual((body["data"] as? [String: Any])?["macAt"] as? Int64, 1_700_000_000_000)
    }

    func testWhatSettlesAnItem() {
        XCTAssertTrue(L.settles(status: 201)); XCTAssertTrue(L.settles(status: 200)); XCTAssertTrue(L.settles(status: 400))
        XCTAssertFalse(L.settles(status: 503)); XCTAssertFalse(L.settles(status: 429)); XCTAssertFalse(L.settles(status: 0))
    }

    func testAQueuedSectionHasNoTakeTimeAndTheOutboxFindsIt() throws {
        let item = L.queuedSectionItem(eid: "s0000000a", name: "Welcome", slot: 2, takeNo: 1, macAt: 5, cid: "q1")
        XCTAssertEqual(item.kind, "section.start")
        XCTAssertNil(item.takeMs)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: try XCTUnwrap(L.eventBody(item))) as? [String: Any])
        XCTAssertNil(body["take_ms"], "no time: the service queues it")
        XCTAssertEqual((body["data"] as? [String: Any])?["source"] as? String, "manual")
        XCTAssertEqual(L.queuedSection(in: [item]), SectionRules.Queued(eid: "s0000000a", name: "Welcome", slot: 2))
        let newer = L.queuedSectionItem(eid: "s0000000b", name: "Newer", slot: nil, takeNo: 1, macAt: 6, cid: "q2")
        XCTAssertEqual(L.queuedSection(in: [item, newer])?.name, "Newer", "asking again replaces it")
        let started = L.sectionItem(eid: "s0000000c", name: "Now", source: .manual, slot: nil, takeMs: 0, takeNo: 1, macAt: 7, cid: "q3")
        XCTAssertNil(L.queuedSection(in: [started]), "a section with a time is not the queue")
        XCTAssertEqual(L.decodeOutbox(L.encodeOutbox([item])), [item])
    }
}
