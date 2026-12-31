//
//  RoomsImportTests.swift
//  GreenroomTests
//
//  Greenroom Rooms' data coming into Greenroom (App/Migration/RoomsImport.swift), on made-up data in temporary
//  folders and UUID-named defaults suites.
//
import XCTest

final class RoomsImportTests: XCTestCase {
    private var box: URL!
    private var from: URL { box.appendingPathComponent("Support/Greenroom Rooms") }
    private var to: URL { box.appendingPathComponent("Support/Greenroom") }
    private var recordings: URL { box.appendingPathComponent("Documents/Greenroom Rooms") }
    private var defaults: UserDefaults!
    private var suite = ""

    private let a = "11111111-1111-4111-8111-111111111111", b = "22222222-2222-4222-8222-222222222222"
    private let gone = "33333333-3333-4333-8333-333333333333"

    override func setUpWithError() throws {
        box = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: box, withIntermediateDirectories: true)
        suite = UUID().uuidString
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDownWithError() throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: box)
    }

    private func write(_ text: String, _ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

    /// Every file under `folder`, by path, with its contents.
    private func tree(_ folder: URL) -> [String: Data] {
        var files: [String: Data] = [:]
        let walk = FileManager.default.enumerator(atPath: folder.path)
        while let path = walk?.nextObject() as? String {
            if let data = try? Data(contentsOf: folder.appendingPathComponent(path)) { files[path] = data }
        }
        return files
    }

    private func room(_ id: String, _ name: String, _ more: String = "") -> String { #"{"id":"\#(id)","name":"\#(name)"\#(more)}"# }

    private let link = #"{"meeting":"1"}"#

    private let carried: [String] = [
        "PastQuestions/x.json", "RoomPictures/r/one.png", "RoomCovers/c.png", "CameraBackground/bg.png",
        "OwnSlides/deck/1.png", "rooms-personal.txt", "rooms-doubles.txt", "rooms.kept-2026-12-01-000000.json",
    ]
    private let left: [String] = [
        "rooms-web.json", "rooms-web.backup.json", "library-a.json", "library-a.jsonl", "pending-a.json",
        "auto-uploads.json", "pending-renders/a.json", "Jobs/recent.json", "Photos/a.jpg", "browser-history.json",
        "wifi-camera.p12",
    ]

    private func makeRooms() throws {
        for path in carried + left { try write("rooms " + path, from.appendingPathComponent(path)) }
        try write("""
            {"version":1,"countdownLength":5,"rooms":[\(room(a, "Physics", #","simpleLink":{"name":"x"},"guestLink":\#(link)"#)),\(room(b, "Staff"))],
             "deleted":[{"room":\(room(gone, "Old")),"at":700000000}]}
            """, from.appendingPathComponent("rooms.json"))
        try write(#"[{"folderPath":"/r/1","title":"theirs"},{"folderPath":"/r/2","title":"new"}]"#, from.appendingPathComponent("Sharing/shares.json"))
        try FileManager.default.createDirectory(at: recordings, withIntermediateDirectories: true)
    }

    private var domain: [String: Any] {
        ["rooms.shortcuts": "s", "rooms.shortcuts.overOtherApps": true, "rooms.audienceShow.\(a)": "show",
         "rooms.screens.\(a)": "screens", "rooms.audienceDisplay.\(a)": "d", "rooms.chatWindow.places": "p",
         "rooms.sharingBar.places": "p", "rooms.myScreen.places": "p", "rooms.describe.assistant": "claude",
         "rooms.recordingsFolder": "/Volumes/x/Takes", "rooms.earlierRecordingsFolders": ["/old"],
         "roomsWatchReactions": false, "greenScreen.cam": [0.1, 0.2, 0.3],
         // Never carried.
         "rooms.oneLink": true, "rooms.firstSetup": Data(), "rooms.newInterface": false, "rooms.leftoverAlive": 1,
         "rooms.settingsToRestore": "x", "pendingSessionCloses": ["x"], "stageRoomCode": "1", "stageHostKey": "k",
         "secret_zoomSDKClientSecret": "no", "youtubeChannelID": "c"]
    }

    private func importer(domain: [String: Any]? = nil, running: Bool = false) -> RoomsImport {
        RoomsImport(from: from, to: to, roomsRecordings: recordings, roomsDomain: domain ?? self.domain,
                    defaults: defaults, roomsRunning: { running })
    }

    private func rooms() throws -> (ids: [String], names: [String], file: [String: Any]) {
        let data = try Data(contentsOf: to.appendingPathComponent("rooms.json"))
        let file = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let list = try XCTUnwrap(file["rooms"] as? [[String: Any]])
        return (list.compactMap { $0["id"] as? String }, list.compactMap { $0["name"] as? String }, file)
    }

    func testFromNothingNothingIsWritten() {
        XCTAssertEqual(importer(domain: [:]).run(), .nothing)
        XCTAssertFalse(FileManager.default.fileExists(atPath: to.path))
        XCTAssertNil(defaults.persistentDomain(forName: suite))
    }

    func testEverythingListedArrivesAndRoomsIsLeftAsItWas() throws {
        try makeRooms()
        let before = tree(from)
        XCTAssertEqual(importer().run(), .done)
        XCTAssertEqual(tree(from), before, "the source is byte for byte unchanged")
        for path in carried { XCTAssertEqual(read(to.appendingPathComponent(path)), "rooms " + path, path) }
        for path in left { XCTAssertFalse(FileManager.default.fileExists(atPath: to.appendingPathComponent(path).path), path) }
        XCTAssertFalse(tree(to).keys.contains { $0.contains(".import-") })
        let got = try rooms()
        XCTAssertEqual(got.ids, [a, b])
        XCTAssertNil((got.file["rooms"] as? [[String: Any]])?.first?["simpleLink"], "a test-server address")
        XCTAssertNotNil((got.file["rooms"] as? [[String: Any]])?.first?["guestLink"])
        XCTAssertEqual((got.file["deleted"] as? [Any])?.count, 1)
        XCTAssertEqual(got.file["countdownLength"] as? Int, 5)
        for key in domain.keys {
            XCTAssertEqual(defaults.object(forKey: key) != nil, RoomsImport.carries(key), key)
        }
        XCTAssertEqual(defaults.string(forKey: "rooms.recordingsFolder"), "/Volumes/x/Takes")
        XCTAssertEqual(defaults.stringArray(forKey: "rooms.earlierRecordingsFolders"), ["/old", recordings.path])
        XCTAssertTrue(defaults.bool(forKey: RoomsImport.doneKey))
        XCTAssertEqual(importer().run(), .alreadyDone)
    }

    func testWhereBothHaveAValueGreenroomsWins() throws {
        try makeRooms()
        try write(#"{"version":1,"countdownLength":10,"rooms":[\#(room(a, "Mine"))],"deleted":[{"room":\#(room(b, "Gone here")),"at":700000000}]}"#,
                  to.appendingPathComponent("rooms.json"))
        try write(#"[{"folderPath":"/r/1","title":"mine"}]"#, to.appendingPathComponent("Sharing/shares.json"))
        try write("mine", to.appendingPathComponent("RoomCovers/c.png"))
        try write("mine", to.appendingPathComponent("rooms-personal.txt"))
        defaults.set("mine", forKey: "rooms.shortcuts")
        defaults.set("/mine", forKey: "rooms.recordingsFolder")
        XCTAssertEqual(importer().run(), .done)
        let got = try rooms()
        XCTAssertEqual(got.names, ["Mine"], "the room by that id is Greenroom's, and one deleted here stays deleted")
        XCTAssertEqual(got.file["countdownLength"] as? Int, 10)
        XCTAssertEqual(read(to.appendingPathComponent("RoomCovers/c.png")), "mine")
        XCTAssertEqual(read(to.appendingPathComponent("rooms-personal.txt")), "mine")
        let shares = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: to.appendingPathComponent("Sharing/shares.json"))) as? [[String: Any]])
        XCTAssertEqual(shares.compactMap { $0["title"] as? String }, ["mine", "new"])
        XCTAssertEqual(defaults.string(forKey: "rooms.shortcuts"), "mine")
        XCTAssertEqual(defaults.string(forKey: "rooms.recordingsFolder"), "/mine")
        XCTAssertEqual(defaults.stringArray(forKey: "rooms.earlierRecordingsFolders"), ["/old", "/Volumes/x/Takes", recordings.path],
                       "both of Rooms' folders are still listed")
    }

    func testAFirstRoomAlreadyThereDoesNotKeepRoomsOut() throws {
        try makeRooms()
        try write(#"{"version":1,"rooms":[\#(room("44444444-4444-4444-8444-444444444444", "Sam's room"))]}"#,
                  to.appendingPathComponent("rooms.json"))
        XCTAssertEqual(importer().run(), .done)
        XCTAssertEqual(try rooms().names, ["Sam's room", "Physics", "Staff"])
    }

    func testCutShortAtAnyFileThereIsNoHalfFileNorMarkerAndTheNextRunFinishes() throws {
        try makeRooms()
        struct Cut: Error {}
        let copied = carried.count + 1   // and shares.json
        for failing in 0..<copied {
            try? FileManager.default.removeItem(at: to)
            defaults.removeObject(forKey: RoomsImport.doneKey)
            var count = 0
            var cut = importer()
            cut.copy = { source, destination in
                defer { count += 1 }
                if count == failing {
                    try Data("half".utf8).write(to: destination)
                    throw Cut()
                }
                try FileManager.default.copyItem(at: source, to: destination)
            }
            XCTAssertEqual(cut.run(), .incomplete, "\(failing)")
            XCTAssertFalse(defaults.bool(forKey: RoomsImport.doneKey), "\(failing)")
            XCTAssertFalse(tree(to).contains { $0.key.contains(".import-") || $0.value == Data("half".utf8) }, "\(failing)")
            XCTAssertEqual(importer().run(), .done, "\(failing)")
            for path in carried { XCTAssertEqual(read(to.appendingPathComponent(path)), "rooms " + path, path) }
            XCTAssertEqual(try rooms().ids, [a, b])
        }
        let after = tree(to)
        XCTAssertEqual(importer().run(), .alreadyDone)
        XCTAssertEqual(tree(to), after)
    }

    func testADamagedListHereIsLeftAloneAndTriedAgain() throws {
        try makeRooms()
        try write("{", to.appendingPathComponent("rooms.json"))
        XCTAssertEqual(importer().run(), .incomplete)
        XCTAssertEqual(read(to.appendingPathComponent("rooms.json")), "{")
        XCTAssertFalse(defaults.bool(forKey: RoomsImport.doneKey))
    }

    func testNothingIsCopiedWhileRoomsRuns() throws {
        try makeRooms()
        XCTAssertEqual(importer(running: true).run(), .postponed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: to.path))
        XCTAssertNil(defaults.persistentDomain(forName: suite))
    }

    /// What 1.19.1 leaves: its preferences, no rooms. Nothing is changed, and the first rooms list is one room on
    /// the Mac's own camera and microphone, with Documents still listed for its recordings.
    func testSomebodyFromTheOldGreenroom() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/settings/user-defaults-v1.plist")
        let old = try XCTUnwrap(PropertyListSerialization.propertyList(from: Data(contentsOf: fixture), format: nil) as? [String: Any])
        defaults.setPersistentDomain(old, forName: suite)
        let before = NSDictionary(dictionary: old)
        XCTAssertEqual(importer(domain: [:]).run(), .nothing)
        XCTAssertEqual(NSDictionary(dictionary: defaults.persistentDomain(forName: suite) ?? [:]), before)
        let list = RoomLibrary(folder: to, firstName: "Sam\u{2019}s room")
        XCTAssertEqual(list.rooms.map(\.name), ["Sam\u{2019}s room"])
        XCTAssertNil(list.rooms.first?.cameraUID, "the Settings camera")
        XCTAssertNil(list.rooms.first?.micUID, "and the Settings microphone")
        XCTAssertTrue(SessionFolders.roots(rooms: true, defaults: defaults).contains(AppIdentity.defaultRecordingsFolder))
    }
}
