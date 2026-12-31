import XCTest

/// Notes with their author, reactions, and the host's private messages (crew-catalyst-sync K7, stage-cohost C8 to C10).
final class CrewNotesAndMessagesTests: XCTestCase {
    private typealias M = CrewMessagesRules
    private let utc = TimeZone(identifier: "UTC")!

    private func note(text: String = "hi", by: NoteAuthor? = nil, timedFrom: String? = nil, atMs: Int = 252_000,
                      reactions: [String: [NoteReactor]]? = nil) -> ScreenroomNote {
        var n = ScreenroomNote(atMs: atMs, text: text, markedAt: Date(timeIntervalSince1970: 1_700_000_000 + 60))
        n.by = by; n.timedFrom = timedFrom; n.reactions = reactions
        return n
    }
    private let ravi = NoteAuthor(id: "c1", name: "Ravi K", role: "operator")

    // MARK: Byline

    func testBylineNamesWhoAndRole() {
        XCTAssertEqual(NoteByline.byline(name: "Ravi K", role: "operator"), "Ravi K \u{00B7} Operator")
        XCTAssertEqual(NoteByline.byline(name: "Zoya", role: "moderator"), "Zoya \u{00B7} Moderator")
        XCTAssertEqual(NoteByline.byline(name: "Ravi", role: nil), "Ravi")
    }

    func testCrewNoteLineHasAuthorClockAndTake() {
        let line = NoteByline.line(for: note(by: ravi), live: true, timeZone: utc)
        XCTAssertEqual(line.byline, "Ravi K \u{00B7} Operator")
        XCTAssertEqual(line.clock, "22:14")   // 1_700_000_060 s = 2023-11-14 22:14 UTC
        XCTAssertEqual(line.take, "at 4:12 in the take")
        XCTAssertEqual(line.caption, "Ravi K \u{00B7} Operator \u{00B7} 22:14")
    }

    func testNoTakeTimeWhenTimedFromTheSessionStart() {
        XCTAssertNil(NoteByline.line(for: note(by: ravi, timedFrom: "session"), live: true, timeZone: utc).take)
    }

    func testHostNoteIsYouLiveAndHasNoBylineLater() {
        let own = note()
        XCTAssertEqual(NoteByline.line(for: own, live: true, timeZone: utc).byline, "You")
        XCTAssertNil(NoteByline.line(for: own, live: false, timeZone: utc).byline)
        let viaService = note(by: NoteAuthor(id: "host", name: "Meera S", role: "host"))
        XCTAssertEqual(NoteByline.line(for: viaService, live: true, timeZone: utc).byline, "You")
        XCTAssertEqual(NoteByline.line(for: viaService, live: false, timeZone: utc).byline, "Meera S \u{00B7} Host")
    }

    func testOldNoteGivesItsAuthorAndWordsApart() {
        let old = note(text: "Ravi (co-host): slide 4 is late")
        let line = NoteByline.line(for: old, live: false, timeZone: utc)
        XCTAssertEqual(line.byline, "Ravi")
        XCTAssertEqual(line.words, "slide 4 is late")
        XCTAssertEqual(NoteByline.lastLine(old), "Ravi: slide 4 is late")
        XCTAssertEqual(NoteByline.exportText(for: old), "Ravi: slide 4 is late")
    }

    func testExportTextAndLastLine() {
        XCTAssertEqual(NoteByline.exportText(for: note(text: "x", by: ravi)), "Ravi K \u{00B7} Operator: x")
        XCTAssertEqual(NoteByline.exportText(for: note(text: "mine")), "mine")
        XCTAssertEqual(NoteByline.lastLine(note(text: "mine")), "mine")
    }

    func testNoteAuthorSurvivesTheFileRoundTrip() throws {
        let n = note(text: "a", by: ravi, reactions: ["+1": [NoteReactor(id: "c2", name: "Zoya")]])
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        XCTAssertEqual(try dec.decode(ScreenroomNote.self, from: enc.encode(n)), n)
    }

    // MARK: Reactions

    private func people(_ ids: [String]) -> [NoteReactor] { ids.map { NoteReactor(id: $0, name: $0 == "host" ? "Meera" : "P\($0)") } }

    func testChipsAreInTheFixedOrderWithCountsAndMine() {
        let r: [String: [NoteReactor]] = ["important": people(["c1"]), "+1": people(["c1", "host"]), "done": [], "wow": people(["c3"])]
        let chips = NoteReactions.chips(r)
        XCTAssertEqual(chips.map(\.key), ["+1", "important"])      // "done" is empty, "wow" is not in the set
        XCTAssertEqual(chips[0].count, 2)
        XCTAssertTrue(chips[0].mine); XCTAssertFalse(chips[1].mine)
        XCTAssertEqual(chips[0].names, "Pc1, You")
        XCTAssertEqual(NoteReactions.summary(r), "\u{1F44D} 2  \u{2757} 1")
        XCTAssertTrue(NoteReactions.chips(nil).isEmpty)
        XCTAssertTrue(NoteReactions.hostGave("+1", in: r)); XCTAssertFalse(NoteReactions.hostGave("done", in: r))
    }

    func testReactionsDecodeTolerantlyAndKeepThroughMerge() {
        let o: [String: Any] = ["kind": "note", "seq": 4, "id": "n1", "by": ["id": "c1", "name": "Ravi", "role": "operator"], "text": "t", "at": 1,
                                "reactions": ["+1": [["id": "c2", "name": "Zoya"], ["name": "no id"], "junk"], "done": [], "bad": "x"]]
        guard case .note(let n)? = CrewRules.decodeRecord(o) else { return XCTFail() }
        XCTAssertEqual(n.reactions, ["+1": [NoteReactor(id: "c2", name: "Zoya")]])
        var plain = o; plain["reactions"] = nil
        guard case .note(let p)? = CrewRules.decodeRecord(plain) else { return XCTFail() }
        XCTAssertNil(p.reactions)
        // A later record with a reaction replaces the note in place; the note line in notes.jsonl carries it.
        let file = CrewRules.merge(CrewRules.File(), records: [.note(p)])
        let next = CrewRules.merge(file, records: [.note(n)])
        XCTAssertEqual(next.notes.count, 1)
        let lines = CrewRules.syncNotes(next.notes, into: [], sessionStartMs: nil)
        XCTAssertEqual(lines?.first?.reactions, n.reactions)
        let again = CrewRules.syncNotes(next.notes, into: lines!, sessionStartMs: nil)
        XCTAssertNil(again)
    }

    func testAnOldCrewJsonWithoutReactionsStillReads() {
        let old = #"{"lastSeq":2,"messages":[],"notes":[{"seq":2,"id":"n","by":{"id":"c","name":"R","role":"operator"},"text":"t","at":5,"deleted":false}]}"#
        let f = CrewRules.decode(Data(old.utf8))
        XCTAssertEqual(f.notes.count, 1)
        XCTAssertNil(f.notes[0].reactions)
    }

    func testReactBodyAndMessageBody() throws {
        let r = try JSONSerialization.jsonObject(with: CrewRules.reactBody(cid: "k", reaction: "done", on: true)!) as! [String: Any]
        XCTAssertEqual(r["reaction"] as? String, "done"); XCTAssertEqual(r["on"] as? Bool, true); XCTAssertEqual(r["cid"] as? String, "k")
        let m = try JSONSerialization.jsonObject(with: CrewRules.messageBody(cid: "k", to: "c1", text: String(repeating: "a", count: 1200))!) as! [String: Any]
        XCTAssertEqual((m["text"] as? String)?.count, 1000); XCTAssertEqual(m["to"] as? String, "c1")
    }

    // MARK: Messages

    private func msg(_ seq: Int, from: String, to: String, _ text: String, at: Int64? = nil, name: String? = nil) -> CrewRules.Message {
        CrewRules.Message(seq: seq, id: "m\(seq)", from: .init(id: from, name: name ?? (from == "host" ? "Meera" : "P\(from)"), role: from == "host" ? "host" : "moderator"),
                          to: to, text: text, at: at ?? Int64(seq) * 1000)
    }
    private func who(_ id: String, _ name: String, _ role: String = "moderator") -> CrewRules.Who { .init(id: id, name: name, role: role) }

    func testOnlyTheHostsConversationsAreListed() {
        let all = [msg(1, from: "c1", to: "host", "hi"), msg(2, from: "c1", to: "c2", "secret"), msg(3, from: "host", to: "c1", "hello")]
        XCTAssertEqual(M.hostMessages(all).map(\.id), ["m1", "m3"])
        XCTAssertEqual(M.partner(of: all[0]), "c1"); XCTAssertEqual(M.partner(of: all[2]), "c1"); XCTAssertNil(M.partner(of: all[1]))
    }

    func testUnreadCountsTheirMessagesAfterTheReadPoint() {
        let all = [msg(1, from: "c1", to: "host", "a"), msg(2, from: "host", to: "c1", "b"), msg(3, from: "c1", to: "host", "c"), msg(4, from: "c2", to: "host", "d")]
        XCTAssertEqual(M.unread(all, from: "c1", readSeq: [:]), 2)
        XCTAssertEqual(M.unread(all, from: "c1", readSeq: ["c1": 1]), 1)
        XCTAssertEqual(M.unread(all, from: "c1", readSeq: ["c1": 3]), 0)
        XCTAssertEqual(M.newestSeq(all, with: "c1"), 3)
        let rows = M.rows(messages: all, people: [who("c1", "Ravi"), who("c2", "Zoya")], peopleKnown: true, readSeq: [:])
        XCTAssertEqual(M.unreadTotal(rows), 3)
        XCTAssertNil(M.badge(0)); XCTAssertEqual(M.badge(3), "3"); XCTAssertEqual(M.badge(12), "9+")
    }

    func testConversationsAreNewestFirstThenPeopleWithNoThread() {
        let all = [msg(1, from: "c1", to: "host", "old"), msg(5, from: "c2", to: "host", "newest"), msg(3, from: "host", to: "c3", "mid")]
        let people = [who("c1", "Ravi"), who("c2", "Zoya"), who("c3", "Asha"), who("c5", "Mia"), who("c4", "Ben")]
        let rows = M.rows(messages: all, people: people, peopleKnown: true, readSeq: [:])
        XCTAssertEqual(rows.map(\.id), ["c2", "c3", "c1", "c4", "c5"])
        XCTAssertEqual(rows[1].last, "You: mid")
        XCTAssertEqual(rows[3].last, "No messages yet")
    }

    func testSomeoneWhoLeftKeepsTheirThreadMarkedLeft() {
        let all = [msg(1, from: "c9", to: "host", "bye", name: "Kai")]
        let rows = M.rows(messages: all, people: [who("c1", "Ravi")], peopleKnown: true, readSeq: [:])
        XCTAssertEqual(rows.first?.name, "Kai")
        XCTAssertEqual(rows.first?.left, true)
        XCTAssertEqual(M.rows(messages: all, people: [], peopleKnown: false, readSeq: [:]).first?.left, false)
    }

    func testThreadIsOldestFirstAndSendRules() {
        let all = [msg(3, from: "host", to: "c1", "c"), msg(1, from: "c1", to: "host", "a"), msg(2, from: "c2", to: "host", "other")]
        XCTAssertEqual(M.thread(all, with: "c1").map(\.text), ["a", "c"])
        XCTAssertNotNil(M.sendBlock(text: "  ", left: false, connected: true))
        XCTAssertNotNil(M.sendBlock(text: "x", left: true, connected: true))
        XCTAssertNotNil(M.sendBlock(text: "x", left: false, connected: false))
        XCTAssertNil(M.sendBlock(text: "x", left: false, connected: true))
        XCTAssertEqual(M.cleaned("  hi \n"), "hi")
    }

    func testASentMessageIsNotDoubledWhenThePullBringsIt() {
        let sent = msg(7, from: "host", to: "c1", "ok")
        var file = CrewRules.File(); file.messages = [msg(1, from: "c1", to: "host", "q")]
        XCTAssertEqual(M.combined(file, pending: [sent]).count, 2)
        file = CrewRules.merge(file, records: [.message(sent)])
        XCTAssertEqual(M.combined(file, pending: [sent]).count, 2)
    }

    func testCrewJsonMessagesReadForTheSessionPage() throws {
        var file = CrewRules.File()
        file.messages = [msg(2, from: "host", to: "c1", "later", at: 9000), msg(1, from: "c1", to: "host", "first", at: 1000), msg(3, from: "c2", to: "c3", "private", at: 500)]
        let back = CrewRules.decode(CrewRules.encode(file))
        let threads = M.pageThreads(back.messages)
        XCTAssertEqual(threads.count, 1)
        XCTAssertEqual(threads[0].name, "Pc1")
        XCTAssertEqual(threads[0].messages.map(\.text), ["first", "later"])
    }

    // MARK: Rename (an operator renames the session)

    func testTitleEventDecodes() {
        let json = #"{"seq":9,"type":"title","at":5,"data":{"title":"  Design Elements, Part 3 ","by":"Ravi K"}}"#
        let e = CoHostRules.decodeHostEvent(Data(json.utf8))
        XCTAssertEqual(e?.title, CoHostRules.TitleChange(title: "Design Elements, Part 3", by: "Ravi K"))
        XCTAssertEqual(e?.payload, .other)
        XCTAssertEqual(e?.seq, 9)
    }

    func testBlankOrMissingTitleIsIgnoredAndByDefaults() {
        let blank = #"{"seq":1,"type":"title","data":{"title":"   ","by":"R"}}"#
        XCTAssertNil(CoHostRules.decodeHostEvent(Data(blank.utf8))?.title)
        let noBy = #"{"seq":2,"type":"title","data":{"title":"New"}}"#
        XCTAssertEqual(CoHostRules.decodeHostEvent(Data(noBy.utf8))?.title?.by, "a co-host")
    }

    func testRenameRuleAndLog() {
        XCTAssertEqual(CoHostRules.renamedTitle(String(repeating: "a", count: 100))?.count, 80)
        XCTAssertNil(CoHostRules.renamedTitle(" \n"))
        XCTAssertEqual(CoHostRules.renameLog(title: "Part 3", by: "Ravi K"), "Session renamed to Part 3 by Ravi K")
    }
}
