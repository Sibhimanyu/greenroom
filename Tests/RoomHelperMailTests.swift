import Combine
import XCTest

/// The people helping: the private messages, what the service refuses, and the two operator places.
@MainActor final class RoomHelperMailTests: XCTestCase {

    private final class FakeLine: RoomHelperLine {
        var records: [CrewRules.Record]?
        var asked: [Int] = []
        let refusals = PassthroughSubject<String, Never>()
        var roomHelperRefusals: AnyPublisher<String, Never> { refusals.eraseToAnyPublisher() }
        var sent: [(cid: String, to: String)] = []
        var copies: [Bool] = []
        var refuses: String?
        func roomHelperSend(cid: String, to: String, text: String, inZoom: Bool) async -> (message: CrewRules.Message?, why: String?) {
            sent.append((cid, to))
            copies.append(inZoom)
            if let refuses { return (nil, refuses) }
            return (CrewRules.Message(seq: 1, id: "m1", from: CrewRules.Who(id: "host", name: "Host", role: "host"),
                                      to: to, text: text, at: 1), nil)
        }
        func roomHelperRecords(after: Int) async -> (records: [CrewRules.Record], last: Int)? {
            asked.append(after)
            guard let records else { return nil }
            return (records.filter { $0.seq > after }, max(after, records.map(\.seq).max() ?? 0))
        }
    }

    private func message(_ seq: Int, _ text: String, from: String = "Ada", role: String = "moderator", to: String = "host") -> CrewRules.Record {
        .message(CrewRules.Message(seq: seq, id: "m\(seq)", from: CrewRules.Who(id: from.lowercased(), name: from, role: role),
                                   to: to, text: text, at: Int64(seq)))
    }

    /// Day 29: the copy put on a hidden page of a line that went by the call is never a second line here.
    func testACopyForAHiddenPageIsNotShownHere() async {
        let line = FakeLine(), talk = RoomHelperChat(line: line)
        talk.open(UUID())
        talk.copy("Ready?", to: "crew:c1")
        for _ in 0..<20 where line.sent.isEmpty { await Task.yield() }
        XCTAssertEqual(line.sent.map(\.to), ["c1"])
        XCTAssertEqual(line.copies, [true])
        XCTAssertTrue(talk.lines.isEmpty)
        line.records = [.message(CrewRules.Message(
            seq: 1, id: "m1", from: CrewRules.Who(id: CrewRules.hostId, name: "Host", role: "host"), to: "c1",
            text: "Ready?", at: Int64(Date().timeIntervalSince1970 * 1000), inZoom: true))]
        await talk.follow(now: 100)?.value
        XCTAssertTrue(talk.lines.isEmpty, "the call\u{2019}s line is the one here")
    }

    func testTheyWaitTheirTurnAndStayUntilOK() {
        var notes = RoomHelperNotes()
        let three = ["one", "two", "three"].enumerated().map { RoomHelperNote(id: "n\($0.offset)", text: $0.element) }
        notes.arrive(three)
        notes.arrive([three[2]])
        XCTAssertEqual(notes.waiting.map(\.text), ["one", "two", "three"])
        XCTAssertEqual(RoomHelperNotes.more(notes.waiting.count - 1), "2 more")
        XCTAssertNil(RoomHelperNotes.more(0))
        notes.ok("n0")
        notes.arrive([three[0]])
        XCTAssertEqual(notes.waiting.map(\.text), ["two", "three"], "pressed is gone for good")
    }

    private let optics = SavedRoom(name: "Optics")

    private func model(_ change: (inout RoomModel) -> Void = { _ in }) -> RoomModel {
        var m = RoomModel(room: optics)
        m.helperNotes = [RoomHelperNote(id: "m1", from: "Ada", text: "The mic is muted"),
                         RoomHelperNote(id: "m2", from: "Ada", text: "Still muted")]
        change(&m)
        return m
    }

    func testTheLineIsInTheRoomAndOnTheSlimBar() {
        let first = model().helperNotes[0]
        for onBar in [false, true] {
            XCTAssertEqual(RoomNotice.current(model(), onBar: onBar), .helper(first, more: 1))
        }
        XCTAssertEqual(RoomBarCard.current(model(), seenQuestions: []), .helper(first, more: 1))
        // Passing news waits behind it, and so does what only informs.
        XCTAssertEqual(RoomNotice.current(model { $0.toast = RoomToast(text: "Link copied", button: "OK") }), .helper(first, more: 1))
        let urgent = RoomProblem(kind: .stillHeard, text: "Guests may still hear you.", button: "OK")
        XCTAssertTrue(urgent.isUrgent)
        XCTAssertEqual(RoomNotice.current(model { $0.problem = urgent }), .problem(urgent))
        XCTAssertTrue(RoomBarG(model()).needsYou, "the small G says there is something")
    }

    func testVoiceOverSaysEachAsItArrives() {
        let none = model { $0.helperNotes = [] }
        XCTAssertEqual(RoomNewsRules.news(from: none, to: model()), ["Ada: The mic is muted", "Ada: Still muted"])
        XCTAssertEqual(RoomNewsRules.news(from: model(), to: model { $0.helperNotes.removeFirst() }), [])
    }

    // MARK: Private messages

    private func chat(_ line: FakeLine) -> RoomHelperChat {
        let chat = RoomHelperChat(line: line)
        chat.name = { ["ada": "Ada", "ravi": "Ravi Kumar"][$0] }
        chat.open(UUID(), at: Date(timeIntervalSince1970: 0))
        return chat
    }

    func testOnlyWhatPassedBetweenYouAndAHelperIsTaken() async {
        let line = FakeLine()
        line.records = [
            message(31_000, "The mic is muted"),
            message(32_000, "between us", to: "ravi"),
            message(33_000, "thanks", from: "host", role: "host", to: "ada"),
            message(34_000, "two", from: "Ravi"),
            .note(CrewRules.Note(seq: 35_000, id: "n", by: .init(id: "a", name: "Ada", role: "moderator"), text: "feedback",
                                 at: 35_000, take: nil, editedAt: nil, deleted: false)),
        ]
        let chat = chat(line)
        var changes = 0
        chat.changed = { changes += 1 }
        await chat.follow(now: 100)?.value
        XCTAssertEqual(chat.lines.map(\.text), ["The mic is muted", "thanks", "two"])
        XCTAssertEqual(chat.lines.map(\.partner), ["crew:ada", "crew:ada", "crew:ravi"])
        XCTAssertEqual(chat.lines.map(\.name), ["Ada", "You", "Ravi Kumar"])
        XCTAssertEqual(chat.lines.map(\.privateWith), ["Ada", "Ada", "Ravi Kumar"])
        XCTAssertFalse(chat.lines.contains(where: \.toEveryone))
        XCTAssertEqual(changes, 1)
        XCTAssertNil(chat.follow(now: 101), "not on every beat")
        chat.nudge()
        await chat.follow(now: 101)?.value
        XCTAssertEqual(line.asked.last, 35_000)
        XCTAssertEqual(changes, 1, "nothing new, nothing redrawn")
    }

    func testAnOlderVisitsMessagesAreNeverTaken() async {
        let line = FakeLine()
        line.records = [message(1_000, "last week")]
        let chat = RoomHelperChat(line: line)
        chat.open(UUID(), at: Date(timeIntervalSince1970: 1_000))
        await chat.follow(now: 100)?.value
        XCTAssertEqual(chat.lines, [])
    }

    func testAnAnswerThatLandsInAnotherVisitIsDropped() async {
        let line = FakeLine()
        line.records = [message(31_000, "for the last room")]
        let chat = chat(line)
        let reading = chat.follow(now: 100)
        chat.forget()
        await reading?.value
        XCTAssertEqual(chat.lines, [])
        XCTAssertNil(chat.follow(now: 200), "no room, nothing read")
    }

    func testAMessageShowsAtOnceAndOnceWhenItHasGone() async {
        let line = FakeLine()
        let chat = chat(line)
        chat.send("hello", to: "crew:ada") { XCTFail($0) }
        XCTAssertEqual(chat.lines.map(\.text), ["hello"])
        await settle()
        line.records = [message(1, "hello", from: "host", role: "host", to: "ada")]
        await chat.follow(now: 100)?.value
        XCTAssertEqual(chat.lines.map(\.text), ["hello"], "the pull brings the same record")
        XCTAssertEqual(line.sent.map(\.to), ["ada"])
    }

    func testOneThatDidNotGoSaysSoAndIsTheSameMessageWhenWrittenAgain() async {
        let line = FakeLine()
        line.refuses = "Not sent. Ada has left."
        let chat = chat(line)
        var said: [String] = []
        chat.send("hello", to: "crew:ada") { said.append($0) }
        await settle()
        XCTAssertEqual(said, ["Not sent. Ada has left."])
        XCTAssertEqual(chat.lines, [])
        line.refuses = nil
        chat.send("hello", to: "crew:ada") { said.append($0) }
        await settle()
        XCTAssertEqual(Set(line.sent.map(\.cid)).count, 1)
        XCTAssertEqual(chat.lines.map(\.text), ["hello"])
    }

    private func settle() async {
        for _ in 0..<20 { await Task.yield() }
    }

    // MARK: What the service refuses

    func testTheLineSaysOnlyWhatAPressWasAnswered() {
        let line = FakeLine()
        let mail = RoomHelperMail(line: line)
        var notes: RoomHelperNotes? = RoomHelperNotes()
        mail.read = { notes }
        mail.write = { notes = $0 }
        func kept() -> RoomHelperNotes? { notes }
        func put(_ value: RoomHelperNotes?) { notes = value }
        var changes = 0
        mail.changed = { changes += 1 }
        XCTAssertEqual(kept()?.waiting, [])
        let two = "Two operators are already in."
        line.refusals.send(two)
        line.refusals.send(two)
        XCTAssertEqual(kept()?.waiting.map(\.text), [two, two], "each press has its answer")
        XCTAssertEqual(changes, 2)
        put(nil)
        line.refusals.send(two)
        XCTAssertNil(kept(), "no room")
    }

    // MARK: The two operator places

    private let pending = [RoomHelperInvite(id: "1", email: "a@x.com", canRun: true),
                           RoomHelperInvite(id: "2", email: "b@x.com", canRun: true, state: "expired"),
                           RoomHelperInvite(id: "3", email: "c@x.com", canRun: true, state: "joined"),
                           RoomHelperInvite(id: "4", email: "d@x.com")]

    func testAPlaceIsTakenByJoiningOrByBeingInvited() {
        var state = RoomHelperState()
        XCTAssertEqual(RoomHelperRules.operatorsTaken(inRoom: 0, invites: pending, state: state), 1)
        XCTAssertEqual(RoomHelperRules.operatorsTaken(inRoom: 1, invites: pending, state: state), 2)
        state.outgoing = [RoomHelperOutgoing(email: "e@x.com", canRun: true), RoomHelperOutgoing(email: "f@x.com")]
        XCTAssertEqual(RoomHelperRules.operatorsTaken(inRoom: 0, invites: pending, state: state), 2)
        XCTAssertEqual(RoomHelperRules.operatorsTaken(inRoom: 0, invites: pending, state: state, except: ["E@x.com"]), 1,
                       "the one being sent does not count against itself")
        state.outgoing[0].failed = true
        state.withdrawing = ["1"]
        XCTAssertEqual(RoomHelperRules.operatorsTaken(inRoom: 0, invites: pending, state: state), 0)
    }

    func testNeverMoreOperatorsInvitedThanThereArePlaces() {
        XCTAssertNil(RoomHelperRules.cannotRun(2, taken: 0))
        XCTAssertNil(RoomHelperRules.cannotRun(1, taken: 1))
        XCTAssertEqual(RoomHelperRules.cannotRun(1, taken: 2), "Both operator places are taken.")
        XCTAssertEqual(RoomHelperRules.cannotRun(2, taken: 1), "There is room for one more operator.")
        XCTAssertEqual(RoomHelperRules.cannotRun(3, taken: 0), "There is room for two operators.")
    }

    func testMakeOperatorSaysWhyItCannotBeUsed() {
        let taken = RoomHelperRules.seatsTaken
        XCTAssertEqual(RoomHelperRules.rows(pending, runTaken: taken).last?.menu, [.sendAgain, .letRun, .withdraw])
        XCTAssertEqual(RoomHelperRules.rows(pending, runTaken: taken).last?.runTaken, taken)
        let moderator = RoomPerson(id: "crew:1", name: "Sam", tint: .honey, pass: .crew, place: "Moderator",
                                   menu: [.makeOperator, .remove], runTaken: taken)
        XCTAssertEqual(moderator.unavailable(.makeOperator), taken)
        XCTAssertNil(moderator.unavailable(.remove))
    }

    func testAPressWithBothPlacesTakenSaysWhyAndAsksNothing() {
        let engine = FakeRoom()
        let visit = RoomVisit(engine: engine, library: RoomLibrary(folder: FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)))
        let door = RoomEntrance(engine: engine, visit: visit)
        var shown = RoomModel(room: SavedRoom(name: "Optics"))
        shown.people = [RoomPerson(id: "crew:1", name: "Sam", tint: .honey, pass: .crew, place: "Moderator",
                                   menu: [.makeOperator, .remove], runTaken: RoomHelperRules.seatsTaken)]
        door.shown = { shown }
        var actions = RoomActions()
        door.wire(&actions)
        actions.personMenu("crew:1", .makeOperator)
        XCTAssertEqual(visit.state.toast?.text, "Both operator places are taken.")
        XCTAssertEqual(engine.asked.filter { $0.hasPrefix("role") }, [])
    }

    // MARK: Words

    func testTheOperatorIsDescribedByWhatTheJobCanDo() {
        XCTAssertEqual(RoomRole.operatorRole.line, "Runs the room with you: record, the audience screen and questions.")
        XCTAssertEqual(RoomHelperRules.operatorCan, "Record, the audience screen and questions")
    }
}
