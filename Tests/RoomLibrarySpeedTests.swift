//
//  RoomLibrarySpeedTests.swift
//  GreenroomTests
//
//  The recordings list at 500, pictures, Find, the Watch page's facts, deleted rooms and the recordings folder.
//  Everything is made up in a temporary folder.
//

import AppKit
import XCTest

@MainActor final class RoomLibrarySpeedTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("room-library-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    @discardableResult
    private func recording(_ folder: String, _ name: String = "a.mov", in base: URL? = nil) throws -> URL {
        let home = (base ?? root).appendingPathComponent(folder, isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        let file = home.appendingPathComponent(name)
        try Data("x".utf8).write(to: file)
        return file
    }

    private let isRecording: (URL) -> Bool = { $0.pathExtension == "mov" }

    // MARK: The scan and the rows

    func testTheScanFindsRecordingsMarksAndOwedLinksAndSharedOnes() throws {
        let one = try recording("Hall - 2026-12-24 10-00")
        try recording("Shared/From Maya")
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Empty"), withIntermediateDirectories: true)
        let mark = RoomSender.owedMark(of: one)
        try FileManager.default.createDirectory(at: mark.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: mark)
        let folders = RoomSessionsScan.folders(in: [root])
        let found = RoomSessionsScan.scan(folders, isRecording: isRecording)
        XCTAssertEqual(Set(found.files.map(\.folderName)), ["Hall - 2026-12-24 10-00", "From Maya"])
        XCTAssertEqual(found.owed.map(\.lastPathComponent), ["a.mov"])
        XCTAssertEqual(RoomSessionsScan.owing(folders).map(\.lastPathComponent), ["Hall - 2026-12-24 10-00"])
    }

    func testRowsForFiveHundredRecordingsAreQuickAndInOrder() {
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        let files = (0..<500).map { i in
            RoomRecordingFile(file: URL(fileURLWithPath: "/nowhere/Room \(i)/a.mov"),
                              date: start.addingTimeInterval(Double(i) * 50_000), bytes: 1)
        }
        var rooms = (0..<7).map { SavedRoom(name: "Room \($0)") }
        for (i, file) in files.enumerated() { rooms[i % 7].sessionIDs.append(file.folderName) }
        let began = Date()
        let rows = RoomSessions.rows(files, rooms: rooms, facts: RoomRecordingFacts())
        let seconds = Date().timeIntervalSince(began)
        print("rows for 500: \(Int(seconds * 1000)) ms")
        XCTAssertEqual(rows.first?.id, files.last?.id)
        XCTAssertEqual(rows.last?.roomName, "Room 0")
        XCTAssertLessThan(seconds, 0.5)
    }

    // MARK: Pictures

    func testNoMoreThanThreePicturesAreMadeAtOnce() async {
        let count = Counter()
        let shelf = SessionThumbnails(look: { url, _ in
            await count.enter()
            try? await Task.sleep(nanoseconds: 20_000_000)
            await count.leave()
            return .made(signature: url.path, image: NSImage(size: NSSize(width: 1, height: 1)), duration: 1)
        })
        for i in 0..<20 { _ = shelf.image(for: URL(fileURLWithPath: "/nowhere/\(i).mov")) }
        await until { shelf.images.count == 20 }
        let most = await count.most
        XCTAssertEqual(most, 3)
        shelf.letGo()
        XCTAssertTrue(shelf.images.isEmpty)
    }

    func testAFileStillBeingWrittenGetsNoPictureUntilItIsDone() async {
        let count = Counter()
        let shelf = SessionThumbnails(retry: 0.05, look: { url, _ in
            await count.enter()
            await count.leave()
            if await count.total < 3 { return .writing }
            return .made(signature: "done", image: NSImage(size: NSSize(width: 1, height: 1)), duration: 4)
        })
        let file = URL(fileURLWithPath: "/nowhere/growing.mov")
        XCTAssertNil(shelf.image(for: file))
        await until { shelf.durations[file] == 4 }
        let total = await count.total
        XCTAssertEqual(total, 3)
    }

    func testARealFileBeingRecordedIntoIsNotDecoded() async throws {
        let file = try recording("Now")
        XCTAssertTrue(TakeMarkerStore.write(TakeMarker(file: "a.mov", startedAt: Date(),
                                                       pid: ProcessInfo.processInfo.processIdentifier),
                                            in: file.deletingLastPathComponent()))
        let shelf = SessionThumbnails(retry: 60)
        _ = shelf.image(for: file)
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertNil(shelf.durations[file])
    }

    private func until(_ done: () -> Bool) async {
        for _ in 0..<300 where !done() { try? await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertTrue(done())
    }

    private actor Counter {
        private(set) var now = 0, most = 0, total = 0
        func enter() { now += 1; total += 1; most = max(most, now) }
        func leave() { now -= 1 }
    }

    // MARK: Find and the Watch page's words

    func testFindLooksAtNameRoomAndPeople() {
        let row = RoomRecording(id: "1", name: "Town hall", when: "Today", roomName: "Monday class", people: ["You", "Maya"])
        XCTAssertTrue(RoomFindRules.matches(row, ""))
        XCTAssertTrue(RoomFindRules.matches(row, "maya town"))
        XCTAssertTrue(RoomFindRules.matches(row, "monday"))
        XCTAssertFalse(RoomFindRules.matches(row, "maya podcast"))
    }

    func testWhoWasThereAndTheQuestions() throws {
        let file = try recording("Talk")
        let voices = VoiceStore.folder(for: file)
        try FileManager.default.createDirectory(at: voices, withIntermediateDirectories: true)
        for name in ["Asha (you).m4a", "Maya.m4a"] { try Data().write(to: voices.appendingPathComponent(name)) }
        XCTAssertTrue(VoiceStore.save([
            VoiceEntry(name: "Asha", userID: 1, file: "Asha (you).m4a", firstHeardMs: 0, secondsHeard: 3),
            VoiceEntry(name: "Maya", userID: 2, file: "Maya.m4a", firstHeardMs: 0, secondsHeard: 3),
        ], in: voices))
        QuestionLogStore.append(QuestionLogEvent(t: 12, at: "", event: .asked, id: "q", text: "Why?"), for: file)
        QuestionLogStore.append(QuestionLogEvent(t: 30, at: "", event: .shown, id: "q"), for: file)
        let story = RoomSessionsScan.story(of: file)
        XCTAssertEqual(story.people, ["You", "Maya"])
        XCTAssertEqual(story.questions, [.init(seconds: 30, words: "Why?")])
        XCTAssertEqual(RoomSessionsScan.words(people: story.people, questions: story.questions.count),
                       "You and Maya. 1 question.")
        XCTAssertEqual(RoomSessionsScan.words(people: [], questions: 0), "")
    }

    // MARK: Deleted rooms

    func testADeletedRoomCanComeBackForThirtyDays() {
        var library = RoomLibrary(folder: root, firstName: "My room")
        let room = library.add(name: "Monday class")
        library.update(room.id) { $0.sessionIDs = ["Monday class - 2026-12-24 10-00"] }
        library.delete(room.id)
        XCTAssertEqual(library.deleted.map(\.room.name), ["Monday class"])
        var reread = RoomLibrary(folder: root, firstName: "My room")
        XCTAssertEqual(reread.deleted.map(\.room.id), [room.id])
        reread.restore(room.id)
        XCTAssertEqual(reread.room(room.id)?.sessionIDs, ["Monday class - 2026-12-24 10-00"])
        XCTAssertTrue(reread.deleted.isEmpty)
        reread.delete(room.id, at: Date(timeIntervalSinceNow: -31 * 24 * 60 * 60))
        reread.restore(room.id)
        XCTAssertNil(reread.room(room.id))
        XCTAssertTrue(RoomLibrary(folder: root, firstName: "My room").deleted.isEmpty)
    }

    // MARK: The recordings folder

    func testTheFolderUsedBeforeIsStillListedAndOneThatCannotBeWrittenIsRefused() throws {
        let suite = "RoomLibrarySpeedTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = root.appendingPathComponent("first"), second = root.appendingPathComponent("second")
        for folder in [first, second] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        XCTAssertNil(RoomsFolderRules.refusal(first, isRecording: false))
        XCTAssertEqual(RoomsFolderRules.refusal(first, isRecording: true), RoomsFolderRules.busy)
        XCTAssertEqual(RoomsFolderRules.refusal(root.appendingPathComponent("gone"), isRecording: false),
                       RoomsFolderRules.cannotWrite)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: second.path)
        XCTAssertEqual(RoomsFolderRules.refusal(second, isRecording: false), RoomsFolderRules.cannotWrite)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: second.path)

        RoomsFolderRules.use(first, defaults: defaults)
        RoomsFolderRules.use(second, defaults: defaults)
        XCTAssertEqual(AppIdentity.allRecordingsFolders(defaults).map(\.lastPathComponent),
                       ["second", "first", "Greenroom Rooms"])
        XCTAssertEqual(RoomsFolderRules.title(AppIdentity.recordingsFolder(defaults)), "Saved in second")
        RoomsFolderRules.use(AppIdentity.defaultRecordingsFolder, defaults: defaults)
        XCTAssertNil(defaults.string(forKey: AppIdentity.recordingsFolderKey))
        XCTAssertEqual(AppIdentity.allRecordingsFolders(defaults).map(\.lastPathComponent),
                       ["Greenroom Rooms", "second", "first"])
    }

    // MARK: A remembered screen

    func testRoomSettingsCanChangeWhatARememberedScreenIsFor() {
        var screens = RoomScreens()
        let tv = ScreenIdentity(uuid: "tv", name: "Projector")
        screens.handle(.open([ScreenAnswer(identity: tv, use: .audience)]))
        screens.handle(.show("tv", .mine([.chat], own: nil)))
        XCTAssertEqual(screens.answers.map(\.use), [.people])
    }

    // MARK: A room is its setup

    func testAnOldRoomsChoicesAreReadOnceIntoItsSetup() throws {
        let suite = "RoomLibrarySpeedTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var library = RoomLibrary(folder: root, firstName: "My room")
        let id = try XCTUnwrap(library.rooms.first?.id)
        var show = RoomAudienceShow()
        show.wanted = [.sharedScreen, .chat]
        defaults.set(try JSONEncoder().encode(show), forKey: "rooms.audienceShow.\(id.uuidString)")
        let tv = ScreenAnswer(identity: ScreenIdentity(uuid: "tv", name: "LG TV"), use: .people, pieces: [.chat])
        defaults.set(try JSONEncoder().encode([tv]), forKey: "rooms.screens.\(id.uuidString)")
        defaults.set(true, forKey: "rooms.alwaysIncludeMe")

        library.adoptSetups { RoomSetup.read($0, from: defaults) }
        let setup = try XCTUnwrap(library.room(id)?.setup)
        XCTAssertEqual(setup.audience, show)
        var kept = tv
        kept.role = "mine"
        XCTAssertEqual(setup.screens, [kept])
        XCTAssertEqual(setup.uses, RoomScreenUses(audience: false, second: true, pieces: [.chat]))
        XCTAssertTrue(setup.alwaysIncludeMe)

        // Read once: a later start does not bring the old keys back over a change.
        library.keep(id) { $0.alwaysIncludeMe = false }
        var again = RoomLibrary(folder: root, firstName: "My room")
        again.adoptSetups { RoomSetup.read($0, from: defaults) }
        XCTAssertEqual(again.room(id)?.setup?.alwaysIncludeMe, false)
    }

    func testARoomThatWasNeverToldStaysUntold() throws {
        let suite = "RoomLibrarySpeedTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let id = UUID()
        XCTAssertNil(RoomSetup.read(id, from: defaults).uses)
        let notNow = ScreenAnswer(identity: ScreenIdentity(uuid: "tv"), use: .nothing)
        defaults.set(try JSONEncoder().encode([notNow]), forKey: "rooms.screens.\(id.uuidString)")
        XCTAssertNil(RoomSetup.read(id, from: defaults).uses)
        defaults.removeObject(forKey: "rooms.screens.\(id.uuidString)")
        defaults.set("tv", forKey: "rooms.audienceDisplay.\(id.uuidString)")
        XCTAssertEqual(RoomSetup.read(id, from: defaults).uses?.audience, true)
    }

    func testTheSetupComesBackAfterAQuitAndGoesWithACopy() throws {
        var library = RoomLibrary(folder: root, firstName: "My room")
        let id = try XCTUnwrap(library.rooms.first?.id)
        var setup = RoomSetup()
        setup.uses = RoomScreenUses(audience: true, second: true, pieces: [.recording])
        setup.audience.wanted = [.people, .questions]
        setup.screens = [ScreenAnswer(identity: ScreenIdentity(uuid: "tv"), use: .audience)]
        setup.separateRecording = true
        setup.recordingLayout = .sideBySide
        setup.alwaysIncludeMe = true
        library.keep(id) { $0 = setup }
        var reread = RoomLibrary(folder: root, firstName: "My room")
        XCTAssertEqual(reread.room(id)?.setup, setup)
        let copy = try XCTUnwrap(reread.duplicate(id))
        XCTAssertEqual(reread.room(copy.id)?.setup, setup)
    }

    func testADamagedSetupGivesTheDefaultsAndKeepsTheRoom() throws {
        func room(_ setup: String) throws -> SavedRoom {
            var object = try XCTUnwrap(JSONSerialization.jsonObject(
                with: JSONEncoder().encode(SavedRoom(name: "Design review"))) as? [String: Any])
            object["setup"] = try JSONSerialization.jsonObject(with: Data(setup.utf8), options: .fragmentsAllowed)
            return try JSONDecoder().decode(SavedRoom.self, from: JSONSerialization.data(withJSONObject: object))
        }
        XCTAssertEqual(try room("\"broken\"").setup, RoomSetup())
        let part = try room(#"{"uses":7,"alwaysIncludeMe":true,"recordingLayout":"spiral"}"#)
        XCTAssertNil(part.setup?.uses)
        XCTAssertEqual(part.setup?.alwaysIncludeMe, true)
        XCTAssertEqual(part.setup?.recordingLayout, .auto)
        XCTAssertEqual(part.name, "Design review")
    }

    func testTheCardAfterStopOffersOnlyWhatWorks() {
        func works(_ problem: RoomWatchProblem?) -> [Bool] {
            let card = RoomShownRules.savedCard(problem, canEdit: true)
            return [card.watch, card.edit, card.send, card.finder]
        }
        XCTAssertEqual(works(nil), [true, true, true, false])
        XCTAssertEqual(works(.saving), [false, false, false, false])
        XCTAssertEqual(works(.damaged), [false, false, false, true])
        XCTAssertEqual(works(.missing), [false, false, false, false])
        XCTAssertFalse(RoomShownRules.savedCard(nil, canEdit: false).edit, "no editor, no Edit")
    }

    func testOnePersonsLayoutIsForTheVisitOnly() {
        XCTAssertEqual(RoomRecordingMode.person(7).kept, "auto")
        XCTAssertEqual(RoomRecordingMode(kept: RoomRecordingMode.justMe.kept), .justMe)
    }
}
