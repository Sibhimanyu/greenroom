import XCTest

/// "Past questions" (day 30): what is kept, what takes it away, and the panel's presses.
@MainActor final class RoomPastQuestionsTests: XCTestCase {
    private var home: URL!
    private let start = Date(timeIntervalSince1970: 1_800_000_000)
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: home) }

    private func q(_ id: String, _ words: String = "Why?", votes: Int = 0, state: String = "waiting", name: String = "",
                   by: String = "audience", asked: String = "2027-01-15T08:00:00.000Z") -> RoomPastQuestion {
        RoomPastQuestion(id: id, words: words, name: name, by: by, asked: asked, votes: votes, state: state)
    }

    // MARK: The book

    func testAShortOrEmptyAnswerNeverEmptiesWhatWasKept() {
        var book = RoomPastBook()
        XCTAssertTrue(book.keep([q("1"), q("2", votes: 3)], code: "111111", now: start))
        XCTAssertFalse(book.keep([], code: "111111", now: start))
        XCTAssertTrue(book.keep([q("2", votes: 1, state: "answered")], code: "111111", now: start))
        XCTAssertEqual(book.questions.map(\.id), ["1", "2"])
        XCTAssertEqual(book.questions.map(\.votes), [0, 1], "the newest number")
        XCTAssertEqual(book.questions[1].state, "answered")
    }

    func testOnlyARemovalRemoves() {
        var book = RoomPastBook()
        _ = book.keep([q("1"), q("2")], code: "111111", now: start)
        XCTAssertTrue(book.keep([q("1", state: "hidden"), q("3", state: "hidden")], code: "111111", now: start))
        XCTAssertEqual(book.questions.map(\.id), ["2"])
    }

    func testTheSameOpeningIsOneEntry() throws {
        var book = RoomPastBook()
        _ = book.keep([q("1")], code: "111111", now: start)
        var again = try XCTUnwrap(RoomPastBook(data: XCTUnwrap(book.data)))
        XCTAssertFalse(again.keep([q("1")], code: "111111", now: start.addingTimeInterval(60)), "nothing new, nothing written")
        _ = again.keep([q("2")], code: "111111", now: start.addingTimeInterval(120))
        XCTAssertEqual(try sessions(again).count, 1)
        // Another code, or the same one long after, is another opening.
        _ = again.keep([q("3")], code: "222222", now: start.addingTimeInterval(180))
        _ = again.keep([q("4")], code: "111111", now: start.addingTimeInterval(9 * 86400))
        XCTAssertEqual(try sessions(again).count, 3)
        XCTAssertEqual(again.questions.map(\.id), ["1", "2", "3", "4"])
    }

    private func sessions(_ book: RoomPastBook) throws -> [[String: Any]] {
        let object = try JSONSerialization.jsonObject(with: XCTUnwrap(book.data)) as? [String: Any]
        return try XCTUnwrap(object?["openings"] as? [[String: Any]])
    }

    func testAHelpersRoleIsNotForgotten() {
        var book = RoomPastBook()
        _ = book.keep([q("1", by: "moderator")], code: "1", now: start)
        _ = book.keep([q("1", votes: 1, by: "helper")], code: "1", now: start)
        XCTAssertEqual(book.questions.first?.by, "moderator")
    }

    func testWhatANewerAppAddedSurvives() throws {
        let data = Data(#"{"version":9,"later":{"a":1},"openings":[{"code":"1","opened":"2027-01-15T08:00:00.000Z","at":"2027-01-15T08:00:00.000Z","mood":"good","questions":[{"id":"1","words":"a","emoji":"x"},{"odd":true}]}]}"#.utf8)
        var book = try XCTUnwrap(RoomPastBook(data: data))
        _ = book.keep([q("1", "b"), q("2")], code: "1", now: RoomPastBook.date("2027-01-15T09:00:00.000Z")!)
        let text = String(decoding: try XCTUnwrap(book.data), as: UTF8.self)
        for kept in [#""later":{"a":1}"#, #""mood":"good""#, #""emoji":"x""#, #""odd":true"#, #""version":9"#] {
            XCTAssertTrue(text.contains(kept), kept)
        }
        XCTAssertFalse(text.lowercased().contains("device"))
    }

    func testDeletedStaysDeletedThoughTheLiveListStillHasIt() {
        var book = RoomPastBook()
        _ = book.keep([q("1", "secret words"), q("2")], code: "1", now: start)
        book.delete(["1"])
        _ = book.keep([q("1", "secret words", state: "answered")], code: "1", now: start)
        XCTAssertEqual(book.questions.map(\.id), ["2"])
        XCTAssertFalse(String(decoding: book.data!, as: UTF8.self).contains("secret"))
    }

    // MARK: The files

    func testADamagedFileIsSetAsideAndAnUnreadableOneIsLeft() throws {
        let files = RoomPastFiles(appData: home), room = UUID()
        files.write(Data("not json".utf8), room)
        XCTAssertEqual(try XCTUnwrap(files.read(room, now: start)).questions, [])
        let names = try FileManager.default.contentsOfDirectory(atPath: files.folder.path)
        XCTAssertEqual(names, ["\(room.uuidString).damaged-1800000000.json"])
        XCTAssertEqual(try String(contentsOf: files.folder.appendingPathComponent(names[0]), encoding: .utf8), "not json")
        // A folder where the file would be can be neither read nor written over.
        try FileManager.default.createDirectory(at: files.url(room), withIntermediateDirectories: true)
        XCTAssertNil(files.read(room, now: start))
        files.remove(room)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: files.folder.path), [])
    }

    func testTheKeeperWritesAtQuitAndReadsAfterARestart() {
        let room = UUID(), other = UUID()
        let keeper = RoomPastKeeper(appData: home, delay: 60)
        XCTAssertTrue(keeper.take([q("1")], code: "111111", room: room))
        // An answer that lands after another room opened still goes home.
        keeper.take([q("2")], code: "111111", room: other)
        XCTAssertFalse(keeper.take([q("3")], code: nil, room: other))
        keeper.flush(wait: true)
        let again = RoomPastKeeper(appData: home)
        XCTAssertEqual(again.questions(room).map(\.id), ["1", "2"])
        XCTAssertEqual(again.questions(other), [])
    }

    func testTheKeeperWritesByItselfSoon() {
        let room = UUID()
        let keeper = RoomPastKeeper(appData: home, delay: 0.05)
        keeper.take([q("1")], code: "1", room: room)
        let written = expectation(description: "written")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { written.fulfill() }
        wait(for: [written], timeout: 3)
        XCTAssertEqual(RoomPastFiles(appData: home).read(room)?.questions.map(\.id), ["1"])
    }

    func testARoomInRecentlyDeletedKeepsThemAndForGoodTakesThem() throws {
        var library = RoomLibrary(folder: home, firstName: "Hall")
        let id = library.add(name: "Friday").id
        let files = RoomPastFiles(appData: home)
        var book = RoomPastBook()
        _ = book.keep([q("1")], code: "1", now: start)
        files.write(try XCTUnwrap(book.data), id)
        library.delete(id)
        library = RoomLibrary(folder: home, firstName: "Hall")
        library.restore(id)
        XCTAssertEqual(files.read(id)?.questions.count, 1, "Bring back")
        library.delete(id)
        library.deleteForGood([id])
        XCTAssertFalse(FileManager.default.fileExists(atPath: files.url(id).path))
    }

    // MARK: Words and days

    func testByDayNewestFirstAndMostVotesFirst() {
        let now = RoomPastBook.date("2027-01-15T12:00:00.000Z")!
        let days = RoomPastRules.days([q("1", asked: "2027-01-14T09:00:00.000Z"), q("2", votes: 1),
                                       q("3", votes: 5, state: "answered", name: "Ravi"), q("4", asked: "2026-12-09T09:00:00.000Z")],
                                      now: now, calendar: calendar)
        XCTAssertEqual(days.map(\.title), ["Today", "Yesterday", "9 Dec 2026"])
        XCTAssertEqual(days[0].questions.map(\.id), ["3", "2"])
        XCTAssertEqual(RoomPastRules.line(days[0].questions[0]), "Ravi, 5 votes, Answered")
        XCTAssertEqual(RoomPastRules.line(days[1].questions[0]), "")
        XCTAssertEqual(RoomPastRules.text([days[1], days[0]]).components(separatedBy: "\n"),
                       ["Yesterday", "- Why?", "", "Today", "- Why? (Ravi, 5 votes, Answered)", "- Why? (1 vote)"])
        XCTAssertEqual(RoomPastRules.matching(days, "ravi").flatMap(\.questions).map(\.id), ["3"])
        XCTAssertEqual(RoomPastRules.matching(days, "nothing"), [])
        XCTAssertFalse(RoomPastPage(room: "R", days: days).searches)
        XCTAssertTrue(RoomPastPage(room: "R", days: [RoomPastDay(id: "1", title: "Today",
                                                                 questions: (0..<16).map { q("\($0)") })]).searches)
    }

    func testAHelpersNameIsKeptAsTheRoleAlone() {
        var one = AudienceQuestion(id: "1", text: "q", name: "", votes: 0, status: .new, created: "c")
        XCTAssertEqual(one.kept.by, "audience")
        one.addedBy = "Priya \u{00B7} Operator"
        XCTAssertEqual(one.kept.by, "operator")
        one.addedBy = ""
        one.team = "host"
        one.status = .hidden
        XCTAssertEqual([one.kept.by, one.kept.state], ["host", "hidden"])
    }

    // MARK: The presses

    private final class Mac {
        var open: UUID?
        var waiting: Set<String> = []
        var asked: [[String]] = []
        var refuses: String?
        var questions: [(RoomDeleteQuestion, () -> Void)] = []
        var copied = "", said = ""
        var forward = 0
    }

    private func presses(_ mac: Mac, _ room: UUID) -> (RoomPastPresses, RoomActions) {
        let made = RoomPastPresses(keeper: RoomPastKeeper(appData: home, delay: 60))
        made.openRoom = { mac.open }
        made.roomName = { _ in "Hall" }
        made.waitingNow = { mac.waiting }
        made.canAsk = { true }
        made.add = { mac.asked.append([$0, $1]); return mac.refuses }
        made.ask = { mac.questions.append(($0, $1)) }
        made.copy = { mac.copied = $0 }
        made.say = { mac.said = $0 }
        made.bringForward = { mac.forward += 1 }
        made.now = { [start] in start }
        made.calendar = calendar
        var actions = RoomActions()
        made.wire(&actions)
        return (made, actions)
    }

    func testNothingShowsBeforeThereIsAPastQuestion() {
        let mac = Mac(), room = UUID()
        let (past, actions) = presses(mac, room)
        XCTAssertEqual(past.past(room), [])
        actions.openPastQuestions(room)
        XCTAssertNil(past.page)
        // Only what waits in today's list: still nothing past.
        mac.open = room
        mac.waiting = ["1"]
        past.keeper.take([q("1")], code: "1", room: room)
        XCTAssertEqual(past.past(room), [])
        actions.openPastQuestions(room)
        XCTAssertNil(past.page)
        mac.open = nil
        XCTAssertEqual(past.past(room).map(\.id), ["1"], "the room closed: it is past")
        XCTAssertFalse(RoomModel(room: SavedRoom(name: "A")).hasPastQuestions)
    }

    func testAskAgainGoesByTheAddPathOnce() async {
        let mac = Mac(), room = UUID()
        let (past, actions) = presses(mac, room)
        past.keeper.take([q("1", "Old one", name: "Ravi"), q("2", "Other")], code: "1", room: room)
        mac.open = room
        actions.openPastQuestions(room)
        XCTAssertEqual(mac.forward, 1)
        actions.askAgain("1")
        actions.askAgain("1")
        await past.task?.value
        XCTAssertEqual(mac.asked, [["Old one", "Ravi"]])
        XCTAssertEqual(past.page?.askedAgain, ["1"])
        mac.refuses = "No."
        actions.askAgain("2")
        await past.task?.value
        XCTAssertEqual(mac.asked.last, ["Other", ""])
        XCTAssertEqual(mac.said, "No.")
        XCTAssertEqual(past.page?.askedAgain, ["1"], "it can be tried again")
    }

    func testEveryDeleteAsksFirst() {
        let mac = Mac(), room = UUID()
        let (past, actions) = presses(mac, room)
        past.keeper.take([q("1"), q("2"), q("3", asked: "2026-12-09T09:00:00.000Z"),
                          q("4", asked: "2026-12-09T10:00:00.000Z")], code: "1", room: room)
        actions.openPastQuestions(room)
        actions.copyPastQuestions()
        XCTAssertTrue(mac.copied.contains("- Why?"))
        actions.deletePastQuestion("1")
        XCTAssertEqual(past.past(room).count, 4, "nothing goes before the answer")
        XCTAssertEqual(mac.questions.last?.0.title, "Delete this question?")
        mac.questions.last?.1()
        XCTAssertEqual(past.past(room).map(\.id), ["2", "3", "4"])
        actions.deletePastDay(past.page!.days.last!.id)
        XCTAssertEqual(mac.questions.last?.0.title, "Delete this day\u{2019}s 2 questions?")
        mac.questions.last?.1()
        XCTAssertEqual(past.past(room).map(\.id), ["2"])
        actions.deleteAllPast()
        XCTAssertEqual(mac.questions.last?.0.title, "Delete all past questions of Hall?")
        mac.questions.last?.1()
        XCTAssertNil(past.page)
        XCTAssertNil(past.shown)
    }
}
