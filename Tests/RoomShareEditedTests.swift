import XCTest

/// Privacy: what the cloud copy of an edited recording holds, on the fake WorkDrive. Nothing is uploaded.
@MainActor final class RoomShareEditedTests: XCTestCase {
    private var session: URL!
    private var take: URL!
    private let fake = FakeWorkDriveClient()
    private let store = MemoryShareStore()
    private lazy var engine = ShareEngine(client: fake, service: FakePackageService(drive: fake), store: store,
                                          now: { Date(timeIntervalSince1970: 1_800_000_000) }, sleep: { _ in })

    private var roomsWereOn = false

    override func setUpWithError() throws {
        roomsWereOn = RoomShareEditedOnly.roomsOn
        RoomShareEditedOnly.roomsOn = true
        session = FileManager.default.temporaryDirectory.appendingPathComponent("room-share-\(UUID().uuidString)")
        take = session.appendingPathComponent("talk.mp4")
        for folder in ["talk layers", "shared edit"] {
            try FileManager.default.createDirectory(at: session.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        try write("all of it, with the secret", "talk.mp4")
        try write("a voice", "talk layers/voice-1.m4a")
        try write("the secret, in words", "talk.transcript.json")
        try write("the secret, in chat", "talk.chat.json")
        try write(#"{"title":"Talk"}"#, "session.json")
    }

    override func tearDownWithError() throws {
        RoomShareEditedOnly.roomsOn = roomsWereOn
        try? FileManager.default.removeItem(at: session)
    }

    private func write(_ text: String, _ path: String) throws {
        try Data(text.utf8).write(to: session.appendingPathComponent(path))
    }

    private func saveAnEdit() throws {
        var doc = RoomEditDocument()
        doc.apply { $0.changes.append(.init(id: UUID(), kind: .remove, spans: [.init(start: 1, end: 2)])) }
        try JSONEncoder().encode(doc).write(to: RoomEditStore.url(for: take))
    }

    private var scanned: [String] { ShareScanner.scan(folder: session, options: ShareOptions()).files.map(\.path) }

    private func send(_ record: ShareRecord) async throws -> ShareRecord {
        try await engine.run(record: record, scan: ShareScanner.scan(folder: session, options: record.options),
                             identity: ShareIdentity(name: "Sam", zuid: "1", greenroomVersion: "1.0"),
                             control: TransferControl(), shouldPause: { false }, progress: { _ in })
    }

    private func record() -> ShareRecord {
        ShareRecord(folderPath: session.path, title: "Talk", recipients: ["kim@example.com"], role: .viewer, note: "",
                    options: ShareOptions())
    }

    func testAnEditedRecordingGoesAsTheEditedVideoAlone() throws {
        XCTAssertTrue(scanned.contains("talk.mp4"), "not edited: as it always was")
        try saveAnEdit()
        XCTAssertEqual(scanned, [], "edited and no edited video yet: nothing of the recording goes")
        try write("cut", "shared edit/talk edited.mp4")
        XCTAssertEqual(scanned, ["shared edit/talk edited.mp4"])
        try Data().write(to: RoomSender.owedMark(of: take))
        XCTAssertEqual(scanned, [], "behind the edit: the earlier one holds what was just removed")
    }

    /// R149.8: a take's chat pictures go with the chat, and never with an edited-only copy.
    func testChatPicturesFollowTheChat() throws {
        try FileManager.default.createDirectory(at: session.appendingPathComponent("talk chat"), withIntermediateDirectories: true)
        try write("a picture from the chat", "talk chat/pic.jpg")
        XCTAssertTrue(scanned.contains("talk chat/pic.jpg"))
        XCTAssertFalse(ShareScanner.scan(folder: session, options: ShareOptions(includeChat: false)).files.map(\.path)
            .contains("talk chat/pic.jpg"))
        try saveAnEdit()
        try write("cut", "shared edit/talk edited.mp4")
        XCTAssertEqual(scanned, ["shared edit/talk edited.mp4"])
    }

    func testAnEditedVideoOlderThanTheEditDoesNotGo() throws {
        try write("cut", "shared edit/talk edited.mp4")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -60)],
                                              ofItemAtPath: RoomSender.editedFile(of: take).path)
        try saveAnEdit()
        XCTAssertEqual(scanned, [])
    }

    func testAFolderWithSeveralRecordingsGoesAsBefore() throws {
        try write("another", "second.mp4")
        try saveAnEdit()
        XCTAssertTrue(scanned.contains("talk.mp4"))
    }

    func testACopySharedAsEditedOnlyNeverTakesTheOriginalBack() throws {
        try saveAnEdit()
        try write("cut", "shared edit/talk edited.mp4")
        RoomShareEditedOnly.noteCloudIsEditedOnly(session)
        // A copy saved by hand into the folder: the shared one is still the one that was edited.
        try write("all of it, again", "Talk copy.mp4")
        XCTAssertEqual(scanned, ["shared edit/talk edited.mp4"])
        // Two edited ones: neither can be chosen.
        try write("cut", "shared edit/Talk copy edited.mp4")
        XCTAssertEqual(scanned, [])
        // Nothing edited is left at all.
        try FileManager.default.removeItem(at: session.appendingPathComponent("shared edit/Talk copy edited.mp4"))
        try FileManager.default.removeItem(at: session.appendingPathComponent("shared edit/talk edited.mp4"))
        try FileManager.default.removeItem(at: RoomEditStore.url(for: take))
        XCTAssertEqual(scanned, [])
        try FileManager.default.removeItem(at: session.appendingPathComponent("Talk copy.mp4"))
        XCTAssertEqual(scanned, [], "one recording, no edit, no edited video")
    }

    func testAnEditThatCannotBeReadSendsNoVideoFromAnEditedCopy() throws {
        try write("cut", "shared edit/talk edited.mp4")
        RoomShareEditedOnly.noteCloudIsEditedOnly(session)
        try write(#"{"version":99}"#, "talk.rooms-edit.json")
        XCTAssertEqual(scanned, [])
    }

    func testWhatWasSharedBeforeTheEditIsTakenOutOfTheShare() async throws {
        let first = try await send(record())
        let folder = try XCTUnwrap(first.remoteFolderID)
        XCTAssertNotNil(fake.tree(folder)["talk.mp4"])
        // Something of an older kind in a folder the service made, known to no manifest.
        let renders = try await fake.createFolder(name: "renders", parentID: folder)
        _ = try await fake.upload(data: Data("uncut".utf8), name: "old render.mp4", parentID: renders.id, overwrite: false)
        try saveAnEdit()
        try write("cut", "shared edit/talk edited.mp4")
        let second = try await send(first)
        let tree = fake.tree(folder)
        XCTAssertEqual(Set(tree.keys), ["shared edit/talk edited.mp4", "greenroom-share.json"])
        XCTAssertFalse(tree.values.contains { String(decoding: $0, as: UTF8.self).contains("secret") })
        XCTAssertEqual(Set(second.uploaded.map(\.path)), ["shared edit/talk edited.mp4", "greenroom-share.json"])
    }

    func testANewNameReachesTheDetailsFileWithoutSendingTheVideoAgain() async throws {
        try saveAnEdit()
        try write("cut", "shared edit/talk edited.mp4")
        var sent = try await send(record())
        sent.sharedWith = ["kim@example.com"]
        sent.title = "Talk, take two"
        let before = fake.uploadLog.count
        let renamed = try await send(sent)
        XCTAssertEqual(Array(fake.uploadLog.dropFirst(before)), ["greenroom-share.json"])
        let details = try XCTUnwrap(fake.tree(try XCTUnwrap(renamed.remoteFolderID))["greenroom-share.json"])
        XCTAssertTrue(String(decoding: details, as: UTF8.self).contains("Talk, take two"))
    }

    // MARK: With the rooms interface off, as at a10ba7ae

    // Every change in App/Share asks `videos(in:)` first: the scan and, through `ShareScan.editedOnly`, the engine's
    // sweep and the controller's length; `SharedVideoUpdater.step`, `SectionClipper.takeVideo`,
    // `ShareController.removeFromThisMac` and the "Remove from this Mac" question. Nil is the old path in each.

    /// What the scanner listed before rooms had an edit: every file of the folder that is not hidden.
    private var everything: Set<String> {
        ["talk.mp4", "talk layers/voice-1.m4a", "talk.transcript.json", "talk.chat.json", "session.json"]
    }

    private func expectAsBefore(_ files: Set<String>, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(RoomShareEditedOnly.videos(in: session), file: file, line: line)
        XCTAssertFalse(RoomShareEditedOnly.applies(to: session.path), file: file, line: line)
        let scan = ShareScanner.scan(folder: session, options: ShareOptions())
        XCTAssertFalse(scan.editedOnly, file: file, line: line)
        XCTAssertEqual(Set(scan.files.map(\.path)), files, file: file, line: line)
    }

    func testRoomsOffAPlainRecordingIsAsBefore() {
        RoomShareEditedOnly.roomsOn = false
        expectAsBefore(everything)
    }

    func testRoomsOffAnEditedRecordingIsAsBefore() async throws {
        RoomShareEditedOnly.roomsOn = false
        try saveAnEdit()
        let edits = "talk.rooms-edit.json"
        XCTAssertEqual(RoomEditStore.url(for: take).lastPathComponent, edits)
        expectAsBefore(everything.union([edits]))
        try write("cut", "shared edit/talk edited.mp4")
        expectAsBefore(everything.union([edits, "shared edit/talk edited.mp4"]))
        // The upload itself: everything goes up, nothing already there is taken out, and nothing is noted.
        let first = try await send(record())
        let folder = try XCTUnwrap(first.remoteFolderID)
        _ = try await fake.upload(data: Data("stays".utf8), name: "note.txt", parentID: folder, overwrite: false)
        try write("changed", "talk.chat.json")
        _ = try await send(first)
        XCTAssertEqual(Set(fake.tree(folder).keys),
                       everything.union([edits, "shared edit/talk edited.mp4", "note.txt", "greenroom-share.json"]))
        XCTAssertFalse(RoomShareEditedOnly.cloudIsEditedOnly(session))
    }

    func testRoomsOffAFolderWithSeveralRecordingsIsAsBefore() throws {
        RoomShareEditedOnly.roomsOn = false
        try write("another", "second.mp4")
        try saveAnEdit()
        expectAsBefore(everything.union(["second.mp4", "talk.rooms-edit.json"]))
    }

    /// The one difference left: turning the rooms interface off does not put the original back into a cloud copy.
    func testRoomsOffACopySharedAsEditedOnlyStaysSo() async throws {
        try saveAnEdit()
        try write("cut", "shared edit/talk edited.mp4")
        let first = try await send(record())
        RoomShareEditedOnly.roomsOn = false
        _ = try await send(first)
        XCTAssertEqual(Set(fake.tree(try XCTUnwrap(first.remoteFolderID)).keys),
                       ["shared edit/talk edited.mp4", "greenroom-share.json"])
    }

    func testRemoveFromThisMacSaysWhyItCannot() {
        XCTAssertEqual(ShareConfirmRules.removeFromMac(title: "Talk").choices.map(\.id), ["remove"])
        let refused = ShareConfirmRules.removeFromMac(title: "Talk", editedOnly: true)
        XCTAssertTrue(refused.choices.isEmpty)
        XCTAssertTrue(refused.message.contains("holds only the edited video"))
    }
}
