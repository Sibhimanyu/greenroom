import XCTest

/// docs/specs/session-ledger.md L26 to L33 (live truth): the heartbeat, one event per transition, the pause clock, take numbers, items only
/// while a take runs, the end sequence and the crashed folder's ledger.
final class LiveTruthRulesTests: XCTestCase {
    private typealias R = LiveTruthRules
    private typealias S = LedgerRules.RecState

    func testHeartbeatIsFiveSeconds() {
        XCTAssertEqual(R.pingInterval, 5)
        XCTAssertEqual(R.pingPath, ["ping"])
    }

    // MARK: transitions

    func testEveryTransitionIsItsOwnEvent() {
        XCTAssertEqual(R.events(from: .off, to: .running), ["rec.start"])
        XCTAssertEqual(R.events(from: .running, to: .paused), ["rec.pause"])
        XCTAssertEqual(R.events(from: .paused, to: .running), ["rec.resume"])
        XCTAssertEqual(R.events(from: .paused, to: .off), ["rec.stop"])
        // A stop and a start close together are two transitions seen one after the other: two events, never collapsed to nothing.
        var seen: S? = .running
        var sent: [String] = []
        for next in [S.off, .running] { sent += R.events(from: seen, to: next); seen = next }
        XCTAssertEqual(sent, ["rec.stop", "rec.start"])
        XCTAssertEqual(R.forcedStop(from: .running), ["rec.stop"])
        XCTAssertEqual(R.forcedStop(from: .off), [])
    }

    func testPauseClockCountsEndedPausesOnly() {
        var c = R.PauseClock()
        c.advance(to: .running, nowMs: 1_000)
        c.advance(to: .paused, nowMs: 5_000)
        XCTAssertEqual(c.total, 0); XCTAssertEqual(c.pausedAt, 5_000)
        c.advance(to: .paused, nowMs: 6_000)
        XCTAssertEqual(c.pausedAt, 5_000, "a second look at the same pause does not move it")
        c.advance(to: .running, nowMs: 9_000)
        XCTAssertEqual(c.total, 4_000); XCTAssertNil(c.pausedAt)
        c.advance(to: .paused, nowMs: 10_000); c.advance(to: .running, nowMs: 10_500)
        XCTAssertEqual(c.total, 4_500)
        c.advance(to: .off, nowMs: 11_000)
        XCTAssertEqual(c.total, 0)
    }

    func testSnapshotClockUsesTheRealStartAndPausedTotal() {
        // 60 s of wall time, 10 s paused: 50 s recorded. The page: (now - start - pausedTotal) = 50 s.
        let c = CoHostRules.takeClock(previous: nil, nowMs: 100_000, elapsedMs: 50_000, paused: false, pausedTotalMs: 10_000)
        XCTAssertEqual(c?.startedAt, 40_000)
        let p = CoHostRules.takeClock(previous: nil, nowMs: 100_000, elapsedMs: 30_000, paused: true, pausedTotalMs: 0, pausedAtHint: 70_000)
        XCTAssertEqual(p?.startedAt, 40_000); XCTAssertEqual(p?.pausedAt, 70_000)
    }

    // MARK: take numbers

    func testTakeNoFromTheStartAnswer() {
        XCTAssertEqual(R.takeNo(inAnswer: Data(#"{"ok":true,"take_no":3}"#.utf8)), 3)
        XCTAssertEqual(R.takeNo(inAnswer: Data(#"{"take_no":"2"}"#.utf8)), 2)
        XCTAssertNil(R.takeNo(inAnswer: Data(#"{"take_no":0}"#.utf8)))
        XCTAssertNil(R.takeNo(inAnswer: Data("nope".utf8)))
        // LS6: what the service really sends (`respond(201, { event: published(...), takeNo })`).
        XCTAssertEqual(R.takeNo(inAnswer: Data(#"{"event":{"id":"k","seq":7,"kind":"rec.start","take_no":3},"takeNo":3}"#.utf8)), 3)
    }

    // MARK: LS3, the ping says what the Mac is doing

    func testThePingSaysWhatIsRecording() throws {
        func body(_ state: S?, _ take: Int) throws -> [String: Any] {
            try XCTUnwrap(JSONSerialization.jsonObject(with: R.pingBody(state: state, takeNo: take)) as? [String: Any])
        }
        XCTAssertTrue(try body(nil, 2).isEmpty)
        XCTAssertEqual(try body(.running, 2)["recording"] as? String, "on")
        XCTAssertEqual(try body(.running, 2)["takeNo"] as? Int, 2)
        XCTAssertEqual(try body(.paused, 0)["takeNo"] as? Int, 1)
        XCTAssertEqual(try body(.paused, 0)["recording"] as? String, "paused")
        XCTAssertEqual(try body(.off, 2)["recording"] as? String, "off")
        XCTAssertNil(try body(.off, 2)["takeNo"])
    }

    func testACancelledStopLeavesTheTakeOpen() {
        let mirror = [#"{"kind":"rec.start","take_no":1,"id":"a","seq":1,"at":1000}"#,
                      #"{"kind":"rec.stop","take_no":1,"id":"b","seq":2,"at":5000,"take_ms":4000}"#,
                      #"{"kind":"rec.void","take_no":1,"id":"b","seq":3,"at":5000}"#].joined(separator: "\n")
        XCTAssertEqual(R.openTake(mirrorText: mirror, outbox: []), 1)
        XCTAssertEqual(SectionRules.decode(ledgerText: mirror).takeEnds, [], "the editor's take has no end at the gap")
    }

    func testTakeMappingAndTheEditorsNumber() {
        var refs = R.setting([], file: "a.mp4", takeNo: 1)
        refs = R.setting(refs, file: "b.mp4", takeNo: 2)
        refs = R.setting(refs, file: "b.mp4", takeNo: 3)
        XCTAssertEqual(refs, [R.TakeRef(file: "a.mp4", takeNo: 1), R.TakeRef(file: "b.mp4", takeNo: 3)])
        XCTAssertEqual(R.openTakeNo(mapping: refs, open: "b.mp4", takesByDate: ["a.mp4", "b.mp4"]), 3, "the service's number, not the date order")
        XCTAssertEqual(R.openTakeNo(mapping: [], open: "b.mp4", takesByDate: ["a.mp4", "b.mp4"]), 2, "no mapping: date order")
        XCTAssertEqual(R.openTakeNo(mapping: [], open: "z.mp4", takesByDate: ["a.mp4"]), 1)
    }

    // MARK: items only in a take

    func testNotesWords() {
        XCTAssertNil(R.notesBlock(open: true, tookBefore: true))
        XCTAssertEqual(R.notesBlock(open: false, tookBefore: false), "Notes open when the recording starts.")
        XCTAssertEqual(R.notesBlock(open: false, tookBefore: true), "Notes open when recording restarts.")
        XCTAssertEqual(NotesRules.block(.idle, tookBefore: true), "Notes open when recording restarts.")
        XCTAssertNil(NotesRules.block(.paused, tookBefore: true), "a paused take is open")
    }

    func testCloudGateAndTheRefusal() {
        XCTAssertTrue(R.cloudAccepts(takeOpen: true))
        XCTAssertFalse(R.cloudAccepts(takeOpen: false))
        XCTAssertTrue(R.isNotRecording(status: 409, data: Data(#"{"error":"not_recording"}"#.utf8)))
        XCTAssertFalse(R.isNotRecording(status: 409, data: Data(#"{"error":"stale"}"#.utf8)))
        XCTAssertFalse(R.isNotRecording(status: 400, data: Data(#"{"error":"not_recording"}"#.utf8)))
    }

    // MARK: the end sequence

    func testEndSequenceOrder() {
        XCTAssertEqual(R.endSteps(takeOpen: true), [.finishTake, .finalSnapshot, .recStop, .flushOutbox, .close])
        XCTAssertEqual(R.endSteps(takeOpen: false), [.finalSnapshot, .flushOutbox, .close])
        XCTAssertEqual(R.endSteps(takeOpen: true).last, .close, "the room closes only after the flush")
    }

    func testQuitWaitsThreeSecondsAtMost() {
        XCTAssertEqual(R.quitWait, 3)
        XCTAssertEqual(R.quitBudget(spent: 0), 3)
        XCTAssertEqual(R.quitBudget(spent: 1.25), 1.75, accuracy: 0.0001)
        XCTAssertEqual(R.quitBudget(spent: 9), 0)
        XCTAssertEqual(R.closeTimeout(spent: 9), 0.3, accuracy: 0.0001)
    }

    // MARK: the crashed folder

    func testRecoveryAnswers() {
        XCTAssertEqual(R.recoveryAnswer(status: 201), .settle)
        XCTAssertEqual(R.recoveryAnswer(status: 200), .settle)
        XCTAssertEqual(R.recoveryAnswer(status: 400), .settle)
        XCTAssertEqual(R.recoveryAnswer(status: 409), .settle)
        XCTAssertEqual(R.recoveryAnswer(status: 404), .dropAll)
        XCTAssertEqual(R.recoveryAnswer(status: 410), .dropAll)
        XCTAssertEqual(R.recoveryAnswer(status: 503), .keep)
        XCTAssertEqual(R.recoveryAnswer(status: nil), .keep)
    }

    private func item(_ kind: String, take: Int, ms: Int? = nil, eid: String? = nil) -> LedgerRules.OutboxItem {
        LedgerRules.OutboxItem(cid: UUID().uuidString, kind: kind, takeMs: ms, takeNo: take, macAt: 1, eid: eid)
    }

    func testOpenTakeFromTheMirrorAndTheOutbox() {
        let mirror = #"{"kind":"rec.start","take_no":1,"id":"a","seq":1}"# + "\n" + #"{"kind":"rec.stop","take_no":1,"id":"b","seq":2}"#
        XCTAssertNil(R.openTake(mirrorText: mirror, outbox: []))
        XCTAssertEqual(R.openTake(mirrorText: mirror, outbox: [item("rec.start", take: 2)]), 2)
        XCTAssertNil(R.openTake(mirrorText: mirror, outbox: [item("rec.start", take: 2), item("rec.stop", take: 2)]))
        XCTAssertEqual(R.openTake(mirrorText: #"{"kind":"rec.start","id":"a","seq":1}"#, outbox: []), 1, "a start with no number is the first")
    }

    func testAnOpenTakeGetsItsStopAtTheRecoveredLength() {
        let stop = R.synthStop(mirrorText: "", outbox: [item("rec.start", take: 2)], endMs: 95_000, macAt: 5, cid: "c")
        XCTAssertEqual(stop?.kind, "rec.stop"); XCTAssertEqual(stop?.takeNo, 2); XCTAssertEqual(stop?.takeMs, 95_000)
        XCTAssertNil(R.synthStop(mirrorText: "", outbox: [item("rec.start", take: 2), item("rec.stop", take: 2)], endMs: 1, macAt: 5, cid: "c"))
    }

    func testTheRunningSectionIsClosedAtTheTakesEnd() {
        let outbox = [item("rec.start", take: 1),
                      item("section.start", take: 1, ms: 0, eid: "s00000001"),
                      item("section.start", take: 1, ms: 40_000, eid: "s00000002"),
                      item("section.start", take: 2, ms: 0, eid: "s00000009")]
        XCTAssertEqual(R.openSection(mirrorText: "", outbox: outbox, takeNo: 1), "s00000002")
        XCTAssertNil(R.openSection(mirrorText: "", outbox: outbox, takeNo: 5))
        let edit = R.closingEdit(eid: "s00000002", takeNo: 1, endMs: 95_000, cid: "x")
        XCTAssertEqual(edit.action, .move); XCTAssertEqual(edit.endMs, 95_000); XCTAssertEqual(edit.takeNo, 1)
    }

    func testRoomFileNameAndOutboxKeepsTheTakeFile() {
        XCTAssertEqual(R.roomFileName, "ledger.room.json")
        let items = LedgerRules.items(for: ["rec.start"], takeMs: nil, takeNo: 2, macAt: 1, file: "Take 2.mp4") { "c1" }
        XCTAssertEqual(items.first?.file, "Take 2.mp4")
        XCTAssertEqual(LedgerRules.decodeOutbox(LedgerRules.encodeOutbox(items)).first?.file, "Take 2.mp4")
        XCTAssertNil(LedgerRules.items(for: ["rec.stop"], takeMs: 5, takeNo: 2, macAt: 1, file: "x.mp4") { "c2" }.first?.file)
    }
}
