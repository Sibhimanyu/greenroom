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
        for kind in ["rec.start", "section.start"] {
            for status in [200, 201, 400] { XCTAssertTrue(L.settles(status: status, kind: kind), "\(kind) \(status)") }
            for status in [0, 401, 403, 429, 500, 503] { XCTAssertFalse(L.settles(status: status, kind: kind), "\(kind) \(status)") }
        }
        // LS1: a refused section never holds the line; a recording event waits.
        for status in [404, 409, 410, 413] {
            XCTAssertTrue(L.settles(status: status, kind: "section.edit"), "\(status)")
            XCTAssertFalse(L.settles(status: status, kind: "rec.stop"), "\(status)")
        }
        XCTAssertTrue(L.settles(status: 404, kind: "section.edit", data: Data(#"{"error":"section not found"}"#.utf8)))
        XCTAssertFalse(L.settles(status: 404, kind: "section.edit", data: Data(#"{"error":"not found"}"#.utf8)), "the room is being made again: wait")
    }

    func testARefusedSectionAtTheHeadDoesNotJamTheQueue() {
        var queue = [L.queuedSectionItem(eid: "s1", name: "A", slot: nil, takeNo: 1, macAt: 1, cid: "a"),
                     L.queuedSectionItem(eid: "s2", name: "B", slot: nil, takeNo: 1, macAt: 2, cid: "b")]
        var sent: [String] = []
        for status in [404, 201] where L.settles(status: status, kind: queue[0].kind) { sent.append(queue.removeFirst().cid) }
        XCTAssertEqual(sent, ["a", "b"])
    }

    func testTheStoredEidReplacesTheMacsInWaitingEdits() {
        XCTAssertEqual(L.storedEid(inAnswer: Data(#"{"event":{"id":"s000server","seq":4},"duplicate":true}"#.utf8)), "s000server")
        XCTAssertNil(L.storedEid(inAnswer: Data(#"{"duplicate":true}"#.utf8)))
        let queue = [L.queuedSectionItem(eid: "mine", name: "A", slot: nil, takeNo: 1, macAt: 1, cid: "a"),
                     L.queuedSectionItem(eid: "other", name: "B", slot: nil, takeNo: 1, macAt: 2, cid: "b")]
        XCTAssertEqual(L.renaming(queue, eid: "mine", to: "s000server").map(\.eid), ["s000server", "other"])
    }

    // MARK: LS2, the queue belongs to a session

    func testAnOldOutboxLineDecodesWithNoRoom() {
        let line = #"{"cid":"a","kind":"rec.stop","takeNo":1,"macAt":1,"takeMs":10}"# + "\n"
        XCTAssertEqual(L.decodeOutbox(line).count, 1)
        XCTAssertNil(L.decodeOutbox(line).first?.room)
    }

    @MainActor
    func testAnotherSessionNeverTakesAlongWhatWaits() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("ls2-\(UUID().uuidString)")
        let one = base.appendingPathComponent("one"), two = base.appendingPathComponent("two")
        for dir in [one, two] { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
        defer { try? fm.removeItem(at: base) }
        let a = LiveTruthRules.Room(code: "AAA111", hostKey: "key-a"), b = LiveTruthRules.Room(code: "BBB222", hostKey: "key-b")
        func stop(_ cid: String) -> L.OutboxItem { L.OutboxItem(cid: cid, kind: "rec.stop", takeMs: 5, takeNo: 1, macAt: 1) }
        func waiting(_ dir: URL) throws -> [String] {
            L.decodeOutbox(try String(contentsOf: dir.appendingPathComponent(L.outboxFileName), encoding: .utf8)).map(\.cid)
        }

        let store = LedgerStore()
        store.rooms = false   // the everyday app; a room keeps what waits (`RoomCrewStoreTests`)
        store.enter(a)
        store.enqueue([stop("early")])   // before any folder
        store.use(folder: one)
        store.enqueue([stop("late")])
        XCTAssertEqual(store.outbox.map(\.cid), ["early", "late"])

        // A new folder starts clean; the old file keeps what waits.
        store.use(folder: two)
        XCTAssertEqual(store.outbox, [])
        XCTAssertEqual(try waiting(one), ["early", "late"])

        // Another room reading that folder sends nothing of the first one's and leaves its file alone.
        store.leave()
        store.enter(b)
        store.use(folder: one)
        XCTAssertEqual(store.outbox, [])
        XCTAssertEqual(try waiting(one), ["early", "late"])

        // Made in room B with no folder yet, then the session changes: never sent as A's.
        store.leave()
        store.enter(b)
        store.enqueue([stop("bees")])
        store.enter(a)
        XCTAssertEqual(store.outbox, [])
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
