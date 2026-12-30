import XCTest

/// Sessions with no full video (clips, notes, chat, a transcript), on made-up folders in a temporary directory.
@MainActor final class RoomHeldSessionTests: XCTestCase {

    private var root: URL!
    private let isRecording: @Sendable (URL) -> Bool = { ["mp4", "mov", "m4v", "mkv"].contains($0.pathExtension)
        && !$0.lastPathComponent.hasPrefix("Clip ") && !$0.lastPathComponent.hasPrefix("Replay ") }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("room-held-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    @discardableResult
    private func folder(_ name: String, _ files: [String: String] = [:]) throws -> URL {
        let folder = root.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (file, text) in files {
            let url = folder.appendingPathComponent(file)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        return folder
    }

    private func scan(busy: Set<String> = []) -> RoomRecordingsScan {
        RoomSessionsScan.scan(RoomSessionsScan.folders(in: [root]), roots: [root], busy: busy, isRecording: isRecording)
    }

    private func holds() -> [String: String] {
        Dictionary(uniqueKeysWithValues: scan().held.map { ($0.folderName, $0.holds) })
    }

    func testEachKindOfSessionSaysWhatItHolds() throws {
        try folder("Clips", ["Clip 10-00-00 (2 min).mp4": "x", "Replay 1.mov": "x"])
        try folder("Old clips", ["clips/Clip 1.mp4": "x"])
        try folder("Talk", ["notes.jsonl": "{\"a\":1}", "chat.jsonl": "{\"a\":1}"])
        try folder("Words", ["transcript.txt": "hello there"])
        try folder("Report", ["analysis.json": "{\"a\":1}", "Take.chat.json": "[{}]"])
        try folder("Links", ["session.json": #"{"uploads":[],"links":[{"url":"https://example.com","label":"A","action":"opened","at":0}]}"#])
        try folder("All", ["Clip 1.mp4": "x", "Clip 2.mp4": "x", "notes.jsonl": "abc", "Take.chat.txt": "abc"])
        XCTAssertEqual(holds()["Clips"], "2 clips")
        XCTAssertEqual(holds()["Old clips"], "1 clip")
        XCTAssertEqual(holds()["Talk"], "Notes and chat")
        XCTAssertEqual(holds()["Words"], "Transcript")
        XCTAssertEqual(holds()["Report"], "Chat and report")
        XCTAssertEqual(holds()["All"], "2 clips, notes and chat")
        XCTAssertTrue(scan().files.isEmpty)
    }

    func testEmptyFoldersAndTheAppsOwnSmallFilesStayHidden() throws {
        try folder("Empty")
        try folder("Small", ["session.json": #"{"title":"Hall","kind":"recording","uploads":[],"links":[]}"#,
                             "take-in-progress.json": "{}", "library.outbox.jsonl": "{}", "a.events.json": "{}",
                             "notes.jsonl": "", "Take.chat.json": "[]", ".DS_Store": "abcdef"])
        try folder("Other", ["holiday.jpg": "abcdef"])
        XCTAssertEqual(scan().held, [])
    }

    func testAFolderBeingRecordedSavedOrDownloadedIsNotListed() throws {
        let live = try folder("Live", ["chat.jsonl": "{\"a\":1}"])
        XCTAssertTrue(TakeMarkerStore.write(TakeMarker(file: "a.mp4", startedAt: Date(), pid: getpid()), in: live))
        let saving = try folder("Saving", ["Clip 1.mp4": "x"])
        try folder("Coming", ["notes.jsonl": "abc", "a.mp4.part": "x"])
        XCTAssertEqual(scan(busy: [saving.standardizedFileURL.path]).held, [])
    }

    func testRecordingsAreAsBeforeAndM4vAndMkvAreRecordings() throws {
        try folder("Video", ["a.m4v": "x", "notes.jsonl": "abc", "Clip 1.mp4": "x"])
        try folder("Obs", ["a.mkv": "x"])
        let found = scan()
        XCTAssertEqual(Set(found.files.map(\.file.lastPathComponent)), ["a.m4v", "a.mkv"])
        XCTAssertEqual(found.held, [])
        let mkv = try XCTUnwrap(found.files.first { $0.file.pathExtension == "mkv" })
        XCTAssertEqual(RoomRecordingPlaces.problem(of: mkv.file, saving: false, bytes: mkv.bytes, seconds: nil), .otherPlayer)
        let m4v = try XCTUnwrap(found.files.first { $0.file.pathExtension == "m4v" })
        XCTAssertNil(RoomRecordingPlaces.problem(of: m4v.file, saving: false, bytes: m4v.bytes, seconds: nil))
        XCTAssertEqual(RoomShownRules.recordingOffers(.otherPlayer, canEdit: true, hasLink: true, canDelete: true),
                       [.finder, .delete])
        XCTAssertTrue(RoomRecordingFolder.holdsRecording(m4v.folder))
    }

    func testARowOffersOnlyWhatItCanDo() throws {
        try folder("Hall - 2026-12-20 10-00", ["notes.jsonl": "abc"])
        try folder("Cut", ["Clip 1.mp4": "x"])
        try folder("Mkv clips", ["Clip 1.mkv": "x"])
        let rows = RoomSessions.rows([], cloud: [], held: scan().held, rooms: [], facts: .init())
        let notes = try XCTUnwrap(rows.first { $0.holds == "Notes" })
        XCTAssertEqual(notes.name, "Hall")
        XCTAssertFalse(notes.watchable)
        XCTAssertEqual(notes.length, "")
        XCTAssertFalse(notes.when.isEmpty)
        XCTAssertEqual(rows.first { $0.name == "Cut" }?.watchable, true)
        XCTAssertEqual(rows.first { $0.name == "Mkv clips" }?.watchable, false)
        XCTAssertEqual(RoomShownRules.heldMenu(canDelete: true), [.finder, .delete])
    }

    func testLooseVideosAreOneRowThatNeverDeletesTheRecordingsFolder() throws {
        try Data("x".utf8).write(to: root.appendingPathComponent("old.mp4"))
        try folder("clips", ["Clip 1.mp4": "x"])
        let held = try XCTUnwrap(scan().held.first)
        XCTAssertEqual(scan().held.count, 1)
        XCTAssertEqual(held.holds, "1 video and 1 clip")
        XCTAssertTrue(held.loose)
        XCTAssertNotNil(RoomHeld.row(held, rooms: []).deleteBlocked)
        XCTAssertEqual(RoomHeld.clipRows(held).map(\.heading), ["old", "Clip 1"])
    }

    func testASessionTheCloudListsIsOneRow() throws {
        try folder("Hall", ["notes.jsonl": "abc"])
        let held = scan().held
        var cloud = AccountRules.Row(id: "s1", title: "Hall", started: Date(), ownerName: "", mine: true, youtubeID: "")
        cloud.cloud = CloudInfo(key: CarrierRules.packageKey(folderName: "Hall"), folderID: "", ready: true, size: 1,
                                lengthSeconds: nil, updated: nil, versions: 1)
        XCTAssertEqual(RoomHeld.shown(held, besides: [cloud]), [])
        XCTAssertEqual(RoomHeld.shown(held, besides: []), held)
    }

    // MARK: Delete

    private final class Door: RoomDeleteDoor {
        var use = RoomFolderUse()
        var gone: [URL] = []
        func use(of folder: URL) -> RoomFolderUse { use }
        let clipFiles: @Sendable (URL) -> [URL] = { _ in [] }
        func hasCloudCopy(_ folder: String) -> Bool { false }
        func trash(folder: URL) { gone.append(folder); try? FileManager.default.removeItem(at: folder) }
        func trash(files: [URL]) { gone += files }
    }

    func testDeleteAsksThenTakesTheFolderAndARecordingThatArrivedStopsIt() async throws {
        let going = try folder("Notes", ["notes.jsonl": "abc"])
        let kept = try folder("Late", ["notes.jsonl": "abc"])
        let list = RoomRecordingList(roots: { [root = root!] in [root] }, isRecording: isRecording)
        list.refresh()
        for _ in 0..<2000 where list.isReading { try await Task.sleep(nanoseconds: 500_000) }
        let door = Door()
        let service = RoomSendStandIn()
        let deleter = RoomRecordingDeleter(list: list, sender: RoomSender { service }, door: door)
        var asked: [RoomDeleteQuestion] = []
        var answer: (() -> Void)?
        deleter.page = .init(ask: { asked.append($0); answer = $1 })
        let id = try XCTUnwrap(list.held.first { $0.folderName == "Notes" }?.id)
        deleter.ask(id)
        XCTAssertEqual(asked.last?.title, "Delete this folder?")
        XCTAssertEqual(door.gone, [], "nothing until yes")
        answer?()
        XCTAssertEqual(door.gone.map(\.lastPathComponent), [going.lastPathComponent])
        XCTAssertNil(list.held(id))

        let late = try XCTUnwrap(list.held.first { $0.folderName == "Late" }?.id)
        deleter.ask(late)
        try Data("x".utf8).write(to: kept.appendingPathComponent("new.mp4"))
        answer?()
        XCTAssertEqual(door.gone.count, 1)
    }
}
