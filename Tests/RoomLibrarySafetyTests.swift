import XCTest

/// What rooms.json must survive: a newer build, one bad value, a read that fails, a second copy, a full disk.
/// Everything is in a temporary folder.
final class RoomLibrarySafetyTests: XCTestCase {

    private var folder: URL!
    private var file: URL { folder.appendingPathComponent("rooms.json") }
    private var backup: URL { folder.appendingPathComponent("rooms.backup.json") }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("room-safety-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        for url in [folder!, file, backup] {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        }
        try? FileManager.default.removeItem(at: folder)
    }

    private func open() -> RoomLibrary { RoomLibrary(folder: folder, firstName: "My room") }
    private func names() -> [String] { open().rooms.map(\.name) }

    private func write(_ text: String, to url: URL? = nil) throws {
        try Data(text.utf8).write(to: url ?? file)
    }

    private func asides() throws -> [Data] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path)
            .filter { !["rooms.json", "rooms.backup.json", RoomPersonal.fileName].contains($0) }.sorted()
            .map { try Data(contentsOf: folder.appendingPathComponent($0)) }
    }

    private let one = "11111111-1111-1111-1111-111111111111"
    private let two = "22222222-2222-2222-2222-222222222222"

    private func rooms(_ list: [String], version: Int = 1) -> String {
        "{\"version\":\(version),\"rooms\":[\(list.joined(separator: ","))]}"
    }

    private func room(_ id: String, _ name: String, _ more: String = "") -> String {
        "{\"id\":\"\(id)\",\"name\":\"\(name)\"\(more)}"
    }

    // MARK: Today's format

    func testAFileAsTodayWritesItLoadsWholeAndIsNotCopiedAside() throws {
        try write("""
        {
          "countdownLength" : 10,
          "deleted" : [ { "at" : \(Date().timeIntervalSinceReferenceDate), "room" : \(room(two, "Old")) } ],
          "rooms" : [ {
            "appsToOpen" : [ "com.apple.Keynote" ], "audienceScreen" : "presenterLaptop",
            "cameraUID" : "cam", "displays" : { "second" : "audienceScreen", "third" : "nothing" },
            "guestLink" : { "account" : "a", "joinURL" : "https://example.invalid/j/7", "made" : 7, "meetingID" : 7,
                            "name" : "Hall", "passcode" : "p", "provider" : "zoom" },
            "id" : "\(one)", "keptPeople" : [ { "id" : "\(two)", "kind" : "phone", "name" : "Phone" } ],
            "lastAudience" : 30, "lastPeople" : 3, "lastRemote" : 2, "lastShared" : true, "lastUsed" : 100,
            "layoutID" : "side-by-side", "micUID" : "mic", "name" : "Hall", "questionsOn" : true,
            "recordOnOpen" : true, "remotePeople" : "walkIn",
            "schedule" : { "hour" : 14, "minute" : 30, "weekdays" : [ 2, 4 ] }, "sessionIDs" : [ "b", "a" ],
            "setup" : {
              "alwaysIncludeMe" : true, "audience" : { "parts" : [ "questions" ], "rooms" : true },
              "recordingLayout" : "sideBySide",
              "screens" : [ { "choices" : [ "audience", "people" ], "identity" : { "model" : 2, "name" : "TV",
                              "serial" : 3, "uuid" : "u", "vendor" : 1 },
                              "offered" : [ "audience", "people" ], "pieces" : [ "chat" ], "use" : "people" } ],
              "separateRecording" : true,
              "uses" : { "audience" : true, "pieces" : [ "chat" ], "second" : true }
            },
            "tint" : "honey", "withoutCamera" : true
          } ],
          "version" : 1
        }
        """)
        var library = open()
        let room = try XCTUnwrap(library.rooms.first)
        XCTAssertEqual(library.countdownLength, 10)
        XCTAssertEqual(library.deleted.map(\.room.name), ["Old"])
        XCTAssertEqual(room.tint, .honey)
        XCTAssertEqual(room.audienceScreen, .presenterLaptop)
        XCTAssertEqual(room.remotePeople, .walkIn)
        XCTAssertEqual(room.displays, DisplaySetups(second: .audienceScreen, third: .nothing))
        XCTAssertEqual(room.guestLink?.meetingID, 7)
        XCTAssertEqual(room.keptPeople.map(\.kind), [.phone])
        XCTAssertEqual(room.schedule, RoomSchedule(weekdays: [2, 4], hour: 14, minute: 30))
        XCTAssertEqual(room.sessionIDs, ["b", "a"])
        XCTAssertEqual(room.appsToOpen, ["com.apple.Keynote"])
        XCTAssertEqual([room.lastPeople, room.lastAudience, room.lastRemote], [3, 30, 2])
        XCTAssertEqual(room.setup?.uses, RoomScreenUses(audience: true, second: true, pieces: [.chat]))
        XCTAssertEqual(room.setup?.screens.map(\.use), [.people])
        XCTAssertEqual(room.setup?.screens.map(\.role), ["mine"])
        XCTAssertEqual(room.setup?.screens.first?.show, .mine([.chat], own: nil))
        XCTAssertEqual(room.setup?.audience.wanted, [.questions])
        XCTAssertEqual(room.setup?.recordingLayout, .sideBySide)
        XCTAssertTrue(library.save())
        XCTAssertEqual(open().rooms, library.rooms)
        XCTAssertEqual(try asides(), [])
    }

    // MARK: One bad value, one bad room

    func testAnUnknownValueCostsThatValueOnly() throws {
        try write(rooms([room(one, "Hall", """
            ,"tint":"sky","audienceScreen":"balcony","remotePeople":"hologram","micUID":"mic",\
            "displays":{"second":"hologram","third":"nothing"},\
            "keptPeople":[{"id":"\(one)","name":"Tab","kind":"tablet"},{"id":"\(two)","name":"Maya","kind":"person"}],\
            "setup":{"separateRecording":true,\
            "uses":{"audience":true,"second":true,"pieces":["everyone","hologram"]},\
            "screens":[{"identity":{"uuid":"a","name":"","vendor":0,"model":0,"serial":0},"use":"ceiling","offered":[],"choices":[]},\
            {"identity":{"uuid":"b","name":"","vendor":0,"model":0,"serial":0},"use":"audience","offered":["audience","ceiling"],"choices":["ceiling"]}]}
            """)]))
        let found = try XCTUnwrap(open().rooms.first)
        XCTAssertEqual(found.name, "Hall")
        XCTAssertEqual(found.tint, .sage)
        XCTAssertNil(found.audienceScreen)
        XCTAssertEqual(found.remotePeople, .nobody)
        XCTAssertEqual(found.micUID, "mic")
        XCTAssertEqual(found.displays, DisplaySetups(second: nil, third: .nothing))
        XCTAssertEqual(found.keptPeople.map(\.name), ["Maya"])
        XCTAssertEqual(found.setup?.separateRecording, true)
        XCTAssertEqual(found.setup?.uses, RoomScreenUses(audience: true, second: true, pieces: [.everyone]))
        XCTAssertEqual(found.setup?.screens.map(\.identity.uuid), ["b"])
        XCTAssertEqual(found.setup?.screens.first?.use, .audience)
    }

    func testOneBadRoomCostsThatRoomAndTheFileIsCopiedAsideFirst() throws {
        let text = rooms([room(one, "Hall"), "{\"name\":\"no id\"}", "7", room(two, "Lab")])
        try write(text)
        var library = open()
        XCTAssertEqual(library.rooms.filter { !$0.isPersonal }.map(\.name), ["Hall", "Lab"])
        XCTAssertEqual(try asides(), [], "nothing is written yet")
        library.add(name: "New")
        XCTAssertEqual(open().rooms.filter { !$0.isPersonal }.map(\.name), ["Hall", "Lab", "New"])
        XCTAssertEqual(try asides(), [Data(text.utf8)])
    }

    // MARK: Copies aside

    func testANewerFileIsCopiedAsideBeforeItIsWritten() throws {
        let text = rooms([room(one, "Hall", ",\"newThing\":7")], version: 2)
        try write(text)
        try write(text, to: backup)
        var library = open()
        library.add(name: "New")
        library.add(name: "Newer")
        XCTAssertEqual(try asides().first, Data(text.utf8))
        XCTAssertTrue(try asides().allSatisfy { $0 == Data(text.utf8) })
        XCTAssertEqual(open().rooms.filter { !$0.isPersonal }.map(\.name), ["Hall", "New", "Newer"])
    }

    func testEveryDamagedFileKeepsItsOwnDatedCopy() throws {
        for text in ["first damage", "second damage"] {
            try write(text)
            var library = open()
            library.add(name: "x")
        }
        let kept = Set(try asides().map { String(decoding: $0, as: UTF8.self) })
        XCTAssertTrue(kept.isSuperset(of: ["first damage", "second damage"]), "\(kept)")
    }

    func testAValueOrFieldThisBuildDoesNotKnowIsCopiedAsideOnceEvenWithoutANewVersion() throws {
        for more in [",\"newThing\":7", ",\"tint\":\"sky\"", ",\"displays\":{\"fourth\":\"nothing\"}",
                     ",\"setup\":{\"recordingLayout\":\"spiral\"}", ",\"sessionIDs\":[\"a\",7]"] {
            try FileManager.default.removeItem(at: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let text = rooms([room(one, "Hall", more)])
            try write(text)
            var library = open()
            library.add(name: "A")
            library.add(name: "B")
            var later = open()
            later.add(name: "C")
            XCTAssertEqual(try asides(), [Data(text.utf8)], more)
        }
    }

    func testAnOlderFileWithoutTheNewerFieldsIsWholeAndNullIsTheSameAsMissing() throws {
        try write(rooms([room(one, "Hall"),
                         room(two, "Lab", ",\"tint\":\"oat\",\"lastUsed\":800000000.123456,\"cameraUID\":null,"
                              + "\"setup\":{\"audience\":{\"parts\":[\"questions\"]}}")]))
        var library = open()
        library.add(name: "New")
        XCTAssertEqual(try asides(), [])
    }

    func testWhatThisBuildWroteIsWholeAtTheNextStart() throws {
        var library = open()
        let id = library.add(name: "Hall").id
        library.update(id) {
            $0.lastUsed = Date()
            $0.schedule = RoomSchedule(weekdays: [2], date: Date())
            $0.setup = RoomSetup()
        }
        library.delete(library.rooms[0].id)
        for name in ["A", "B"] {
            var again = open()
            again.add(name: name)
        }
        XCTAssertEqual(try asides(), [])
    }

    // MARK: A read that fails

    func testAFileThatCannotBeReadIsNeverWrittenOverOrMoved() throws {
        try write(rooms([room(one, "Hall")]))
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        var library = open()
        XCTAssertFalse(library.save())
        library.add(name: "New")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0 != RoomPersonal.fileName }, ["rooms.json"])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        XCTAssertEqual(try Data(contentsOf: file), Data(rooms([room(one, "Hall")]).utf8))

        // It reads again: what was there stays, what was added joins it, the stand-in room goes.
        XCTAssertTrue(library.save())
        XCTAssertEqual(library.rooms.filter { !$0.isPersonal }.map(\.name).sorted(), ["Hall", "New"])
        XCTAssertEqual(open().rooms.filter { !$0.isPersonal }.map(\.name).sorted(), ["Hall", "New"])
    }

    // MARK: Two copies of the app

    func testTwoCopiesKeepEachOthersRooms() throws {
        var a = open()
        var b = open()
        let fromA = a.add(name: "A")
        b.add(name: "B")
        XCTAssertEqual(names(), ["My room", "A", "B"])
        XCTAssertEqual(b.rooms.map(\.name), ["My room", "A", "B"])
        a.update(fromA.id) { $0.micUID = "mic" }
        XCTAssertEqual(names(), ["My room", "A", "B"])
        XCTAssertEqual(open().room(fromA.id)?.micUID, "mic")
    }

    func testBothCopiesChangesToOneRoomStay() throws {
        var a = open()
        var b = open()
        let id = a.rooms[0].id
        a.update(id) { $0.sessionIDs.insert("first", at: 0) }
        b.update(id) { $0.sessionIDs.insert("second", at: 0) }
        XCTAssertEqual(open().room(id)?.sessionIDs, ["second", "first"])
    }

    func testARoomWeLeftAloneFollowsTheOtherCopy() throws {
        var a = open()
        let id = a.add(name: "Gone there").id
        var b = open()
        b.countdownLength = 5
        a.delete(id)
        XCTAssertEqual(a.countdownLength, 5)
        b.update(b.rooms[0].id) { $0.name = "Mine" }
        XCTAssertEqual(names(), ["Mine"])
        XCTAssertNil(b.room(id))
        XCTAssertEqual(open().deleted.map(\.room.name), ["Gone there"])
    }

    func testARoomWeChangeWinsOverTheOtherCopysDelete() throws {
        var a = open()
        let id = a.add(name: "Class").id
        var b = open()
        a.delete(id)
        b.update(id) { $0.sessionIDs = ["take"] }
        XCTAssertEqual(open().room(id)?.sessionIDs, ["take"])
        XCTAssertEqual(open().deleted, [])
    }

    func testADeletedRoomStaysDeletedAndARestoredOneStaysBack() throws {
        var a = open()
        let gone = a.add(name: "Gone").id
        var b = open()
        a.delete(gone)
        b.add(name: "B")
        XCTAssertEqual(names(), ["My room", "B"])
        XCTAssertEqual(open().deleted.map(\.room.id), [gone])
        XCTAssertNil(b.room(gone))

        b.restore(gone)
        a.add(name: "A")
        XCTAssertEqual(Set(names()), ["My room", "Gone", "B", "A"])
        XCTAssertEqual(open().deleted, [])
    }

    // MARK: A save that fails

    /// A visit to the first room, in a copy of the app, with a second room beside it.
    @MainActor private func visiting() -> (visit: RoomVisit, engine: FakeRoom, id: UUID) {
        var first = open()
        first.add(name: "Studio")
        let engine = FakeRoom()
        let visit = RoomVisit(engine: engine, library: open())
        // An ordinary room: your own is never deleted.
        let studio = visit.library.rooms.first { !$0.isPersonal }!
        let id = studio.id
        XCTAssertTrue(visit.open(id))
        XCTAssertTrue(visit.start(studio))
        engine.up()
        return (visit, engine, id)
    }

    @MainActor func testARoomOpenHereStaysWhenTheOtherCopyDeletesItAndTheCloseFinishes() {
        let (visit, engine, id) = visiting()
        var other = open()
        other.delete(id)
        visit.library.keep(id) { _ in }
        XCTAssertNotNil(visit.library.room(id), "after keep")
        visit.library.countdownLength = 5
        XCTAssertNotNil(visit.library.room(id), "after the countdown")
        XCTAssertFalse(visit.library.deleted.contains { $0.room.id == id })
        visit.leave()
        XCTAssertEqual(engine.asked.last, "close")
    }

    @MainActor func testADeleteFromElsewhereHoldsOnceTheRoomIsLeft() {
        let (visit, _, id) = visiting()
        visit.library.keep(id) { _ in }   // it has its setup, so the next one changes nothing
        var other = open()
        other.delete(id)
        visit.library.keep(id) { _ in }   // read, and nothing written back
        XCTAssertNotNil(visit.library.room(id))
        visit.leave()
        XCTAssertNil(visit.library.room(id))
        XCTAssertTrue(visit.library.deleted.contains { $0.room.id == id }, "still in Recently deleted")
        XCTAssertNil(open().room(id))
    }

    @MainActor func testARoomDeletedElsewhereAfterLeavingGoes() {
        let (visit, _, id) = visiting()
        visit.leave()
        var other = open()
        other.delete(id)
        visit.library.countdownLength = 5
        XCTAssertNil(visit.library.room(id))
        XCTAssertNil(open().room(id))
    }

    func testAFailedSaveIsSaidOncePerRunOfFailures() throws {
        var library = open()
        var said = 0
        library.saveFailed = { said += 1 }
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        library.add(name: "A")
        library.add(name: "B")
        XCTAssertEqual(said, 1)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        library.add(name: "C")
        XCTAssertEqual(names(), ["My room", "A", "B", "C"])
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        library.add(name: "D")
        XCTAssertEqual(said, 2)
    }
}
