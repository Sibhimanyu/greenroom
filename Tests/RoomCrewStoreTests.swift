import XCTest

/// `CrewStore` hands the notes to `SessionNotes`, which is part of the app's UI: here it only keeps what it was given.
@MainActor
final class SessionNotes {
    static let shared = SessionNotes()
    private(set) var applied: [String: [String]] = [:]
    func applyCrewNotes(_ crew: [CrewRules.Note], in folder: URL) { applied[folder.path] = crew.map(\.id) }
}

/// A room's notes stay with the room and its recordings, and an old Stop stops nothing.
@MainActor final class RoomCrewStoreTests: XCTestCase {
    private var base: URL!
    private var wasOpen = false

    override func setUp() async throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("crewstore-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        wasOpen = RoomQuiet.roomIsOpen
        RoomQuiet.roomIsOpen = true
    }

    override func tearDown() async throws {
        RoomQuiet.roomIsOpen = wasOpen
        try? FileManager.default.removeItem(at: base)
    }

    /// Private messages: not in the crew's file, not in the ledger's, not in a chat file that leaves.
    func testPrivateMessagesAreNotKeptWithARecording() throws {
        let s = store(), at = folder("take")
        s.use(folder: at)
        let from = CrewRules.Who(id: "a", name: "Ada", role: "moderator")
        s.apply([note(1, "n1"), .message(CrewRules.Message(seq: 2, id: "m1", from: from, to: "host", text: "secret", at: 2))], last: 2)
        XCTAssertEqual(saved(at), ["n1"])
        XCTAssertEqual(s.lastSeq, 2)
        let crew = at.appendingPathComponent(CrewRules.fileName)
        XCTAssertFalse(try String(contentsOf: crew, encoding: .utf8).contains("secret"))
        // The team's feedback is not in what is sent either.
        XCTAssertTrue(RoomPrivateLines.holds(crew))
        XCTAssertTrue(RoomPrivateLines.holds(at.appendingPathComponent("notes.jsonl")))

        let answer = Data(#"{"records":[{"kind":"message","id":"m1","seq":"2","text":"secret"},{"kind":"note","id":"n1","seq":"1"}]}"#.utf8)
        XCTAssertEqual(LedgerRules.mirrorLines(from: answer, seen: [], messages: false).map(\.seq), [1])
        XCTAssertEqual(LedgerRules.mirrorLines(from: answer, seen: []).count, 2)

        XCTAssertFalse(RoomPrivateLines.mayKeep(isPrivate: true, inRoom: true))
        XCTAssertTrue(RoomPrivateLines.mayKeep(isPrivate: false, inRoom: true))
        XCTAssertTrue(RoomPrivateLines.mayKeep(isPrivate: true, inRoom: false))
        let chat = at.appendingPathComponent("T.chat.json")
        try Data(#"[{"isPrivate":false},{"isPrivate":true}]"#.utf8).write(to: chat)
        XCTAssertTrue(RoomPrivateLines.holds(chat))
        XCTAssertTrue(RoomPrivateLines.holds(at.appendingPathComponent("T.chat.txt")))
        try Data(#"[{"isPrivate":false}]"#.utf8).write(to: chat)
        XCTAssertFalse(RoomPrivateLines.holds(chat))
        XCTAssertFalse(RoomPrivateLines.holds(at.appendingPathComponent("T.mp4")))
    }

    private func folder(_ name: String) -> URL { base.appendingPathComponent(name) }

    private func note(_ seq: Int, _ id: String) -> CrewRules.Record {
        .note(CrewRules.Note(seq: seq, id: id, by: .init(id: "a", name: "Ada", role: "moderator"), text: id,
                             at: Int64(seq), take: nil, editedAt: nil, deleted: false))
    }

    private func saved(_ folder: URL) -> [String] {
        CrewRules.decode(try? Data(contentsOf: folder.appendingPathComponent(CrewRules.fileName))).notes.map(\.id)
    }

    private func store(rooms: Bool = true) -> CrewStore {
        let s = CrewStore()
        s.rooms = rooms
        return s
    }

    // MARK: The last room's notes

    func testANewRoomStartsWithNothingOfTheLast() {
        let s = store()
        s.enter(room: "one")
        s.use(folder: folder("one-1"))
        s.apply([note(7, "first-room")], last: 7)
        XCTAssertTrue(s.enter(room: "two"))
        XCTAssertEqual(s.file, CrewRules.File())
        XCTAssertNil(s.folder)
        s.apply([note(1, "second-room")], last: 1)
        XCTAssertEqual(saved(folder("one-1")), ["first-room"])
    }

    func testTheSameRoomKeepsItsPlace() {
        let s = store()
        s.enter(room: "one")
        s.use(folder: folder("one-1"))
        s.apply([note(7, "a")], last: 7)
        XCTAssertFalse(s.enter(room: "one"), "the watchdog's restart and reopening as a call are the same room")
        XCTAssertEqual(s.lastSeq, 7)
        s.use(folder: folder("one-2"))
        XCTAssertEqual(s.lastSeq, 7)
        XCTAssertEqual(s.file.notes, [])
    }

    func testWhatComesBeforeTheFirstRecordingGoesIntoItsFolder() {
        let s = store()
        s.enter(room: "one")
        s.apply([note(3, "early")], last: 3)
        s.use(folder: folder("one-1"))
        XCTAssertEqual(s.file.notes.map(\.id), ["early"])
        XCTAssertEqual(saved(folder("one-1")), ["early"])
        XCTAssertEqual(SessionNotes.shared.applied[folder("one-1").path], ["early"])
        XCTAssertEqual(s.lastSeq, 3)
    }

    func testNothingWaitingWritesNothing() {
        let s = store()
        s.enter(room: "one")
        s.use(folder: folder("one-1"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder("one-1").path))
    }

    func testARoomsFolderIsTheStoresOnlyOnceItRecords() {
        let s = store()
        XCTAssertNil(s.folderNow(folder("x"), inRoom: true, rolling: false))
        XCTAssertEqual(s.folderNow(folder("x"), inRoom: true, rolling: true), folder("x"))
        XCTAssertEqual(s.folderNow(folder("x"), inRoom: false, rolling: false), folder("x"))
    }

    func testAnotherRoomsNotesAreNotShown() {
        let s = store()
        s.enter(room: "one")
        XCTAssertFalse(s.isAnother(room: "one"))
        XCTAssertTrue(s.isAnother(room: "two"))
        XCTAssertTrue(s.isAnother(room: nil), "closed, or the next room has no codes yet")
    }

    // MARK: Rooms off: as it was

    func testWithRoomsOffTheStoreIsAsItWas() {
        RoomQuiet.roomIsOpen = false
        let s = store(rooms: false)
        XCTAssertFalse(s.enter(room: "one"))
        s.apply([note(3, "early")], last: 3)
        s.use(folder: folder("one-1"))
        XCTAssertEqual(s.file, CrewRules.File(), "a folder's own file is read, as before")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder("one-1").path))
        s.apply([note(4, "a")], last: 4)
        XCTAssertFalse(s.enter(room: "two"))
        XCTAssertEqual(s.file.notes.map(\.id), ["a"])
        XCTAssertFalse(s.isAnother(room: "two"))
        XCTAssertFalse(s.isAnother(room: nil))
        XCTAssertEqual(s.folderNow(folder("x"), inRoom: true, rolling: false), folder("x"))
    }

    // MARK: An old Stop

    private typealias C = CoHostConcurrency

    func testAStopForAnEarlierTakeIsAnsweredAsStopped() {
        let rolling = C.Facts(recording: true)
        XCTAssertEqual(C.verdict(.stopRecording, facts: rolling, last: nil, stopFor: 1, take: 2),
                       .refuse("That recording has already stopped."))
        XCTAssertEqual(C.verdict(.stopRecording, facts: rolling, last: nil, stopFor: 2, take: 2), .perform)
        XCTAssertEqual(C.verdict(.stopRecording, facts: rolling, last: nil, stopFor: nil, take: 2), .perform)
        XCTAssertEqual(C.verdict(.stopRecording, facts: C.Facts(), last: nil, stopFor: 1, take: 2),
                       .alreadyDone("Already stopped."))
    }

    func testAStopIsRefusedOnlyOnceTheServiceHasNumberedTheRunningRecording() {
        var takes = C.RoomTakes()
        XCTAssertEqual(takes.current(countingDown: false), 0, "a Mac opened again knows no number")
        takes.began(cid: "a")
        XCTAssertEqual(takes.current(countingDown: false), 0, "not numbered yet")
        takes.numbered(1, cid: "a")
        XCTAssertEqual(takes.current(countingDown: false), 1)
        XCTAssertEqual(takes.current(countingDown: true), 0, "a countdown has no number")
        takes.ended()
        XCTAssertEqual(takes.current(countingDown: false), 0)
        takes.numbered(1, cid: "a")          // a late answer for a recording that is over
        XCTAssertEqual(takes.current(countingDown: false), 0)
        takes.began(cid: "b")
        takes.numbered(1, cid: "a")
        XCTAssertEqual(takes.current(countingDown: false), 0)
        takes.numbered(2, cid: "b")
        XCTAssertEqual(takes.current(countingDown: false), 2)
    }

    func testOnlyARoomsStopCarriesATake() {
        func take(_ data: [String: Any]) -> Int? {
            let o: [String: Any] = ["seq": 1, "type": "action", "data": data]
            let event = CoHostRules.decodeHostEvent(try! JSONSerialization.data(withJSONObject: o))
            guard case .action(let incoming)? = event?.payload else { XCTFail(); return nil }
            return incoming.take
        }
        XCTAssertEqual(take(["id": "1", "type": "stopRecording", "take": 2]), 2)
        XCTAssertNil(take(["id": "1", "type": "stopRecording"]))
        XCTAssertNil(take(["id": "1", "type": "record", "take": 2]))
    }

    func testWithoutATakeEveryVerdictIsAsItWas() {
        let commands: [CoHostRules.Command] = [.record, .stopRecording, .keepRecording, .setPaused(true), .setPaused(false), .togglePause]
        for command in commands {
            for bits in 0..<16 {
                let f = C.Facts(recording: bits & 1 > 0, paused: bits & 2 > 0, countingDown: bits & 4 > 0, saving: bits & 8 > 0)
                for take in [0, 1, 9] {
                    XCTAssertEqual(C.verdict(command, facts: f, last: nil, stopFor: nil, take: take), C.verdict(command, facts: f, last: nil))
                }
            }
        }
    }

    // MARK: The service

    /// The service is not test-compiled (AppKit): this reads that it asks the rules above.
    func testTheServiceAsks() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent("App/CoHost/CoHostService.swift"), encoding: .utf8)
        for line in ["if crew.enter(room: key) { reactionStore = ReactionStore(); roomTakes = .init() }",
                     "crew.isAnother(room: QuestionsService.shared.credentials?.hostKey) ? [] : crew.file.notes",
                     "crew.folderNow(feed?.coordinator.sessionFolder, inRoom: feed?.coordinator.roomIsOpen == true",
                     "crew.use(folder: crewFolder)",
                     "roomTakes.began(cid: ledger.outbox.last { $0.kind == \"rec.start\" }?.cid)",
                     "roomTakes.ended()",
                     "ledger.folder(of: item)",
                     "roomTakes.numbered(n, cid: item.cid)",
                     "stopFor: action.take, take: roomTakes.current("] {
            XCTAssertTrue(text.contains(line), line)
        }
    }

    // MARK: Walks

    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }

    /// Rooms opened and closed, recordings and countdowns given up, lost answers, the same room reopened. Every note
    /// ends up in its own room's recordings, once.
    func testWalkOfRoomsAndRecordings() {
        for seed in 1...300 {
            var r = Seeded(state: UInt64(seed))
            let s = store()
            var rooms = 0, seq = 0, takes = 0
            var written: [String: [CrewRules.Record]] = [:]
            var pulled: [String: Set<String>] = [:]
            var folders: [String: [URL]] = [:]
            var key = "", session: URL?, rolling = false

            func pull(lost: Bool) {
                if let f = s.folderNow(session, inRoom: true, rolling: rolling) { s.use(folder: f) }
                let records = written[key, default: []].filter { $0.seq > s.lastSeq }
                guard !lost, !records.isEmpty else { return }
                s.apply(records, last: records.last?.seq)
                for case .note(let n) in records { pulled[key, default: []].insert(n.id) }
            }
            func open() {
                rooms += 1
                key = "\(seed)-\(rooms)"
                session = nil; rolling = false; seq = 0   // each room's records count from one
                s.enter(room: key)
                XCTAssertEqual(s.file.notes, [], "seed \(seed): the last room's notes show")
            }

            open()
            for _ in 0..<80 {
                switch Int.random(in: 0..<10, using: &r) {
                case 0, 1:
                    seq += 1
                    written[key, default: []].append(note(seq, "\(key)-\(seq)"))
                case 2, 3: pull(lost: Int.random(in: 0..<3, using: &r) == 0)
                case 4 where session == nil:
                    takes += 1
                    session = folder("\(key)-take\(takes)")
                case 5 where session != nil && !rolling:
                    if Bool.random(using: &r) {
                        rolling = true
                        folders[key, default: []].append(session!)
                        s.use(folder: session)   // at rec.start
                    } else {
                        try? FileManager.default.removeItem(at: session!)
                        session = nil
                    }
                case 6 where rolling: rolling = false; session = nil
                case 7: s.enter(room: key)   // reopened as a call, or the loop restarted
                case 8 where Int.random(in: 0..<4, using: &r) == 0:
                    pull(lost: false)   // Close: everything is pulled
                    open()
                default: break
                }
            }
            for (room, all) in folders {
                let here = all.flatMap { saved($0) }
                XCTAssertEqual(here.count, Set(here).count, "seed \(seed): a note was taken in twice")
                XCTAssertTrue(here.allSatisfy { $0.hasPrefix(room + "-") }, "seed \(seed): another room's note in \(room)")
                XCTAssertEqual(Set(here), pulled[room, default: []], "seed \(seed): a note is missing from \(room)")
            }
        }
    }

    /// The Mac records, the service loses its starts, loses the answers or keeps them, the Mac is opened again in the
    /// middle, and a page presses Stop with a number it heard at some time.
    func testWalkOfOldStops() {
        for seed in 1...500 {
            var r = Seeded(state: UInt64(seed))
            var takes = C.RoomTakes()
            var mine = 0, rolling = false
            var numbered: Int?               // the running recording's number, once the service has told this Mac
            var waiting: [Int] = []          // recordings whose start has not reached the service
            var service: [Int] = []          // the recording behind each of the service's numbers
            var heard: [Int] = []
            func begin() { takes.began(cid: "\(mine)"); numbered = nil; waiting.append(mine) }
            for step in 0..<80 {
                switch Int.random(in: 0..<8, using: &r) {
                case 0 where !rolling: rolling = true; mine += 1; begin()
                case 1 where rolling: rolling = false; takes.ended(); numbered = nil
                case 2 where !waiting.isEmpty:   // it gets there; the answer may be lost
                    let start = waiting[0]
                    if !service.contains(start) { service.append(start) }
                    if Bool.random(using: &r) {
                        waiting.removeFirst()
                        let n = service.firstIndex(of: start)! + 1
                        takes.numbered(n, cid: "\(start)")
                        if rolling, start == mine { numbered = n }
                    }
                case 3 where !waiting.isEmpty && Int.random(in: 0..<3, using: &r) == 0: waiting.removeFirst()   // lost
                case 4 where !service.isEmpty: heard.append(service.count)
                case 5 where Int.random(in: 0..<6, using: &r) == 0:   // the Mac is opened again
                    takes = C.RoomTakes(); numbered = nil; waiting = []
                    if rolling { mine += 1; begin() }
                case 6 where rolling && !heard.isEmpty:
                    let n = heard.randomElement(using: &r)!
                    let verdict = C.verdict(.stopRecording, facts: .init(recording: true), last: nil, stopFor: n,
                                            take: takes.current(countingDown: false))
                    let old = numbered.map { n < $0 } ?? false
                    XCTAssertEqual(verdict, old ? .refuse(C.takeStopped) : .perform, "seed \(seed) step \(step)")
                    if service[n - 1] == mine { XCTAssertEqual(verdict, .perform, "seed \(seed): its own Stop") }
                default: break
                }
            }
        }
    }

    // MARK: Events not yet sent, at a room's next recording

    private func ledger(rooms: Bool) -> LedgerStore {
        let l = LedgerStore()
        l.rooms = rooms
        l.enter(LiveTruthRules.Room(code: "CODE", hostKey: "key"))
        return l
    }

    private func event(_ cid: String, _ kind: String, take: Int) -> LedgerRules.OutboxItem {
        LedgerRules.OutboxItem(cid: cid, kind: kind, takeNo: take, macAt: 1)
    }

    private func waiting(_ name: String) -> [String] {
        let url = folder(name).appendingPathComponent(LedgerRules.outboxFileName)
        return (try? String(contentsOf: url, encoding: .utf8)).map(LedgerRules.decodeOutbox)?.map(\.cid) ?? []
    }

    func testWhatIsNotSentStaysForARoomsNextRecordingAndTakesGoOnCounting() throws {
        let l = ledger(rooms: true)
        try FileManager.default.createDirectory(at: folder("one"), withIntermediateDirectories: true)
        l.use(folder: folder("one"))
        l.enqueue([event("s1", "rec.start", take: 1), event("p1", "rec.stop", take: 1)])
        l.use(folder: folder("two"))
        XCTAssertEqual(l.outbox.map(\.cid), ["s1", "p1"])
        XCTAssertEqual(l.takes, 1)
        l.enqueue([event("s2", "rec.start", take: l.takes + 1)])
        XCTAssertEqual(l.takes, 2)
        XCTAssertEqual(l.folder(of: l.outbox[0])?.path, folder("one").path)
        XCTAssertEqual(l.folder(of: l.outbox[2])?.path, folder("two").path)
        XCTAssertEqual(waiting("one"), ["s1", "p1"], "for the next launch, should this one end first")
        XCTAssertEqual(waiting("two"), ["s2"])
        l.settle(cid: "s1")
        XCTAssertEqual(waiting("one"), ["p1"])
        l.settle(cid: "p1")
        for name in [LedgerRules.outboxFileName, LiveTruthRules.roomFileName] {
            XCTAssertFalse(FileManager.default.fileExists(atPath: folder("one").appendingPathComponent(name).path), name)
        }
        XCTAssertEqual(l.outbox.map(\.cid), ["s2"])
        XCTAssertEqual(waiting("two"), ["s2"])
    }

    func testAnotherSessionTakesNothingAlong() {
        let l = ledger(rooms: true)
        l.use(folder: folder("one"))
        l.enqueue([event("s1", "rec.start", take: 1)])
        l.use(folder: folder("two"))
        l.enter(LiveTruthRules.Room(code: "OTHER", hostKey: "other"))
        XCTAssertEqual(l.outbox, [])
        l.use(folder: folder("three"))
        l.enqueue([event("s2", "rec.start", take: 1)])
        XCTAssertEqual(waiting("one"), ["s1"], "for the next launch")
        XCTAssertEqual(waiting("three"), ["s2"])
        XCTAssertEqual(l.takes, 1)
    }

    func testADeletedRecordingIsNotMadeAgain() throws {
        let l = ledger(rooms: true)
        l.use(folder: folder("one"))
        l.enqueue([event("s1", "rec.start", take: 1)])
        try FileManager.default.removeItem(at: folder("one"))
        l.use(folder: folder("two"))
        l.enqueue([event("s2", "rec.start", take: 2)])
        XCTAssertEqual(l.outbox.map(\.cid), ["s1", "s2"], "still sent")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder("one").path))
        l.settle(cid: "s1")
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder("one").path))
    }

    func testWithRoomsOffTheLedgerIsAsItWas() {
        let l = ledger(rooms: false)
        l.use(folder: folder("one"))
        l.enqueue([event("s1", "rec.start", take: 1)])
        l.use(folder: folder("two"))
        XCTAssertEqual(l.outbox, [])
        XCTAssertEqual(l.takes, 0)
        XCTAssertEqual(waiting("one"), ["s1"])
        XCTAssertEqual(l.folder(of: event("s1", "rec.start", take: 1))?.path, folder("two").path)
    }
}
