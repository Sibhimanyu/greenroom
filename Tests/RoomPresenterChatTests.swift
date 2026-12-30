import XCTest

/// The chat with a presenter whose screen is shared: the words on the line, whose seat is whose, the one shared
/// conversation and who may write in it, and that none of it can reach a screen others see, a recording or the disk.
@MainActor final class RoomPresenterChatTests: XCTestCase {
    private final class Line: RoomPresenterLine {
        var chatters: [StageChatter] = [StageChatter(slot: 1, seat: "A", name: "Maya"),
                                        StageChatter(slot: 2, seat: "B", name: "")]
        var chatHeard: ((StageChatWord, String) -> Void)?
        var said: [(words: [String: Any], seat: String)] = []

        func sayOnChat(_ words: String, seat: String) -> Bool {
            guard chatters.contains(where: { $0.seat == seat }) else { return false }
            said.append(((try? JSONSerialization.jsonObject(with: Data(words.utf8))) as? [String: Any] ?? [:], seat))
            return true
        }
        func last(_ type: String) -> [String: Any]? { said.last { $0.words["type"] as? String == type }?.words }
        var lastID: String { last("chat")?["id"] as? String ?? "" }
    }

    private let line = Line()
    private var timers: [@MainActor () -> Void] = []
    private var clock = 1000.0
    private lazy var chat: RoomPresenterChat = {
        let chat = RoomPresenterChat(line: line, now: { [unowned self] in
            clock += 1
            return Date(timeIntervalSince1970: clock)
        }, after: { [unowned self] wait, then in
            XCTAssertEqual(wait, 5)
            timers.append(then)
        })
        chat.hostName = { "Sibhi" }
        chat.helper = { ["m": StageChatWriter(name: "Ravi", role: .moderator),
                         "o": StageChatWriter(name: "Omar", role: .operatorRole)][$0] }
        return chat
    }()
    private var failures: [String] = []

    private func write(_ text: String, to person: String = "present:A") {
        chat.send(text, to: person) { [unowned self] in failures.append($0) }
    }
    private func hear(_ word: StageChatWord, _ seat: String = "A") {
        _ = chat
        line.chatHeard?(word, seat)
    }

    // MARK: The words

    func testWordsFromAPage() {
        func parse(_ text: String) -> StageControlMessage { StageControlMessage.parse(text) }
        XCTAssertEqual(parse(#"{"type":"chat-can","on":true}"#), .chat(.can(true)))
        XCTAssertEqual(parse(#"{"type":"chat-can","on":true,"page":"k3"}"#), .chat(.can(true, page: "k3")))
        XCTAssertEqual(parse(#"{"type":"chat","id":"a","text":" hi ","at":5}"#), .chat(.said(id: "a", text: "hi")))
        XCTAssertEqual(parse(#"{"type":"chat-ack","id":"a"}"#), .chat(.ack(id: "a")))
        let long = String(repeating: "x", count: 2001)
        XCTAssertEqual(parse(#"{"type":"chat","id":"a","text":"\#(long)"}"#), .unknown)
        XCTAssertEqual(parse(#"{"type":"chat","id":"a","text":"   "}"#), .unknown)
        XCTAssertEqual(parse(#"{"type":"chat","id":"","text":"hi"}"#), .unknown)
    }

    func testOnlyARoomSaysItCanChat() {
        XCTAssertFalse(StageControlWords.capsAsking(fps: 30).contains("chat"))
        XCTAssertTrue(StageControlWords.capsAsking(fps: 30, big: StageBigWish()).contains("\"chat\":true"))
        XCTAssertTrue(StageControlWords.capsAsking(fps: 30, big: StageBigWish()).contains("\"files\":true"))
    }

    func testALongLogKeepsItsNewestLinesWithinTheChannel() throws {
        let entries = (0..<60).map {
            StageChatEntry(id: "\($0)", mine: true, text: String(repeating: "\u{1F600}", count: 1000),
                           at: Date(timeIntervalSince1970: Double($0)), from: nil)
        }
        let words = StageChatRules.log(entries)
        XCTAssertLessThanOrEqual(words.utf8.count, StageChatRules.logBytes)
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(words.utf8)) as? [String: Any])
        let lines = try XCTUnwrap(obj["lines"] as? [[String: Any]])
        XCTAssertEqual(lines.last?["id"] as? String, "59")
    }

    // MARK: Seats

    /// A connection in that place, and its page saying it can chat.
    private func arrive(_ seats: inout StageSeats, _ slot: Int, page: String?, name: String = "") -> String? {
        seats.joined(slot, name: name)
        _ = seats.connected(slot)
        seats.chats(slot, page: page)
        return seats.key(slot)
    }

    func testOnlyThePagesOwnIdBringsItsConversationBack() {
        var seats = StageSeats()
        let first = arrive(&seats, 1, page: "maya", name: "Maya")
        XCTAssertNotNil(first)
        // The same connection saying it again.
        seats.chats(1, page: "maya")
        XCTAssertEqual(seats.key(1), first)
        // A reload, in another place and with no name.
        seats.left(1)
        XCTAssertEqual(arrive(&seats, 2, page: "maya"), first)
        XCTAssertEqual(seats.name(2), "Maya")
        // The same place at once, with the same name: another id, or none, starts afresh.
        seats.left(2)
        XCTAssertNotEqual(arrive(&seats, 2, page: "ravi", name: "Maya"), first)
        seats.left(2)
        let none = arrive(&seats, 2, page: nil, name: "Maya")
        XCTAssertNotEqual(none, first)
        seats.left(2)
        XCTAssertNotEqual(arrive(&seats, 2, page: nil, name: "Maya"), none)
        // A tab copied while the first is still in.
        let again = arrive(&seats, 1, page: "maya")
        XCTAssertEqual(again, first)
        XCTAssertNotEqual(arrive(&seats, 3, page: "maya"), first)
        // Removed by you: not handed back.
        seats.removed(1)
        seats.left(1)
        XCTAssertNotEqual(arrive(&seats, 1, page: "maya"), first)
    }

    func testAConnectionIsNobodyUntilItsPageSpeaksAndALateWordIsNotTaken() {
        var seats = StageSeats()
        seats.joined(1, name: "Maya")
        let old = seats.connected(1)
        XCTAssertNil(seats.key(1))
        let new = seats.connected(1)
        XCTAssertFalse(seats.isLink(1, old))
        XCTAssertTrue(seats.isLink(1, new))
    }

    // MARK: The conversation

    func testYourLineGoesWithYourNameAndShowsAsSharedAndAcked() {
        write("Two minutes")
        let sent = line.last("chat")
        XCTAssertEqual(sent?["from"] as? [String: String], ["name": "Sibhi", "role": "host"])
        XCTAssertEqual(chat.lines.map(\.name), ["You"])
        XCTAssertEqual(chat.lines[0].partner, "present:A")
        XCTAssertTrue(chat.lines[0].team)
        hear(.ack(id: line.lastID))
        timers.forEach { $0() }
        XCTAssertEqual(chat.lines.map(\.text), ["Two minutes"])
        XCTAssertEqual(failures, [])
    }

    func testNoAckInFiveSecondsIsNotSentAndTryingAgainIsTheSameMessage() {
        write("Two minutes")
        let id = line.lastID
        timers.removeLast()()
        XCTAssertEqual(failures, [RoomChatRules.notSentWords])
        XCTAssertEqual(chat.lines, [])
        write("Two minutes")
        XCTAssertEqual(line.lastID, id)
        // The first try's timer, come late, takes nothing back.
        hear(.ack(id: id))
        XCTAssertEqual(chat.lines.count, 1)
    }

    func testTheirLineIsAckedAndTheSameIdTwiceIsOneLine() {
        hear(.said(id: "p1", text: "Ready"))
        hear(.said(id: "p1", text: "Ready"))
        XCTAssertEqual(chat.lines.map(\.name), ["Maya"])
        XCTAssertEqual(line.said.filter { $0.words["type"] as? String == "chat-ack" }.map(\.seat), ["A", "A"])
    }

    func testEachPresenterHasTheirOwnConversation() {
        hear(.said(id: "1", text: "from A"), "A")
        hear(.said(id: "1", text: "from B"), "B")
        XCTAssertEqual(chat.lines.map(\.partner), ["present:A", "present:B"])
        XCTAssertEqual(chat.people.map(\.name), ["Maya", "Presenter"])
        XCTAssertEqual(chat.people.map(\.shared), [true, true])
        XCTAssertEqual(chat.person(slot: 2), "present:B")
    }

    func testAModeratorsAndAnOperatorsLineJoinsTheOneConversationWithNameAndRoleFromThisMac() {
        var done: [String?] = []
        _ = chat
        chat.helperSays("Speak up", crew: "m", to: "present:A", cid: "c1") { done.append($0) }
        XCTAssertEqual(line.last("chat")?["from"] as? [String: String], ["name": "Ravi", "role": "moderator"])
        hear(.ack(id: line.lastID))
        // The same message again: one line, not sent twice.
        let sent = line.said.count
        chat.helperSays("Speak up", crew: "m", to: "present:A", cid: "c1") { done.append($0) }
        XCTAssertEqual(line.said.count, sent)
        chat.helperSays("Mic is low", crew: "o", to: "present:A", cid: "c1") { done.append($0) }
        XCTAssertEqual(line.last("chat")?["from"] as? [String: String], ["name": "Omar", "role": "operator"])
        hear(.ack(id: line.lastID))
        XCTAssertEqual(done, [nil, nil, nil])
        XCTAssertEqual(chat.lines.map(\.name), ["Ravi (Moderator)", "Omar (Operator)"])
        XCTAssertEqual(chat.talks.first?.lines.map(\.by), ["m", "o"])
        XCTAssertEqual(chat.talks.first?.lines.map(\.name), ["Ravi", "Omar"])
        XCTAssertEqual(chat.talks.first?.id, "present:A")
    }

    func testSomebodyWhoIsNotInMayNotWrite() {
        var done: [String?] = []
        _ = chat
        chat.helperSays("hello", crew: "gone", to: "present:A", cid: "c") { done.append($0) }
        XCTAssertEqual(done, [RoomChatRules.notSentWords])
        XCTAssertTrue(line.said.isEmpty)
        XCTAssertEqual(chat.lines, [])
    }

    func testAHelpersPageHearsWhenThePresenterDidNotTakeTheLine() {
        var done: [String?] = []
        _ = chat
        chat.helperSays("hello", crew: "m", to: "present:A", cid: "c") { done.append($0) }
        timers.removeLast()()
        XCTAssertEqual(done, [RoomChatRules.notSentWords])
    }

    func testAfterAReloadOnlyThatPresenterIsToldTheirOwnConversation() throws {
        hear(.said(id: "p1", text: "Ready"), "A")
        hear(.said(id: "p2", text: "B only"), "B")
        write("Go")
        hear(.ack(id: line.lastID))
        chat.helperSays("Lights", crew: "m", to: "present:A", cid: "c") { _ in }
        hear(.ack(id: line.lastID))
        write("never taken")
        line.said = []
        hear(.can(true), "A")
        XCTAssertEqual(line.said.map(\.seat), ["A"])
        let lines = try XCTUnwrap(line.last("chat-log")?["lines"] as? [[String: Any]])
        XCTAssertEqual(lines.map { $0["text"] as? String }, ["Ready", "Go", "Lights"])
        XCTAssertEqual(lines.map { $0["mine"] as? Bool }, [true, false, false])
        XCTAssertEqual(lines.map { ($0["from"] as? [String: String])?["role"] }, [nil, "host", "moderator"])
    }

    func testOnceTheyLeaveTheLinesStayAndSendingSaysSo() {
        hear(.said(id: "p1", text: "Ready"))
        line.chatters = []
        hear(.can(false))
        XCTAssertEqual(chat.lines.count, 1)
        XCTAssertEqual(chat.met.map(\.name), ["Maya"])
        XCTAssertEqual(chat.people, [])
        XCTAssertEqual(chat.talks, [])
        write("still there?")
        XCTAssertEqual(failures, [RoomPresenterChat.leftWords])
    }

    func testAClosedRoomKeepsNothing() {
        hear(.said(id: "p1", text: "Ready"))
        write("Go")
        chat.forget()
        timers.forEach { $0() }
        XCTAssertEqual(chat.lines, [])
        XCTAssertEqual(chat.met, [])
        XCTAssertEqual(failures, [])
    }

    // MARK: A helper's page

    func testAHelpersPressIsReadAndTheMacWouldHaveAModerator() {
        let command = CoHostRules.RoomCommand.decode(type: "presenterChat", args: ["presenter": "present:A", "text": " Hi "])
        XCTAssertEqual(command, .presenterChat("present:A", "Hi"))
        XCTAssertEqual(command?.needs.who, .moderator)
    }

    func testThePagesAreToldOnlyWhatArrivedAndNeverMoreThanFitsTheSnapshot() {
        for n in 0..<40 { hear(.said(id: "a\(n)", text: String(repeating: "x", count: 2000)), "A") }
        hear(.said(id: "b", text: "short"), "B")
        write("still on its way")
        let talks = chat.talks
        XCTAssertEqual(talks.map(\.id), ["present:A", "present:B"])
        XCTAssertLessThanOrEqual(talks.flatMap(\.lines).reduce(0) { $0 + $1.text.utf8.count + 150 }, RoomPresenterChat.toldBytes)
        XCTAssertEqual(talks[0].lines.last?.id, "a39")
        XCTAssertEqual(talks[1].lines.map(\.text), ["short"])
    }

    func testAHelperPressingAgainAfterNotSentIsTheSameMessage() {
        _ = chat
        chat.helperSays("Lights", crew: "m", to: "present:A", cid: "one") { _ in }
        let id = line.lastID
        timers.removeLast()()
        chat.helperSays("Lights", crew: "m", to: "present:A", cid: "two") { _ in }
        XCTAssertEqual(line.lastID, id)
    }

    // MARK: Never where others can see it, never written down

    func testNoScreenOrRecordingTakesAPresentersConversation() {
        hear(.said(id: "p1", text: "secret one"))
        write("secret two")
        hear(.ack(id: line.lastID))
        chat.helperSays("secret three", crew: "m", to: "present:A", cid: "c") { _ in }
        hear(.ack(id: line.lastID))
        let lines = chat.lines
        XCTAssertEqual(lines.count, 3)
        XCTAssertFalse(lines.contains { $0.toEveryone || $0.canAsk })
        XCTAssertEqual(RoomOpenChat.lines(lines), [])
        XCTAssertEqual(RoomChatRules.lines(lines, with: nil), [])
        XCTAssertEqual(RoomAudienceRules.screenLines(lines, before: [], removed: []).count, 0)
    }

    /// Nothing that writes a file, a log, a recording or the session's record is named where these lines are held.
    func testThePresenterChatWritesNothingDown() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let banned = ["FileManager", "FileHandle", "UserDefaults", "write(to", "Recorder", "appendChat", "publicChat",
                      "SessionLibrary", "noteOverlayChat", "Log.line", "WifiCamLog", "print("]
        for path in ["App/UI/Rooms/Live/RoomPresenterChat.swift", "App/Presentation/StageChatRules.swift",
                     "App/UI/Rooms/Live/RoomPresenterFiles.swift"] {
            let code = try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
                .replacingOccurrences(of: "//[^\n]*", with: "", options: .regularExpression)
            XCTAssertEqual(banned.filter { code.contains($0) }, [], path)
        }
    }

    // MARK: The page's status line (night-4)

    private let status = #"{"type":"chat-ack","id":"page-status","status":{"phase":"part","marks":2,"cap":"1512x982","win":"1000x700","screens":1,"held":3200,"longest":4100,"passes":{"off":1,"gone":2},"browser":"Chrome 140","summary":true,"text":"SECRET words","url":"https://x.test/?k=1"}}"#

    func testTheStatusLineHoldsOnlyTheKnownNumbersAndPlainWords() throws {
        guard case .chat(.ack(let id)) = StageControlMessage.parse(status) else { return XCTFail("not an ack") }
        let line = try XCTUnwrap(StageChatRules.pageStatus(ack: id))
        XCTAssertEqual(line, "summary, phase part, cap 1512x982, win 1000x700, marks 2, screens 1, held 3200, longest 4100, passed gone 2 off 1, Chrome 140")
        let odd = #"{"type":"chat-ack","id":"page-status","status":{"phase":"a\nb/c@d","marks":"many","browser":"\#(String(repeating: "x", count: 900))","passes":7}}"#
        guard case .chat(.ack(let other)) = StageControlMessage.parse(odd) else { return XCTFail("not an ack") }
        let cut = try XCTUnwrap(StageChatRules.pageStatus(ack: other))
        XCTAssertEqual(cut, "phase abcd, " + String(repeating: "x", count: 24))
        XCTAssertLessThanOrEqual(cut.count, 300)
    }

    /// Everyday Greenroom, and Macs from before this: an ack for a line nobody sent, which only a room passes on at all.
    func testAMacThatDoesNotReadItIsNotTroubled() {
        XCTAssertEqual(HostSlideRules.parse(status), .other)
        XCTAssertNil(PresenterSoundRules.parse(status))
        XCTAssertNil(StageChatRules.pageStatus(ack: "a"))
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"chat-ack","id":"\u0000page-status secret"}"#), .unknown)
        hear(.ack(id: "page-status"))
        XCTAssertEqual(failures, [])
        XCTAssertTrue(line.said.isEmpty)
    }

    func testAThousandStatusMessagesMakeAFewLines() {
        var budget = StageStatusBudget()
        // A flood: a thousand in ten seconds.
        let flood = (0..<1000).compactMap { budget.take("x", slot: 1, now: 100 + Double($0) / 100) }
        XCTAssertEqual(flood.count, 10)
        // Another place has its own, and a patient one stops at 200, then says so once.
        let slow = (0..<1000).compactMap { budget.take("y", slot: 2, now: 100 + Double($0) * 2) }
        XCTAssertEqual(slow.count, 201)
        XCTAssertEqual(slow.filter { $0 == "y" }.count, 200)
        XCTAssertEqual(slow.last, StageStatusBudget.leftOut)
        XCTAssertNil(budget.take("y", slot: 2, now: 1e6))
    }
}
