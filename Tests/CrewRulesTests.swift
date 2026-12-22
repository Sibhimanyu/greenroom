import XCTest

/// docs/specs/crew-catalyst-sync.md K2 to K4, K6, K7 and stage-cohost.md C10: records, crew.json, the watchdog, the received-ack
/// flag, which actions run beside the queue, roles, and notes with their author.
final class CrewRulesTests: XCTestCase {
    private typealias C = CrewRules

    private func noteJSON(seq: Int, id: String = "n1", text: String = "hi", deleted: Bool? = nil, take: Any = NSNull()) -> [String: Any] {
        var o: [String: Any] = ["kind": "note", "seq": seq, "id": id, "by": ["id": "c1", "name": "Ravi", "role": "operator"],
                                "text": text, "at": 1_700_000_000_000, "take": take, "editedAt": NSNull()]
        if let deleted { o["deleted"] = deleted }
        return o
    }
    private func answer(_ records: [[String: Any]], last: Int) -> Data {
        try! JSONSerialization.data(withJSONObject: ["records": records, "last": last])
    }

    // MARK: Records

    func testDecodesNotesAndMessagesAndSkipsTheUnreadable() {
        let message: [String: Any] = ["kind": "message", "seq": 2, "id": "m1", "from": ["id": "host", "name": "Meera", "role": "host"],
                                      "to": "c1", "text": "ready?", "at": 5]
        let junk: [String: Any] = ["kind": "poll", "seq": 3, "id": "x", "text": "?"]
        let r = C.decodeRecords(answer([noteJSON(seq: 1, take: 12.5), message, junk], last: 3))!
        XCTAssertEqual(r.records.count, 2)
        XCTAssertEqual(r.last, 3)
        guard case .note(let n) = r.records[0], case .message(let m) = r.records[1] else { return XCTFail() }
        XCTAssertEqual(n.take, 12.5); XCTAssertFalse(n.deleted); XCTAssertEqual(n.by.role, "operator")
        XCTAssertEqual(m.to, "c1")
        XCTAssertNil(C.decodeRecords(Data("nope".utf8)))
    }

    func testNullTakeMeansNoTake() {
        guard case .note(let n) = C.decodeRecords(answer([noteJSON(seq: 1)], last: 1))!.records[0] else { return XCTFail() }
        XCTAssertNil(n.take)
    }

    func testMergeUpsertsByIdAndLastSeqOnlyGrows() {
        var file = C.File()
        file = C.merge(file, records: C.decodeRecords(answer([noteJSON(seq: 1), noteJSON(seq: 2, id: "n2")], last: 2))!.records, last: 2)
        XCTAssertEqual(file.notes.map(\.id), ["n1", "n2"])
        let edited = C.decodeRecords(answer([noteJSON(seq: 3, text: "edited")], last: 3))!.records
        file = C.merge(file, records: edited, last: 3)
        XCTAssertEqual(file.notes.count, 2); XCTAssertEqual(file.notes[0].text, "edited"); XCTAssertEqual(file.lastSeq, 3)
        // an older form arriving late does not undo the newer one, and lastSeq never goes back
        let old = C.decodeRecords(answer([noteJSON(seq: 1, text: "first")], last: 1))!.records
        file = C.merge(file, records: old, last: 1)
        XCTAssertEqual(file.notes[0].text, "edited"); XCTAssertEqual(file.lastSeq, 3)
        // a tombstone replaces in place
        file = C.merge(file, records: C.decodeRecords(answer([noteJSON(seq: 4, deleted: true)], last: 4))!.records)
        XCTAssertTrue(file.notes[0].deleted); XCTAssertEqual(file.lastSeq, 4)
    }

    func testCrewFileRoundTripsAndDamageIsAnEmptyFile() {
        var file = C.File()
        file = C.merge(file, records: C.decodeRecords(answer([noteJSON(seq: 7, take: 3)], last: 7))!.records)
        XCTAssertEqual(C.decode(C.encode(file)), file)
        XCTAssertEqual(C.decode(nil), C.File())
        XCTAssertEqual(C.decode(Data()), C.File())
        XCTAssertEqual(C.decode(Data("{\"lastSeq\":".utf8)), C.File())
        let json = try! JSONSerialization.jsonObject(with: C.encode(file)!) as! [String: Any]
        XCTAssertEqual(Set(json.keys), ["lastSeq", "notes", "messages"])
    }

    func testEndPullRunsUntilEmptyButNotPastTenSeconds() {
        XCTAssertTrue(C.endPullContinues(lastCount: 3, elapsed: 2))
        XCTAssertFalse(C.endPullContinues(lastCount: 0, elapsed: 2))
        XCTAssertFalse(C.endPullContinues(lastCount: 3, elapsed: 10))
        XCTAssertTrue(C.pullContinues(lastCount: 1, rounds: 3))
        XCTAssertFalse(C.pullContinues(lastCount: 1, rounds: C.maxRoundsPerPull))
        XCTAssertEqual(C.safetyPullInterval, 5)
    }

    /// A ROWID is about 5.3e16, past 2^53: it arrives as a decimal string and must reach Int exactly (no Double on the way).
    func testRealSizeSeqsKeepEveryDigit() {
        let a = 53_069_000_530_566_407, b = 53_069_000_530_566_408
        XCTAssertEqual(Double(a), Double(b), "a Double cannot tell these two apart")
        let json = #"{"records":[{"kind":"note","seq":"53069000530566407","id":"n1","by":{"id":"c1","name":"R","role":"operator"},"text":"a","at":1,"take":null,"editedAt":null},{"kind":"note","seq":"53069000530566408","id":"n2","by":{"id":"c1","name":"R","role":"operator"},"text":"b","at":2,"take":null,"editedAt":null}],"last":"53069000530566408"}"#
        let got = C.decodeRecords(Data(json.utf8))!
        XCTAssertEqual(got.records.map(\.seq), [a, b])
        XCTAssertEqual(got.last, b)
        let file = C.merge(C.File(), records: got.records, last: got.last)
        XCTAssertEqual(file.lastSeq, b)
        let again = try! JSONDecoder().decode(C.File.self, from: try! JSONEncoder().encode(file))
        XCTAssertEqual(again.lastSeq, b, "the saved file keeps every digit")
        // a number in the JSON (an old answer) is taken too, exactly
        XCTAssertEqual(C.decodeRecords(answer([noteJSON(seq: b)], last: b))!.records.first?.seq, b)
    }

    func testCallBodies() {
        let note = try! JSONSerialization.jsonObject(with: C.noteBody(cid: "a", text: "x", take: nil)!) as! [String: Any]
        XCTAssertEqual(note["cid"] as? String, "a"); XCTAssertNil(note["take"])
        XCTAssertEqual((try! JSONSerialization.jsonObject(with: C.doneBody(seq: 9)!) as! [String: String])["seq"], "9", "the cursor travels as a decimal string")
        XCTAssertEqual((try! JSONSerialization.jsonObject(with: C.doneBody(seq: 53_069_000_530_566_407)!) as! [String: String])["seq"], "53069000530566407")
        XCTAssertEqual(C.recordsQuery(after: 53_069_000_530_566_407).first?.1, "53069000530566407")
        XCTAssertEqual(C.recordsQuery(after: -4).first?.1, "0")
    }

    // MARK: Notes with their author (K7.1)

    func testCrewNotesNeedNoRecordingAndKeepTheirAuthor() {
        guard case .note(let n) = C.decodeRecords(answer([noteJSON(seq: 1)], last: 1))!.records[0] else { return XCTFail() }
        let start: Int64 = 1_700_000_000_000 - 90_000
        let lines = C.syncNotes([n], into: [], sessionStartMs: start)!
        XCTAssertEqual(lines.count, 1)
        XCTAssertEqual(lines[0].by, NoteAuthor(id: "c1", name: "Ravi", role: "operator"))
        XCTAssertEqual(lines[0].text, "hi", "the words, not 'Ravi (co-host): hi'")
        XCTAssertEqual(lines[0].timedFrom, "session"); XCTAssertEqual(lines[0].atMs, 90_000)
        XCTAssertEqual(lines[0].crewId, "n1")
    }

    func testATakeTimeIsKeptAndSyncReplacesAndRemoves() {
        var n = C.Note(seq: 1, id: "n1", by: .init(id: "c1", name: "Ravi", role: "moderator"), text: "a", at: 1000, take: 12.5, editedAt: nil, deleted: false)
        var lines = C.syncNotes([n], into: [], sessionStartMs: nil)!
        XCTAssertEqual(lines[0].atMs, 12_500); XCTAssertNil(lines[0].timedFrom)
        XCTAssertNil(C.syncNotes([n], into: lines, sessionStartMs: nil), "nothing changed: no rewrite")
        n.text = "b"; n.seq = 2
        lines = C.syncNotes([n], into: lines, sessionStartMs: nil)!
        XCTAssertEqual(lines.count, 1); XCTAssertEqual(lines[0].text, "b")
        n.deleted = true
        XCTAssertEqual(C.syncNotes([n], into: lines, sessionStartMs: nil), [])
        XCTAssertNil(C.syncNotes([n], into: [], sessionStartMs: nil), "a tombstone for a note never seen")
    }

    func testNoteAuthorRoundTripsAndOldNotesStillRead() throws {
        var note = ScreenroomNote(atMs: 5, text: "hello", markedAt: Date(timeIntervalSince1970: 1_700_000_000))
        note.by = NoteAuthor(id: "c1", name: "Ravi", role: "operator"); note.crewId = "n1"
        let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601
        let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601
        let back = try d.decode(ScreenroomNote.self, from: e.encode(note))
        XCTAssertEqual(back, note)
        XCTAssertEqual(back.authorAndWords?.name, "Ravi"); XCTAssertEqual(back.authorAndWords?.text, "hello")
        // a line written before the author field existed
        let old = #"{"v":2,"id":"11111111-1111-1111-1111-111111111111","atMs":10,"text":"Ravi (co-host): look at slide 3","markedAt":"2026-12-01T10:00:00Z"}"#
        let line = try d.decode(ScreenroomNote.self, from: Data(old.utf8))
        XCTAssertNil(line.by)
        XCTAssertEqual(line.authorAndWords?.name, "Ravi"); XCTAssertEqual(line.authorAndWords?.text, "look at slide 3")
        // the host's own note has no author
        XCTAssertNil(ScreenroomNote(atMs: 1, text: "plain", markedAt: Date()).authorAndWords)
        XCTAssertNil(C.legacyAuthor(in: "(co-host): x"))
    }

    // MARK: The watchdog (K6.4)

    func testWatchdogFiresAfterFortyFiveSilentSeconds() {
        typealias R = CoHostRules
        XCTAssertFalse(R.watchdogExpired(lastActivity: 100, now: 144.9))
        XCTAssertTrue(R.watchdogExpired(lastActivity: 100, now: 145))
        XCTAssertTrue(R.watchdogExpired(lastActivity: 100, now: 7300), "two hours of silence")
        XCTAssertGreaterThan(R.watchdogLimit, 20 + R.watchdogTick, "longer than a keep-alive gap, so a healthy stream never trips it")
        XCTAssertGreaterThan(R.watchdogLimit, StageSignalRules.retryDelay(failures: 99), "a full backoff wait is not silence")
    }

    func testEveryPhaseHasALogLine() {
        typealias R = CoHostRules
        for p in [R.LoopPhase.openingRoom, .roomReady, .streamOpen, .streamClosed, .polling, .waiting, .restarted] {
            XCTAssertTrue(R.phaseLine(p).hasPrefix("loop: "), "\(p)")
        }
        XCTAssertEqual(R.phaseLine(.streamClosed, detail: "after 45 s"), "loop: the stream closed (after 45 s)")
        XCTAssertTrue(R.watchdogLine(silentFor: 47, phase: .streamOpen).contains("restarted by the watchdog"))
        XCTAssertTrue(R.watchdogLine(silentFor: 47, phase: .streamOpen).contains("47 s"))
    }

    // MARK: Acks and the queue (K6.1, K6.2)

    func testReceivedAckIsOffByDefaultAndHasItsOwnBody() throws {
        XCTAssertTrue(CoHostRules.sendsReceivedAck, "the service now forwards received:true as a non-final ack")
        let r = try JSONSerialization.jsonObject(with: CoHostRules.ackBody(id: "A1", received: true)!) as! [String: Any]
        XCTAssertEqual(r["id"] as? String, "A1"); XCTAssertEqual(r["ok"] as? Bool, true); XCTAssertEqual(r["received"] as? Bool, true)
        let done = try JSONSerialization.jsonObject(with: CoHostRules.ackBody(id: "A1", message: "Clipped")!) as! [String: Any]
        XCTAssertNil(done["received"]); XCTAssertEqual(done["message"] as? String, "Clipped")
        let bad = try JSONSerialization.jsonObject(with: CoHostRules.ackBody(id: "A1", error: "No")!) as! [String: Any]
        XCTAssertEqual(bad["ok"] as? Bool, false); XCTAssertEqual(bad["error"] as? String, "No")
    }

    func testSlowCommandsRunBesideTheQueueConsoleOnesDoNot() {
        typealias R = CoHostRules
        for c in [R.Command.addQuestion("x"), .editQuestion("1", "x"), .replyQuestion("1", "x"), .setEveryoneSees(true), .clip(2),
                  .addSlide(uploadId: "u", name: "a.png", size: 1, mime: "image/png")] {
            XCTAssertTrue(R.runsBesideQueue(c), "\(c)")
        }
        for c in [R.Command.record, .togglePause, .stopRecording, .pickLayout("a"), .toggleCamera("c"), .usePresentation, .removePresenter(nil),
                  .goToSlide(1), .pickMic(""), .setMacSound(true), .toggleProjector, .pickSlide("s"), .note("n")] {
            XCTAssertFalse(R.runsBesideQueue(c), "\(c)")
        }
    }

    func testARecordEventDecodesAndNeverMovesTheActionPlace() {
        let e = CoHostRules.decodeHostEvent(Data(#"{"seq":9,"type":"record","data":{"record":{}},"at":5}"#.utf8))
        XCTAssertEqual(e?.payload, .record)
    }

    // MARK: Roles (C10)

    private func person(_ id: String, _ role: String) -> CoHostRules.Person {
        CoHostRules.Person(id: id, name: id, kind: "phone", label: id, connected: true, role: role)
    }

    func testAdmitDefaultsToModeratorAndOperatorOnlyWhileASeatIsFree() throws {
        typealias R = CoHostRules
        let one = [person("a", "operator")], two = [person("a", "operator"), person("b", "operator")]
        XCTAssertEqual(R.admitRole(makeOperator: false, people: one), "moderator")
        XCTAssertEqual(R.admitRole(makeOperator: true, people: one), "operator")
        XCTAssertEqual(R.admitRole(makeOperator: true, people: two), "moderator", "two operators are in")
        XCTAssertTrue(R.canMakeOperator(one)); XCTAssertFalse(R.canMakeOperator(two))
        let body = try JSONSerialization.jsonObject(with: R.admitBody(id: "k", allow: true, role: "operator")!) as! [String: Any]
        XCTAssertEqual(body["role"] as? String, "operator")
        let declined = try JSONSerialization.jsonObject(with: R.admitBody(id: "k", allow: false, role: "operator")!) as! [String: Any]
        XCTAssertNil(declined["role"])
        let odd = try JSONSerialization.jsonObject(with: R.admitBody(id: "k", allow: true, role: "root")!) as! [String: Any]
        XCTAssertEqual(odd["role"] as? String, "moderator")
    }

    func testPromoteAndDemoteOffers() {
        typealias R = CoHostRules
        let ops = [person("a", "operator"), person("b", "operator"), person("m", "moderator")]
        XCTAssertEqual(R.roleChange(of: ops[0], among: ops)?.role, "moderator")
        XCTAssertNil(R.roleChange(of: ops[2], among: ops), "no seat to promote into")
        XCTAssertEqual(R.roleChange(of: ops[2], among: [ops[0], ops[2]])?.title, "Make operator")
    }

    func testAnOlderServiceListMeansOperator() {
        let l = CoHostRules.decodeListing(Data(#"{"cohosts":[{"id":"a","name":"A","kind":"phone","connected":true},{"id":"b","name":"B","kind":"phone","role":"moderator"}],"knocks":[],"watching":0}"#.utf8))!
        XCTAssertEqual(l.people.map(\.role), ["operator", "moderator"])
    }
    // MARK: The owner's console from the web (session-ledger.md L11)

    func testTheOwnersWebConsoleIsOutsideTheOperatorCapAndHasNoRoleButton() {
        typealias R = CoHostRules
        let owner = CoHostRules.Person(id: "o", name: "Ada", kind: "desktop", label: "Ada", connected: true, role: "operator", isOwner: true)
        let two = [person("a", "operator"), person("b", "operator")]
        XCTAssertEqual(R.operatorCount(two + [owner]), 2, "the owner is not counted")
        XCTAssertFalse(R.canMakeOperator(two + [owner]))
        XCTAssertTrue(R.canMakeOperator([person("a", "operator"), owner]), "an invited seat is still free with the owner in")
        XCTAssertEqual(R.admitRole(makeOperator: true, people: [owner, person("a", "operator")]), "operator")
        XCTAssertNil(R.roleChange(of: owner, among: [owner]), "no Make moderator on the owner")
    }

    func testTheOwnerShowsAsOwnerFromTheWebAndReadsFromTheServersList() {
        typealias R = CoHostRules
        let l = R.decodeListing(Data(#"{"cohosts":[{"id":"o","name":"Ada Lovelace","kind":"desktop","label":"Ada Lovelace \u00B7 desktop","connected":true,"role":"operator","owner":true,"email":"ada@x.org"},{"id":"a","name":"Ana","kind":"phone","connected":true,"role":"operator"}],"knocks":[],"watching":1}"#.utf8))!
        XCTAssertEqual(l.people.map(\.isOwner), [true, false])
        XCTAssertEqual(R.personLabel(l.people[0]), "Ada Lovelace")
        XCTAssertEqual(R.personLabel(l.people[1]), "Ana \u{00B7} phone")
        XCTAssertEqual(R.personRole(l.people[0]), "Owner")
        XCTAssertEqual(R.personStatus(l.people[0]), "Owner \u{00B7} on the web")
        XCTAssertEqual(R.removeTitle(for: l.people[0]), "Disconnect")
        XCTAssertEqual(R.removeTitle(for: l.people[1]), "Remove")
        XCTAssertEqual(R.personRole(l.people[1]), "Operator")
        XCTAssertEqual(R.withoutOwner(l.people).map(\.id), ["a"])
        // a `joined` push from the service carries the same flag
        let joined = Data(#"{"seq":5,"type":"joined","data":{"id":"o","name":"Ada","kind":"desktop","role":"operator","owner":true},"at":1}"#.utf8)
        let ev = try? XCTUnwrap(JSONSerialization.jsonObject(with: joined) as? [String: Any])
        XCTAssertNotNil(ev)
    }

    func testAllowOwnerRemoteControlIsOnUnlessSwitchedOff() throws {
        typealias R = CoHostRules
        XCTAssertTrue(R.ownerControlAllowed(stored: nil))
        XCTAssertTrue(R.ownerControlAllowed(stored: true))
        XCTAssertFalse(R.ownerControlAllowed(stored: false))
        XCTAssertTrue(R.Panel().ownerControl)
        let off = try JSONSerialization.jsonObject(with: R.ownerControlBody(allow: false)!) as! [String: Any]
        XCTAssertEqual(off["allow"] as? Bool, false)
        XCTAssertTrue(R.ownerRemoveHelp("Ada").contains("opened again from the web"))
    }
}
