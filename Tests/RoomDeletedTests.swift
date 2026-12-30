//
//  RoomDeletedTests.swift
//
//  "Recently deleted": gone for good, one or all, asked first. It stays gone from the backup, an older file, another
//  copy of the app and the web. Every file is in a temporary folder.
//

import XCTest

@MainActor final class RoomDeletedTests: XCTestCase {
    private var folder: URL!
    private var file: URL { folder.appendingPathComponent("rooms.json") }
    private var backup: URL { folder.appendingPathComponent("rooms.backup.json") }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("room-deleted-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func open() -> RoomLibrary { RoomLibrary(folder: folder, firstName: "My room") }

    /// Your own room, one that stays, and `count` deleted ones, all called "New room".
    private func library(deleted count: Int) -> (RoomLibrary, [UUID]) {
        var library = open()
        library.add(name: "Stays")
        let ids = (0..<count).map { _ in library.add(name: "New room").id }
        ids.forEach { library.delete($0) }
        return (library, ids)
    }

    private func names(_ library: RoomLibrary) -> [String] { library.rooms.map(\.name).sorted() }
    private func text(_ url: URL) -> String { (try? String(contentsOf: url, encoding: .utf8)) ?? "" }

    private func picture(of id: UUID) -> URL {
        let at = RoomPictureStore(appData: folder).folder.appendingPathComponent(id.uuidString)
        try? FileManager.default.createDirectory(at: at, withIntermediateDirectories: true)
        let file = at.appendingPathComponent("a.png")
        let png = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhWpEvQAAAABJRU5ErkJggg=="
        try? Data(base64Encoded: png)?.write(to: file)
        return file
    }

    func testOneGoesAndTheOthersStay() {
        var (library, ids) = library(deleted: 3)
        let (mine, kept) = (picture(of: ids[0]), picture(of: ids[1]))
        library.deleteForGood([ids[0]])
        XCTAssertEqual(Set(library.deleted.map(\.room.id)), Set(ids.dropFirst()))
        XCTAssertFalse(FileManager.default.fileExists(atPath: mine.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path))
        XCTAssertFalse(text(file).contains(ids[0].uuidString))
        XCTAssertFalse(text(backup).contains(ids[0].uuidString))
        library.restore(ids[0])
        XCTAssertNil(library.room(ids[0]))
        XCTAssertNil(open().room(ids[0]))
        XCTAssertEqual(open().deleted.count, 2)
    }

    func testAllGoAndNoRoomThatIsNotDeletedIsTouched() {
        var (library, ids) = library(deleted: 4)
        let before = library.rooms
        library.deleteForGood(ids + before.map(\.id))
        XCTAssertEqual(library.rooms, before)
        XCTAssertEqual(library.deleted, [])
        XCTAssertEqual(library.deletedList(), [])
        XCTAssertEqual(open().rooms, before)
    }

    func testTheOpenRoomAndYourOwnAreNeverOffered() throws {
        var (library, ids) = library(deleted: 2)
        library.openRoom = ids[0]
        XCTAssertEqual(library.deletedList().map(\.id), [ids[1]])
        library.deleteForGood(ids)
        XCTAssertEqual(library.deleted.map(\.room.id), [ids[0]])
        XCTAssertNotNil(library.personal)
        library.deleteForGood([try XCTUnwrap(library.personal?.id)])
        XCTAssertNotNil(open().personal)
    }

    func testAFileFromBeforeThisReadsAsItDid() {
        var (library, ids) = library(deleted: 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("rooms.gone").path))
        library = open()
        XCTAssertEqual(Set(library.deletedList().map(\.id)), Set(ids))
        XCTAssertEqual(names(library), ["My room", "Stays"])
    }

    /// The backup, and a file an older copy of the app wrote back, still name the room.
    func testItDoesNotComeBackFromTheBackupOrAnOldFile() throws {
        var (library, ids) = library(deleted: 1)
        let old = try Data(contentsOf: file)
        library.restore(ids[0])
        let whileHere = try Data(contentsOf: file)
        library.delete(ids[0])
        library.deleteForGood(ids)
        for stale in [old, whileHere] {
            try Data("damaged".utf8).write(to: file)
            try stale.write(to: backup)
            XCTAssertNil(open().room(ids[0]))
            XCTAssertEqual(open().deleted, [])
            try stale.write(to: file)
            XCTAssertNil(open().room(ids[0]))
            XCTAssertEqual(open().deleted, [])
        }
    }

    func testAnotherCopyOfTheAppDoesNotBringItBack() {
        var (first, ids) = library(deleted: 2)
        var other = open()
        first.deleteForGood([ids[0]])
        other.restore(ids[0])
        XCTAssertNil(other.room(ids[0]))
        other.add(name: "Theirs")
        XCTAssertNil(other.room(ids[0]))
        XCTAssertEqual(other.deleted.map(\.room.id), [ids[1]])
        XCTAssertFalse(other.add(id: ids[0], name: "New room"))
        XCTAssertNil(open().room(ids[0]))
        XCTAssertFalse(text(file).contains(ids[0].uuidString))
        first.add(name: "Mine")
        XCTAssertNil(open().room(ids[0]))
    }

    /// Brought back by the other copy before this one deletes it for good: it is a room again, and is left alone.
    func testARoomBroughtBackElsewhereIsLeftAlone() {
        var (first, ids) = library(deleted: 1)
        var other = open()
        other.restore(ids[0])
        first.deleteForGood(ids)
        XCTAssertNotNil(first.room(ids[0]))
        XCTAssertNotNil(open().room(ids[0]))
    }

    func testTheRowsSayWhenAndTellTwinsApart() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_800_000_000)   // 15 Jan 2027, 08:00
        var library = open()
        for (name, ago) in [("New room", 86_400.0), ("New room", 90_000), ("Hall", 0), ("Old", 10 * 86_400)] {
            let id = library.add(name: name).id
            library.delete(id, at: now.addingTimeInterval(-ago))
        }
        let lines = library.deletedList(now: now, calendar: calendar).map { "\($0.name): \($0.line)" }
        XCTAssertEqual(Set(lines), ["New room: Deleted yesterday, 8:00", "New room: Deleted yesterday, 7:00",
                                    "Hall: Deleted today", "Old: Deleted 5 Jan"])
    }

    // MARK: The presses

    @MainActor private struct Presses {
        let engine = CardEngine()
        let visit: RoomVisit
        let list: RoomListPresses
        var actions = RoomActions()

        init(_ library: RoomLibrary) {
            visit = RoomVisit(engine: engine, library: library)
            list = RoomListPresses(engine: engine, visit: visit)
            list.wire(&actions)
        }
    }

    func testBothAskFirstAndCancelLeavesEverything() {
        let (library, ids) = library(deleted: 3)
        let mac = Presses(library)
        var asked: [RoomDeleteQuestion] = []
        mac.list.ask = { question, _ in asked.append(question) }
        mac.actions.deleteForGood(ids[0])
        mac.actions.deleteAllForGood()
        XCTAssertEqual(mac.visit.library.deleted.count, 3)
        XCTAssertEqual(mac.engine.asked, [])
        XCTAssertEqual(asked.map(\.title), ["Delete New room for good?", "Delete 3 rooms for good?"])
        XCTAssertEqual(asked.map(\.button), ["Delete for good", "Delete all for good"])
        XCTAssertEqual(asked[0].text, "Its settings and its link go, and cannot be brought back. No recordings are deleted.")
        for question in asked {
            let prompt = question.prompt
            XCTAssertEqual(prompt.returns().map { prompt.presses[$0].words }, RoomPrompt.cancel)
        }
    }

    func testTheWordsNamePicturesAndRecordingsWhenThereAreSome() throws {
        var (library, ids) = library(deleted: 2)
        library.restore(ids[0])
        library.update(ids[0]) { $0.sessionIDs = ["Hall - 2026-12-01 10-00"] }
        library.delete(ids[0])
        _ = picture(of: ids[0])
        let one = try XCTUnwrap(library.forGoodQuestion([ids[0]], all: false))
        XCTAssertEqual(one.text, "Its settings, its own pictures and its link go, and cannot be brought back. "
                       + "Its recordings stay in Recordings.")
        let all = try XCTUnwrap(library.forGoodQuestion(ids, all: true))
        XCTAssertEqual(all.text, "Their settings, their own pictures and their links go, and cannot be brought back. "
                       + "Their recordings stay in Recordings.")
    }

    /// The words\u{2019} promise: the files are left, and Recordings lists them with or without the room.
    func testARoomsRecordingsStay() throws {
        var (library, ids) = library(deleted: 1)
        library.restore(ids[0])
        let take = folder.appendingPathComponent("recordings/Hall - 2026-12-01 10-00")
        try FileManager.default.createDirectory(at: take, withIntermediateDirectories: true)
        let video = take.appendingPathComponent("take.mp4")
        try Data("video".utf8).write(to: video)
        library.update(ids[0]) { $0.sessionIDs = [take.lastPathComponent] }
        library.delete(ids[0])
        let mac = Presses(library)
        mac.list.ask = { _, yes in yes() }
        mac.actions.deleteAllForGood()
        XCTAssertEqual(try Data(contentsOf: video), Data("video".utf8))
        let found = RoomSessions.read(take) { $0.pathExtension == "mp4" }
        let rows = RoomSessions.rows(found, cloud: [], rooms: mac.visit.library.rooms, facts: RoomRecordingFacts())
        XCTAssertEqual(rows.map(\.name), ["Hall"])
    }

    /// Only the rooms the question named: one deleted while it was up stays.
    func testARoomDeletedWhileAskedStays() {
        let (library, ids) = library(deleted: 1)
        let mac = Presses(library)
        var yes: () -> Void = {}
        mac.list.ask = { yes = $1 }
        mac.actions.deleteAllForGood()
        let late = mac.visit.library.add(name: "Late").id
        mac.visit.library.delete(late)
        mac.visit.justDeleted = ids[0]
        yes()
        XCTAssertEqual(mac.visit.library.deleted.map(\.room.id), [late])
        XCTAssertNil(mac.visit.justDeleted)
        XCTAssertEqual(mac.engine.asked, ["retire"])
    }

    // MARK: The web

    /// Deleted and gone for good with no network: the web is told later, and never brings it back meanwhile.
    func testOfflineTheWebIsToldLaterAndNothingComesBack() async {
        for signedOut in [false, true] {
            let service = FakeCards()
            let engine = CardEngine()
            let visit = RoomVisit(engine: engine, library: open())
            let setup = RoomSetupPresses(engine: engine, visit: visit,
                                         list: RoomListPresses(engine: engine, visit: visit))
            var who: RoomCardSignIn? = RoomCardSignIn(account: "a", token: "a")
            var uptime: TimeInterval = 1
            let link = RoomCardLink(visit: visit, changer: setup.changer, service: service, signIn: { who },
                                    now: { 1_000 }, uptime: { uptime })
            let id = visit.library.add(name: "New room").id
            await link.run()
            XCTAssertNotNil(service.rows["a"]?[id.uuidString])
            if signedOut { who = nil } else { service.fail = (0, Data()) }
            visit.library.delete(id)
            visit.library.deleteForGood([id])
            await link.run()
            XCTAssertNotEqual(service.rows["a"]?[id.uuidString]?.deleted, true)
            who = RoomCardSignIn(account: "a", token: "a")
            service.fail = nil
            uptime += 1_000
            await link.run()
            XCTAssertEqual(service.rows["a"]?[id.uuidString]?.deleted, true, "signed out: \(signedOut)")
            await link.run()
            XCTAssertNil(visit.library.room(id))
            XCTAssertNil(open().room(id))
        }
    }
}
