import XCTest

/// A chosen folder that can't take a recording, earlier folders, who was there, and marks on an edited recording.
final class RoomLibraryPlaceTests: XCTestCase {

    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("room-place-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func probe(exists: @escaping (String) -> Bool = { _ in true }, writes: Bool = true,
                       free: Int64 = 1_000_000_000) -> RoomsFolderRules.Probe {
        RoomsFolderRules.Probe(exists: { exists($0.path) }, canWrite: { _ in writes }, freeBytes: { _ in free })
    }

    private let drive = URL(fileURLWithPath: "/Volumes/Tank/Lessons", isDirectory: true)
    private let needs: Int64 = 600_000_000

    // MARK: Where the next recording goes

    func testAnUnpluggedDriveSendsTheRecordingToDocumentsAndTheChoiceWorksAgainOnceItIsBack() {
        let gone = RoomsFolderRules.place(chosen: drive, needs: needs, probe: probe(exists: { _ in false }))
        XCTAssertEqual(gone.folder, AppIdentity.defaultRecordingsFolder)
        XCTAssertEqual(gone.words, "Tank isn\u{2019}t connected. This recording is saved in Documents.")
        let back = RoomsFolderRules.place(chosen: drive, needs: needs, probe: probe())
        XCTAssertEqual(back.folder, drive)
        XCTAssertNil(back.words)
    }

    func testAMissingFullOrReadOnlyFolderIsSaidPlainly() {
        func words(_ probe: RoomsFolderRules.Probe) -> String? {
            RoomsFolderRules.place(chosen: drive, needs: needs, probe: probe).words
        }
        XCTAssertEqual(words(probe(exists: { $0 == "/Volumes/Tank" })),
                       "Lessons can\u{2019}t be found. This recording is saved in Documents.")
        XCTAssertEqual(words(probe(writes: false)), "Tank can\u{2019}t be written to. This recording is saved in Documents.")
        XCTAssertEqual(words(probe(writes: false, free: 10)), "Tank is full. This recording is saved in Documents.")
        XCTAssertNil(RoomsFolderRules.place(chosen: AppIdentity.defaultRecordingsFolder, needs: needs,
                                            probe: probe(exists: { _ in false })).words)
    }

    func testARealLockedFolderAndAMadeUpMissingOne() throws {
        let locked = root.appendingPathComponent("locked")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path) }
        XCTAssertEqual(RoomsFolderRules.trouble(locked, needs: 1), .readOnly)
        XCTAssertEqual(RoomsFolderRules.trouble(root.appendingPathComponent("never"), needs: 1), .missing)
        XCTAssertEqual(RoomsFolderRules.trouble(root, needs: .max), .full)
        XCTAssertNil(RoomsFolderRules.trouble(root, needs: 1))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("never").path))
    }

    func testARecordingThatStoppedInTheMiddleSaysWhatHappened() {
        func words(_ probe: RoomsFolderRules.Probe, saved: Bool) -> String? {
            RoomsFolderRules.stoppedWords(folder: drive, needs: needs, saved: saved, probe: probe)
        }
        XCTAssertEqual(words(probe(exists: { _ in false }), saved: false),
                       "Recording stopped: Tank isn\u{2019}t connected. What was recorded until then is on it.")
        XCTAssertEqual(words(probe(free: 1), saved: true), "Recording stopped: Tank is full. What you recorded is saved.")
        XCTAssertNil(words(probe(), saved: true))
    }

    func testNothingIsConcludedAboutAFolderWhoseDriveHasGone() {
        XCTAssertTrue(RoomsFolderRules.canLookAt(root.appendingPathComponent("a session")))
        XCTAssertFalse(RoomsFolderRules.canLookAt(root.appendingPathComponent("gone drive/a session")))
    }

    func testAFolderThatMayBeSlowIsWarnedAbout() {
        let home = URL(fileURLWithPath: "/Users/someone")
        func words(_ path: String, local: Bool = true) -> String? {
            RoomsFolderRules.slowWords(URL(fileURLWithPath: path), home: home, isLocal: { _ in local }, isCloud: { _ in false })
        }
        XCTAssertEqual(words("/Users/someone/Library/CloudStorage/Drive-x/Lessons"),
                       "This folder syncs to the cloud. Saving may be slow. A folder on this Mac is safer.")
        XCTAssertEqual(words("/Volumes/Office/Lessons", local: false),
                       "This folder is on a network drive. Saving may be slow. A folder on this Mac is safer.")
        XCTAssertNil(words("/Users/someone/Movies"))
        XCTAssertNil(words("/Users/someone/DropboxOld"))
    }

    // MARK: Earlier folders

    func testWithTheRoomsInterfaceOffOnlyTheOneFolderIsLookedIn() throws {
        let suite = "RoomLibraryPlaceTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(SessionFolders.roots(rooms: false, defaults: defaults), [AppIdentity.defaultRecordingsFolder])
        XCTAssertEqual(SessionFolders.roots(rooms: true, defaults: defaults), [AppIdentity.defaultRecordingsFolder])

        let first = root.appendingPathComponent("first"), second = root.appendingPathComponent("second")
        for folder in [first, second] {
            try FileManager.default.createDirectory(at: folder.appendingPathComponent("session in \(folder.lastPathComponent)"),
                                                    withIntermediateDirectories: true)
        }
        RoomsFolderRules.use(first, defaults: defaults)
        RoomsFolderRules.use(second, defaults: defaults)
        XCTAssertEqual(SessionFolders.roots(rooms: false, defaults: defaults).map(\.lastPathComponent), ["second"])
        let roots = SessionFolders.roots(rooms: true, defaults: defaults)
        XCTAssertEqual(roots.map(\.lastPathComponent), ["second", "first", "Greenroom Rooms"])
        XCTAssertEqual(SessionFolders.folders(in: Array(roots.prefix(2))).map(\.lastPathComponent),
                       ["session in second", "session in first"])
        XCTAssertTrue(SessionFolders.isRoot(first, among: roots))
        XCTAssertFalse(SessionFolders.isRoot(first.appendingPathComponent("session in first"), among: roots))
    }

    // MARK: Who was there

    private func take(_ path: String) throws -> URL {
        let folder = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("a.mp4")
    }

    private func say(_ sender: String, fromMe: Bool = false, in take: URL) {
        ChatLogStore.append(ChatLogEntry(id: UUID().uuidString, sender: sender, fromMe: fromMe, isPrivate: false,
                                         recipient: nil, text: "hello", files: [], time: Date(), positionMs: 0), for: take)
    }

    func testWithNoVoicesWhoWasThereComesFromTheRoomAndTheChat() throws {
        let file = try take("Monday")
        XCTAssertEqual(RoomSessionsScan.people(of: file), [])
        let folder = file.deletingLastPathComponent()
        RoomSessionsScan.keepHere(["Maya", "Lee\u{2019}s laptop"], in: folder)
        RoomSessionsScan.keepHere(["Maya", "Ana", ""], in: folder)
        say("You", fromMe: true, in: file)
        say("Ana", in: file)
        say("Raj", in: file)
        XCTAssertEqual(RoomSessionsScan.people(of: file), ["You", "Maya", "Lee\u{2019}s laptop", "Ana", "Raj"])
    }

    func testARecordingSentToYouDoesNotSayYouWereThere() throws {
        let file = try take("Shared/From Ana")
        say("Raj", in: file)
        XCTAssertEqual(RoomSessionsScan.people(of: file), ["Raj"])
    }

    // MARK: Marks on an edited recording

    private let dots = [2.0, 12, 25, 50].map { RoomWatchDot(seconds: $0, words: "Marked this moment", isMark: true) }

    @MainActor func testMarksMoveWithCutsAndSpeedAndGoWithACutMoment() throws {
        let file = try take("edited")
        // With no edit they stay: a recording shown with only its reactions drawn in keeps its points.
        XCTAssertEqual(RoomSessionsScan.moved(dots, in: file, length: 60), dots)

        var edit = RoomEditDocument()
        edit.changes = [RoomEditChange(kind: .remove, spans: [RoomEditSpan(start: 10, end: 20)]),
                        RoomEditChange(kind: .faster, spans: [RoomEditSpan(start: 30, end: 40)], factor: 2)]
        XCTAssertTrue(RoomEditStore.save(edit, for: file))
        // 12 was cut. 25 comes 10 sooner; 50 another 5 sooner for the stretch played twice as fast.
        XCTAssertEqual(RoomSessionsScan.moved(dots, in: file, length: 60).map(\.seconds), [2, 15, 35])
    }

    @MainActor func testMarksFollowATrimFromTheOlderEditorToo() throws {
        let file = try take("old")
        var old = TakeEditDocument()
        old.trimStart = 5
        old.cuts = [.init(id: UUID(), start: 20, end: 30)]
        XCTAssertTrue(TakeFolder.saveEdit(old, for: file))
        XCTAssertEqual(RoomSessionsScan.moved(dots, in: file, length: 60).map(\.seconds), [7, 35])
    }
}
