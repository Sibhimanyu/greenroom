import XCTest

/// The recordings list and Delete, on made-up folders under this test's own temporary folder.
final class RoomSessionsTests: XCTestCase {

    func testTheFinishedRowsAreKeptUntilSomethingIsSaidToHaveChanged() {
        var answer = RoomRowsAnswer()
        XCTAssertNil(answer.rows(of: nil, rooms: [], folder: nil, now: 10))
        answer.keep([], of: nil, rooms: [], folder: nil, now: 10)
        XCTAssertNotNil(answer.rows(of: nil, rooms: [], folder: nil, now: 11), "read once")
        XCTAssertNil(answer.rows(of: UUID(), rooms: [], folder: nil, now: 11), "another room\u{2019}s list")
        XCTAssertNil(answer.rows(of: nil, rooms: [], folder: "/take", now: 11), "a recording began")
        XCTAssertNil(answer.rows(of: nil, rooms: [], folder: nil, now: 10 + RoomRowsAnswer.longest), "never older than this")
        answer.forget()
        XCTAssertNil(answer.rows(of: nil, rooms: [], folder: nil, now: 11))
    }

    private var home: URL!
    private var calendar = Calendar(identifier: .gregorian)
    private var now = Date()

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("RoomSessionsTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 18))!
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: home) }

    private func day(_ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: 2))!
    }

    @discardableResult
    private func folder(_ name: String, takes: [Date], session: String? = nil) throws -> URL {
        let folder = home.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (i, date) in takes.enumerated() {
            let file = folder.appendingPathComponent("take\(i).mp4")
            try Data(repeating: 0, count: i + 1).write(to: file)
            try FileManager.default.setAttributes([.creationDate: date, .modificationDate: date], ofItemAtPath: file.path)
        }
        if let session { try Data(session.utf8).write(to: folder.appendingPathComponent("session.json")) }
        return folder
    }

    private func read(_ folders: [URL]) -> [RoomRecordingFile] {
        folders.flatMap { RoomSessions.read($0) { $0.pathExtension == "mp4" } }
    }

    private func rows(_ all: [RoomRecordingFile], rooms: [SavedRoom] = [], facts: RoomRecordingFacts = .init()) -> [RoomRecording] {
        RoomSessions.rows(all, rooms: rooms, facts: facts, now: now, calendar: calendar)
    }

    private func names(_ folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }

    func testAnOldFolderWithThreeTakesIsThreeRecordingsAndNothingOnDiskChanges() throws {
        let old = try folder("Class - 2026-12-18 09-02", takes: [day(18, 9), day(18, 10), day(18, 11)])
        let before = try names(old)
        let found = read([old])
        let list = rows(found, facts: .init(seconds: [found[1].file: 3760]))
        XCTAssertEqual(list.map(\.name), ["Class", "Class", "Class"])
        XCTAssertEqual(list.map(\.when), ["Friday, 11:02", "Friday, 10:02", "Friday, 9:02"])
        XCTAssertEqual(list.map(\.length), ["", "1:02:40", ""])
        XCTAssertEqual(try names(old), before)
    }

    func testAFolderPerRecordingListsNewestFirstUnderItsRoomsName() throws {
        let first = try folder("Hall - 2026-12-24 09-02", takes: [day(24, 9)])
        let second = try folder("Hall - 2026-12-24 10-02 (2)", takes: [day(24, 10)])
        var library = RoomLibrary(folder: home.appendingPathComponent("support"))
        let room = library.add(name: "Monday morning")
        library.update(room.id) { $0.sessionIDs = [first.lastPathComponent, second.lastPathComponent] }
        let list = rows(read([first, second]), rooms: library.rooms)
        XCTAssertEqual(list.map(\.name), ["Monday morning", "Monday morning"])
        XCTAssertEqual(list.map(\.when), ["Today, 10:02", "Today, 9:02"])
        XCTAssertEqual(list.map(\.roomID), [room.id, room.id])
        XCTAssertEqual(rows(read([second])).map(\.name), ["Hall"])
    }

    func testARecordingsOwnNameChangesThatOneOnly() throws {
        let two = try folder("Class", takes: [day(18, 9), day(18, 10)],
                             session: #"{"title":"Town hall","names":{"take0.mp4":"Opening"},"uploads":[],"links":[]}"#)
        XCTAssertEqual(rows(read([two])).map(\.name), ["Town hall", "Opening"])
    }

    func testAFolderWithNoRecordingLeavesNothingInTheList() throws {
        XCTAssertEqual(read([try folder("Notes only", takes: []), home.appendingPathComponent("Gone")]), [])
    }

    func testDeletingTheMiddleOfThreeRemovesOnlyItAndWhatIsItsAlone() throws {
        let old = try folder("Class", takes: [day(18, 9), day(18, 10), day(18, 11)], session: "{}")
        let fm = FileManager.default
        let mine = ["take1.chat.json", "take1.clips.json", "take1.edit.json", "take1.edit.unreadable-20261218T100000.json",
                    "Clip 10-05-00 (1 min).mp4"]
        let others = ["take0.chat.json", "take2.clips.json", "Clip 09-05-00 (1 min).mp4", "summary.md"]
        for name in mine + others { try Data("x".utf8).write(to: old.appendingPathComponent(name)) }
        for name in ["take1 voices", "take1 layers", "take1 people", "take1.versions", "take0 voices"] {
            try fm.createDirectory(at: old.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        let clips = ["take0.mp4": "Clip 09-05-00 (1 min).mp4", "take1.mp4": "Clip 10-05-00 (1 min).mp4"]
        let removal = RoomSessions.removal(of: old.appendingPathComponent("take1.mp4"),
                                           others: ["take0.mp4", "take2.mp4"].map { old.appendingPathComponent($0) }) { take in
            clips[take.lastPathComponent].map { [old.appendingPathComponent($0)] } ?? []
        }
        guard case .files(let files) = removal else { return XCTFail("the folder is shared") }
        XCTAssertEqual(files.first?.lastPathComponent, "take1.mp4")
        XCTAssertEqual(Set(files.map(\.lastPathComponent)),
                       Set(mine + ["take1.mp4", "take1 voices", "take1 layers", "take1 people", "take1.versions"]))
        // Removed here, not trashed: a test leaves nothing in the person's Trash.
        for file in files { try fm.removeItem(at: file) }
        XCTAssertEqual(try names(old), (others + ["take0.mp4", "take2.mp4", "take0 voices", "session.json"]).sorted())
    }

    func testTwoFilesSharingSideFilesKeepThem() throws {
        let old = try folder("Pair", takes: [day(18, 9)])
        try Data("x".utf8).write(to: old.appendingPathComponent("take0.mov"))
        try Data("x".utf8).write(to: old.appendingPathComponent("take0.chat.json"))
        let removal = RoomSessions.removal(of: old.appendingPathComponent("take0.mp4"),
                                           others: [old.appendingPathComponent("take0.mov")]) { _ in [] }
        XCTAssertEqual(removal, .files([old.appendingPathComponent("take0.mp4")]))
    }

    func testTheOnlyRecordingTakesItsFolderAndTheQuestionSaysOneRecording() throws {
        let one = try folder("Hall", takes: [day(24, 9)])
        let removal = RoomSessions.removal(of: one.appendingPathComponent("take0.mp4"), others: []) { _ in [] }
        guard case .folder(let gone) = removal else { return XCTFail("the only one there") }
        XCTAssertEqual(gone.path, one.path)
        let question = RoomSessions.deleteQuestion(name: "Monday morning", when: "Today, 9:02", removal: removal)
        XCTAssertEqual(question.title, "Delete this recording?")
        XCTAssertTrue(question.text.hasPrefix("Monday morning, today, 9:02. It goes to the Trash"), question.text)
        XCTAssertTrue(question.text.hasSuffix("The space comes back when the Trash is emptied."), question.text)
    }

    @MainActor func testFeedbackAndQuestionsOnTheLineSayTheWordsAndWho() throws {
        let take = day(1, 10)
        let folder = try folder("Hall talk", takes: [take])
        func note(_ ms: Int, _ text: String, by: NoteAuthor?, timedFrom: String? = nil) {
            var note = ScreenroomNote(atMs: ms, text: text, markedAt: take)
            note.by = by
            note.timedFrom = timedFrom
            XCTAssertTrue(ScreenroomNotesFile.append(note, in: folder))
        }
        note(65_000, "Slower here", by: NoteAuthor(id: "c1", name: "Maya", role: "moderator"))
        note(2_000, "Good start", by: NoteAuthor(id: CrewRules.hostId, name: "Host", role: "host"))
        note(30_000, "Ravi (co-host): old one", by: nil)
        note(5_000, "before recording", by: nil, timedFrom: "session")
        RoomMarks.add(atMs: 4_000, in: folder, at: take)

        let file = folder.appendingPathComponent("take0.mp4")
        for (id, name) in [("q1", "Noor"), ("q2", "")] {
            var asked = QuestionLogEvent(t: id == "q1" ? 1 : 2, at: "2026-12-16T10:30:12+05:30", event: .asked, id: id)
            asked.text = "Why \(id)?"
            asked.name = name
            XCTAssertTrue(QuestionLogStore.append(asked, for: file))
        }
        XCTAssertEqual(RoomSessionsScan.story(of: file).questions.map(\.by), ["Noor", ""])
        let dots = RoomSessionsScan.feedback(in: folder)
        XCTAssertEqual(dots.map(\.label), ["Good start \u{00B7} You", "old one \u{00B7} Ravi", "Slower here \u{00B7} Maya"])
        XCTAssertEqual(dots.map(\.from), [0, 26, 61])
        XCTAssertTrue(dots.allSatisfy(\.isFeedback))
        XCTAssertEqual(RoomWatchDot(seconds: 9, words: "Why?", by: "Noor").label, "Why? \u{00B7} Noor")
        XCTAssertEqual(RoomWatchDot(seconds: 9, words: "Why?").label, "Why?", "no name, no dot after")
        XCTAssertEqual(RoomWatchDot(seconds: 9, words: "Why?").from, 9)
    }
}
