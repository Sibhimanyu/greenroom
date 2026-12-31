import AVFoundation
import XCTest

/// The list and the files after a recording (night 3, M2): folders counted once and only shared ones followed, the
/// Send card made once for each change, and "Save a copy" of an edit as a job. All on made-up recordings.
@MainActor final class RoomListFilesTests: XCTestCase {
    private var home: URL!

    override func setUp() async throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("RoomListFilesTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: home) }

    // MARK: 500 recordings, the old way and the new

    func testFiveHundredRecordingsAreCountedAndFollowedAsBeforeOnlyFaster() throws {
        let before = try library("before"), after = try library("after")
        let rooms = (0..<7).map { SavedRoom(name: "Room \($0)") }
        let found = RoomSessionsScan.scan(RoomSessionsScan.folders(in: [before.root])) { $0.pathExtension == "mov" }
        let fresh = RoomSessionsScan.scan(RoomSessionsScan.folders(in: [after.root])) { $0.pathExtension == "mov" }
        XCTAssertEqual(found.files.count, 500)
        XCTAssertEqual(fresh.cloudMarks.count, 9, "three noted, six moved")

        func subject(_ one: RoomRecordingFile, others: Int) -> RoomSender.Subject {
            .init(file: one.file, name: RoomSessions.name(of: one, room: RoomSessions.room(of: one, in: rooms)),
                  length: nil, others: others, received: false)
        }
        func siblings(_ one: RoomRecordingFile, _ all: [RoomRecordingFile]) -> Int {
            all.filter { $0.folder.path == one.folder.path && $0.id != one.id }.count
        }

        // As it was: every recording counted against every other, and followed.
        let old = RoomSender { before.stub }
        var began = Date()
        for one in found.files { old.follow(subject(one, others: siblings(one, found.files))) }
        let oldSeconds = Date().timeIntervalSince(began)

        let new = RoomSender { after.stub }
        began = Date()
        let counts = RoomSessions.counts(fresh.files)
        new.followShared(fresh.files, records: RoomRecordingPlaces.records(Array(after.stub.records.values), owner: nil,
                                                                           deletedLinks: fresh.deletedLinks),
                         notes: fresh.cloudMarks) { subject($0, others: (counts[$0.folder.path] ?? 1) - 1) }
        let newSeconds = Date().timeIntervalSince(began)

        began = Date()
        let slow = found.files.map { siblings($0, found.files) }
        let slowSeconds = Date().timeIntervalSince(began)
        began = Date()
        let quick = found.files.map { (RoomSessions.counts(found.files)[$0.folder.path] ?? 1) - 1 }.first
        let onceSeconds = Date().timeIntervalSince(began) / Double(found.files.count)
        let once = RoomSessions.counts(found.files)
        XCTAssertEqual(found.files.map { (once[$0.folder.path] ?? 1) - 1 }, slow)
        XCTAssertEqual(quick, slow.first)

        print(String(format: "M2 500 recordings: follow %.1f ms -> %.1f ms (records read %d -> %d); counting %.1f ms -> %.1f ms",
                     oldSeconds * 1000, newSeconds * 1000, before.stub.reads, after.stub.reads,
                     slowSeconds * 1000, onceSeconds * 1000))
        XCTAssertEqual(notes(after.root), notes(before.root), "the same notes beside the same recordings")
        XCTAssertEqual(after.stub.adopted.sorted(), before.stub.adopted.sorted(), "the same moved folders taken back")
        XCTAssertEqual(before.stub.adopted.count, 6)
        XCTAssertLessThan(after.stub.reads, before.stub.reads / 5)
        XCTAssertLessThan(newSeconds, oldSeconds)
    }

    /// 480 folders of one recording and two of ten; some shared, some noted already, some moved since they were shared.
    private func library(_ name: String) throws -> (root: URL, stub: Stub) {
        let root = home.appendingPathComponent(name, isDirectory: true)
        let stub = Stub()
        for i in 0..<482 {
            let folder = root.appendingPathComponent(String(format: "Talk %03d", i), isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for take in 0..<(i < 480 ? 1 : 10) {
                try Data("x".utf8).write(to: folder.appendingPathComponent("take\(take).mov"))
            }
        }
        // Paths as the scan gives them (the temporary folder is a link).
        let folders = RoomSessionsScan.folders(in: [root]).sorted { $0.lastPathComponent < $1.lastPathComponent }
        for (i, folder) in folders.enumerated() {
            let take = folder.appendingPathComponent("take0.mov")
            func note(_ words: String) throws {
                RoomSender.makeEditFolder(for: RoomSender.sessionMark(of: take))
                try Data(words.utf8).write(to: RoomSender.sessionMark(of: take))
            }
            if i % 20 == 0 || i == 481 {
                var record = ShareRecord(folderPath: folder.path, title: "t", recipients: [], role: .viewer, note: "",
                                         options: ShareOptions())
                record.sessionID = "s\(i)"
                stub.records[folder.path] = record
                // Noted already, and noted wrongly.
                if i == 0 || i == 20 { try note("s\(i)") }
                if i == 40 { try note("another") }
            } else if i % 90 == 7 {
                try note("moved-\(i)")
            }
        }
        return (root, stub)
    }

    private func notes(_ root: URL) -> [String: String] {
        var found: [String: String] = [:]
        for case let path as String in FileManager.default.enumerator(atPath: root.path)! where path.hasSuffix(".cloudid") {
            found[path] = try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
        }
        return found
    }

    // MARK: The Send card

    func testTheSendCardIsMadeOnceForEachChangeAndDrawingItReadsNothing() throws {
        let take = home.appendingPathComponent("talk.mp4")
        try Data("original".utf8).write(to: take)
        let stub = Stub()
        let sender = RoomSender { stub }
        XCTAssertNil(sender.shown)
        sender.open(.init(file: take, name: "Talk", length: 40, others: 0, received: false))
        sender.remake()

        stub.reads = 0
        var drawn: RoomSend?
        for _ in 0..<6 { drawn = sender.card }
        let old = stub.reads
        stub.reads = 0
        for _ in 0..<6 { XCTAssertEqual(sender.shown, drawn) }
        print("M2 send card, six draws: backend asked \(old) -> \(stub.reads) times")
        XCTAssertGreaterThanOrEqual(old, 6)
        XCTAssertEqual(stub.reads, 0)

        // A change is seen once the card is made again, and a closed card is gone.
        stub.signedIn = false
        sender.remake()
        XCTAssertEqual(sender.shown?.stage, .signedOut)
        sender.close()
        sender.remake()
        XCTAssertNil(sender.shown)
    }

    // MARK: Save a copy

    func testSavingACopyIsOneJobAtATimeForARecordingAndCanBeStopped() async throws {
        let take = try await editedTake(seconds: 30)
        let target = home.appendingPathComponent("copy.mp4")
        try Data("what was there".utf8).write(to: target)
        let board = Board()
        var said: [RoomSaveCopy.Words] = []
        var writes = 0, changes = 0
        let copies = RoomSaveCopy(board: board, write: {
            writes += 1
            try await RoomEditRender.export(take: $0, to: $1, onProgress: $2)
        }, say: { said.append($0) })
        copies.changed = { changes += 1 }

        // Stopped as it writes: at once, and what was at the place is as it was.
        copies.start(take, name: "Talk", to: target)
        XCTAssertEqual(board.items.values.map(\.state), [.running])
        XCTAssertEqual(board.items.values.first?.kind, .render)
        XCTAssertEqual(JobQuitRules.count(Array(board.items.values)), 1, "quitting asks")
        XCTAssertEqual(copies.words(take), "Saving a copy, 0%")
        copies.start(take, name: "Talk", to: home.appendingPathComponent("second.mp4"))
        XCTAssertEqual(said.last?.title, "Saving a copy, 0%")
        while board.best == 0 { try await Task.sleep(nanoseconds: 2_000_000) }
        XCTAssertGreaterThan(changes, 1, "the pages are told as it goes")
        copies.stop(take)
        XCTAssertNil(copies.words(take))
        XCTAssertTrue(board.items.isEmpty)
        XCTAssertEqual(said.last?.title, "The copy was stopped")

        // Another is started before the stopped one has ended: the old one takes nothing of the new one with it.
        let new = home.appendingPathComponent("new.mp4")
        copies.start(take, name: "Talk", to: new)
        await copies.settled()
        XCTAssertEqual(writes, 2)
        XCTAssertEqual(said.last?.title, "Copy saved")
        XCTAssertEqual(board.items.values.map(\.state), [.done])
        let frames = try await AVURLAsset(url: new).loadTracks(withMediaType: .video)
        XCTAssertFalse(frames.isEmpty)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(try Data(contentsOf: target), Data("what was there".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: home.appendingPathComponent("second.mp4").path))
        XCTAssertNil(copies.words(take), "another can be saved")

        // Stopped from the Activity centre, with nothing there before: no half file.
        let third = home.appendingPathComponent("third.mp4")
        copies.start(take, name: "Talk", to: third)
        board.cancel(RoomSaveCopy.id(take))
        await copies.settled()
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertFalse(FileManager.default.fileExists(atPath: third.path))
    }

    func testACopyThatWaitsItsTurnCanBeStoppedAndAFailedOneSaysSo() async throws {
        let board = Board()
        var said: [RoomSaveCopy.Words] = []
        struct Full: LocalizedError { var errorDescription: String? { "The disk is full." } }
        let copies = RoomSaveCopy(board: board, write: { _, _, _ in throw Full() }, say: { said.append($0) })
        let take = home.appendingPathComponent("a.mp4")
        board.busy = true
        copies.start(take, name: "Talk", to: home.appendingPathComponent("b.mp4"))
        XCTAssertEqual(said.last?.title, "The copy waits for the other export")
        XCTAssertEqual(copies.words(take), "A copy is waiting to be saved")
        copies.stop(take)
        XCTAssertEqual(said.last?.title, "The copy was stopped")
        XCTAssertTrue(board.items.isEmpty)

        board.busy = false
        copies.start(take, name: "Talk", to: home.appendingPathComponent("b.mp4"))
        await copies.settled()
        XCTAssertEqual(said.last?.title, "The copy was not saved")
        XCTAssertEqual(said.last?.failed, true)
        XCTAssertTrue(board.items.isEmpty)
    }

    func testAnUneditedRecordingIsClonedAtOnceWithNoJob() throws {
        let take = home.appendingPathComponent("talk.mov")
        try Data("the recording".utf8).write(to: take)
        let target = home.appendingPathComponent("copy.mov")
        try Data("what was there".utf8).write(to: target)
        let board = Board()
        var said: [RoomSaveCopy.Words] = []
        let copies = RoomSaveCopy(board: board, write: { _, _, _ in XCTFail("nothing is made") }, say: { said.append($0) })
        copies.copy(take, name: "Talk", to: target)
        XCTAssertEqual(said.map(\.title), ["Copy saved"])
        XCTAssertTrue(board.items.isEmpty)
        XCTAssertEqual(try Data(contentsOf: target), Data("the recording".utf8))
        XCTAssertEqual(try names(), ["copy.mov", "talk.mov"])
        XCTAssertFalse(RoomFileCopy.clone(home.appendingPathComponent("gone.mov"), to: target))
        XCTAssertEqual(try Data(contentsOf: target), Data("the recording".utf8))
    }

    /// Where the disk can't clone: byte by byte, moved into place only when whole.
    func testAByteByByteCopySaysHowFarAndAStopOrFailureLeavesWhatWasThere() async throws {
        let take = home.appendingPathComponent("talk.mov")
        let bytes = Data((0..<(32 << 20)).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        try bytes.write(to: take)
        let old = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: take.path)
        let target = home.appendingPathComponent("copy.mov")
        try Data("what was there".utf8).write(to: target)
        let seen = Seen()

        let stopped = Task { try await RoomFileCopy.write(take, to: target) { seen.add($0); seen.stop?() } }
        seen.stop = { stopped.cancel() }
        do {
            try await stopped.value
            XCTFail("it was stopped")
        } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
        XCTAssertEqual(try Data(contentsOf: target), Data("what was there".utf8))
        XCTAssertEqual(try names(), ["copy.mov", "talk.mov"])

        do {
            try await RoomFileCopy.write(home.appendingPathComponent("gone.mov"), to: target) { _ in }
            XCTFail("there is nothing to copy")
        } catch {}
        XCTAssertEqual(try Data(contentsOf: target), Data("what was there".utf8))

        seen.stop = nil
        seen.all = []
        try await RoomFileCopy.write(take, to: target) { seen.add($0) }
        XCTAssertGreaterThan(seen.all.count, 1, "said how far")
        XCTAssertEqual(seen.all, seen.all.sorted())
        XCTAssertEqual(try Data(contentsOf: target), bytes)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: target.path)[.modificationDate] as? Date, old)

        // As a job: the quit question, and said once.
        let board = Board()
        var said: [RoomSaveCopy.Words] = []
        let copies = RoomSaveCopy(board: board, write: { _, _, _ in XCTFail("not an edit") }, say: { said.append($0) })
        copies.start(take, name: "Talk", to: home.appendingPathComponent("second.mov")) {
            try await RoomFileCopy.write($0, to: $1, progress: $2)
        }
        XCTAssertEqual(JobQuitRules.count(Array(board.items.values)), 1)
        await copies.settled()
        XCTAssertEqual(said.map(\.title), ["Saving a copy", "Copy saved"])
    }

    func testWhileACopyIsSavedTheSendCardSaysSoAndItsButtonStops() {
        var facts = RoomSendFacts(name: "Talk")
        XCTAssertFalse(facts.card.savingCopy)
        facts.saving = "Saving a copy, 40%"
        XCTAssertTrue(facts.card.savingCopy)
        XCTAssertEqual(facts.card.progress, "Saving a copy, 40%.")
        facts.copying = 0.5
        XCTAssertEqual(facts.card.progress, "Saving a copy, 40%. Uploading to your cloud, 50%. You can leave this page.")
        facts.signedIn = false
        XCTAssertTrue(facts.card.savingCopy, "also signed out")
    }

    // MARK: Delete while a copy is saved

    func testDeletingARecordingWhoseCopyIsBeingSavedAsksOnceAndStopsItFirst() async throws {
        let root = home.appendingPathComponent("Recordings", isDirectory: true)
        let folder = root.appendingPathComponent("Hall", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: folder.appendingPathComponent("talk.mov"))
        let list = RoomRecordingList(roots: { [root] }, isRecording: { $0.pathExtension == "mov" })
        list.refresh()
        for _ in 0..<2000 where list.isReading { try await Task.sleep(nanoseconds: 500_000) }
        let id = try XCTUnwrap(list.recordings.first?.id)
        let door = Door()
        let sender = RoomSender { Stub() }
        let deleter = RoomRecordingDeleter(list: list, sender: sender, door: door)
        var asked: [RoomDeleteQuestion] = []
        var yes: () -> Void = {}
        deleter.page = .init(ask: { asked.append($0); yes = $1 }, row: { _ in ("Talk", "Today, 10:00", false) })

        deleter.ask(id)
        XCTAssertFalse(try XCTUnwrap(asked.last).text.contains("copy being saved"))
        door.saving = true
        deleter.ask(id)
        XCTAssertEqual(asked.count, 2)
        XCTAssertTrue(try XCTUnwrap(asked.last).text.hasSuffix("The copy being saved is stopped."))
        XCTAssertEqual(door.done, [], "nothing until yes")
        yes()
        XCTAssertEqual(door.done, ["stop the copy", "trash"])
        XCTAssertEqual(asked.count, 2, "one question")

        let shared = RoomSessions.deleteQuestion(name: "Talk", when: "Today, 10:00", removal: .folder(folder),
                                                 watched: RoomStillWatched(people: 2), savingCopy: true)
        XCTAssertTrue(shared.text.hasSuffix("\n\nThe copy being saved is stopped."))
    }

    private func names() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: home.path).sorted()
    }

    private final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        var all: [Double] = []
        var stop: (() -> Void)?
        func add(_ value: Double) { lock.lock(); all.append(value); lock.unlock() }
    }

    private final class Door: RoomDeleteDoor {
        var saving = false
        var done: [String] = []
        func use(of folder: URL) -> RoomFolderUse { RoomFolderUse() }
        let clipFiles: @Sendable (URL) -> [URL] = { _ in [] }
        func hasCloudCopy(_ folder: String) -> Bool { false }
        func trash(folder: URL) { done.append("trash"); try? FileManager.default.removeItem(at: folder) }
        func trash(files: [URL]) { done.append("trash") }
        func isSavingCopy(of file: URL) -> Bool { saving }
        func stopSavingCopy(of file: URL) { if saving { done.append("stop the copy") } }
    }

    /// A made-up recording with one stretch taken out.
    private func editedTake(seconds: Double) async throws -> URL {
        let take = home.appendingPathComponent("Take.mp4")
        try await RoomEditFixtures.clip(take, seconds: seconds, on: [2...5])
        var doc = RoomEditDocument()
        doc.apply { $0.changes = [RoomEditChange(kind: .remove, spans: [RoomEditSpan(start: 1, end: 2)])] }
        XCTAssertTrue(RoomEditStore.save(doc, for: take))
        return take
    }

    /// The Activity centre's part: one render at a time.
    private final class Board: RoomJobBoard {
        var items: [String: JobItem] = [:]
        var busy = false
        var best = 0.0
        private var stops: [String: () -> Void] = [:]
        func item(_ id: String) -> JobItem? { items[id] }
        func add(_ item: JobItem, cancel: @escaping () -> Void, start: @escaping () -> Void) {
            var item = item
            stops[item.id] = cancel
            item.state = busy ? .queued : .running
            items[item.id] = item
            if !busy { start() }
        }
        func progressed(_ id: String, _ fraction: Double) {
            items[id]?.progress = fraction
            best = max(best, fraction)
        }
        func done(_ id: String) { items[id]?.state = .done }
        /// The centre's own Cancel.
        func cancel(_ id: String) { stops[id]?() }
        func remove(_ id: String) { items[id] = nil }
    }

    /// Sharing as `ShareController` answers it: a record is found by looking through them, and its folder's details
    /// are read from disk.
    private final class Stub: RoomSendBackend {
        var records: [String: ShareRecord] = [:]
        var reads = 0
        var adopted: [String] = []
        var signedIn = true
        var account: String? { reads += 1; return "one" }
        var connection: RoomSendConnection { reads += 1; return .connected }
        var anyoneOffered: Bool { false }
        func record(for folder: String) -> ShareRecord? {
            reads += 1
            guard let record = records.values.first(where: { $0.folderPath == folder }) else { return nil }
            _ = SessionMetadata.load(in: URL(fileURLWithPath: folder))
            return record
        }
        func adopt(session: String, folder: String) -> Bool {
            if session.hasPrefix("moved") { adopted.append("\(session) \(URL(fileURLWithPath: folder).lastPathComponent)") }
            return false
        }
        func isEdited(_ file: URL) -> Bool { reads += 1; return false }
        func refreshConnection() {}
        func connect() {}
        func uploading(_ folder: String) -> Double? { reads += 1; return nil }
        func problem(_ folder: String) -> String? { nil }
        func share(folder: URL, title: String, length: Double?, emails: [String]) {}
        func remove(_ email: String, folder: String) {}
        func turnOff(folder: String) {}
        func link(sessionID: String) -> String? { nil }
        func writeEdit(of file: URL, to destination: URL) async throws {}
        func whenIdle(_ folder: String) async {}
        func update(folder: String) async -> Bool { true }
        func playEdit(folder: String) async {}
        func anyoneOn(sessionID: String) async throws -> String { "" }
        func anyoneOff(sessionID: String) async throws {}
        func watchers(folder: String) -> (emails: Set<String>, web: Int?) { ([], 0) }
        func stopSharing(folder: String) async throws {}
        func rename(folder: URL, to name: String) {}
    }
}
