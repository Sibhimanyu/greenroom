import XCTest

final class MemoryShareStore: ShareRecordStore {
    var records: [String: ShareRecord] = [:]
    func load() -> [ShareRecord] { Array(records.values) }
    func save(_ record: ShareRecord) { records[record.folderPath] = record }
    func remove(folderPath: String) { records[folderPath] = nil }
}

final class ShareEngineTests: XCTestCase {
    private var root: URL!
    private var session: URL!
    private let identity = ShareIdentity(name: "Sam Sharer", zuid: "100", greenroomVersion: "1.17.0")

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("share-tests-\(UUID().uuidString)")
        session = root.appendingPathComponent("Maths - 2026-12-01 10-00", isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: session.appendingPathComponent("T layers"), withIntermediateDirectories: true)
        try fm.createDirectory(at: session.appendingPathComponent("T.versions"), withIntermediateDirectories: true)
        try fm.createDirectory(at: session.appendingPathComponent("frames"), withIntermediateDirectories: true)
        try write("take video", "T.mp4")
        try write("screen layer", "T layers/screen.mp4")
        try write(#"{"title":"Maths"}"#, "session.json")
        try write(#"{"trim":[0,5]}"#, "T.edit.json")
        try write(#"{"format":1,"id":"v1","edit":{"trim":[0,5]}}"#, "T.versions/v1.version.json")
        try write("a still", "frames/f1.jpg")
        try write("live", "T.layout.jsonl")
        try write("hello chat", "T.chat.json")
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func write(_ text: String, _ path: String) throws {
        try Data(text.utf8).write(to: session.appendingPathComponent(path))
    }

    private func engine(_ fake: FakeWorkDriveClient, _ store: MemoryShareStore) -> ShareEngine {
        ShareEngine(client: fake, store: store, now: { Date(timeIntervalSince1970: 1_800_000_000) }, sleep: { _ in })
    }

    private func record(options: ShareOptions = ShareOptions()) -> ShareRecord {
        ShareRecord(folderPath: session.path, title: "Maths", recipients: ["kim@example.com"], role: .editor, note: "Have a look", options: options)
    }

    private func run(_ e: ShareEngine, _ r: ShareRecord, pause: @escaping () -> Bool = { false }) async throws -> ShareRecord {
        let scan = ShareScanner.scan(folder: session, options: r.options)
        return try await e.run(record: r, scan: scan, identity: identity, control: TransferControl(), shouldPause: pause, progress: { _ in })
    }

    func testScanSkipsWhatIsRebuildableAndHashesTheRest() {
        let scan = ShareScanner.scan(folder: session, options: ShareOptions())
        XCTAssertEqual(scan.files.map(\.path).sorted(),
                       ["session.json", "T layers/screen.mp4", "T.chat.json", "T.edit.json", "T.mp4", "T.versions/v1.version.json"].sorted())
        XCTAssertTrue(scan.files.allSatisfy { $0.hash.hasPrefix("sha256:") && $0.size > 0 })
        let noChat = ShareScanner.scan(folder: session, options: ShareOptions(includeChat: false, includeQuestions: false))
        XCTAssertFalse(noChat.files.contains { $0.path == "T.chat.json" })
        XCTAssertEqual(ShareScanner.estimate(folder: session, options: ShareOptions()).files, scan.files.count)
    }

    func testFirstShareBuildsTheFolderUploadsFilesManifestLastThenShares() async throws {
        let fake = FakeWorkDriveClient(), store = MemoryShareStore()
        let done = try await run(engine(fake, store), record())
        let root = try await fake.listChildren(folderID: fake.myFolders)
        XCTAssertEqual(root.map(\.name), ["Greenroom"])
        let sessions = try await fake.listChildren(folderID: root[0].id)
        XCTAssertEqual(sessions.map(\.name), ["Maths - 2026-12-01 10-00"])
        let tree = fake.tree(sessions[0].id)
        XCTAssertEqual(Set(tree.keys), ["session.json", "T layers/screen.mp4", "T.chat.json", "T.edit.json", "T.mp4",
                                        "T.versions/v1.version.json", "greenroom-share.json"])
        XCTAssertEqual(fake.uploadLog.last, "greenroom-share.json")
        let manifest = try XCTUnwrap(ShareManifestCoding.decode(try XCTUnwrap(tree["greenroom-share.json"])))
        XCTAssertEqual(manifest.title, "Maths")
        XCTAssertEqual(manifest.sharerName, "Sam Sharer")
        XCTAssertEqual(manifest.sharerZuid, "100")
        XCTAssertEqual(manifest.files.count, 6)
        XCTAssertEqual(manifest.updated, manifest.created)
        XCTAssertEqual(fake.shareCalls.count, 1)
        XCTAssertEqual(fake.shareCalls[0].emails, ["kim@example.com"])
        XCTAssertEqual(fake.shareCalls[0].role, .editor)
        XCTAssertEqual(fake.shareCalls[0].note, "Have a look")
        XCTAssertEqual(fake.shareCalls[0].item, sessions[0].id)
        XCTAssertFalse(done.jobOpen)
        XCTAssertNotNil(done.lastUpdated)
        XCTAssertEqual(store.records[session.path]?.sharedWith, ["kim@example.com"])
        XCTAssertNil(tree["frames/f1.jpg"])
    }

    func testAnUpdateUploadsOnlyWhatChangedAndNeverSharesTwice() async throws {
        let fake = FakeWorkDriveClient(), store = MemoryShareStore()
        let e = engine(fake, store)
        let first = try await run(e, record())
        let before = fake.uploadLog.count
        // A new saved version and an edited edit file.
        try write(#"{"format":1,"id":"v2"}"#, "T.versions/v2.version.json")
        try write(#"{"trim":[1,6]}"#, "T.edit.json")
        let second = try await run(e, first)
        let sent = Array(fake.uploadLog.dropFirst(before))
        XCTAssertEqual(Set(sent), ["v2.version.json", "T.edit.json", "greenroom-share.json"])
        XCTAssertFalse(sent.contains("T.mp4"))
        XCTAssertEqual(fake.shareCalls.count, 1, "the folder was shared once")
        XCTAssertNotNil(second.remoteFileIDs["T.edit.json"])
        let tree = fake.tree(try XCTUnwrap(second.remoteFolderID))
        XCTAssertEqual(String(decoding: try XCTUnwrap(tree["T.edit.json"]), as: UTF8.self), #"{"trim":[1,6]}"#)
        XCTAssertNotNil(tree["T.versions/v2.version.json"])
    }

    func testNothingChangedUploadsNothing() async throws {
        let fake = FakeWorkDriveClient(), store = MemoryShareStore()
        let e = engine(fake, store)
        let first = try await run(e, record())
        let before = fake.uploadLog.count
        _ = try await run(e, first)
        XCTAssertEqual(fake.uploadLog.count, before)
    }

    func testAFileDeletedLocallyIsTrashedRemotely() async throws {
        let fake = FakeWorkDriveClient(), store = MemoryShareStore()
        let e = engine(fake, store)
        let first = try await run(e, record())
        let id = try XCTUnwrap(first.remoteFileIDs["T.chat.json"])
        try FileManager.default.removeItem(at: session.appendingPathComponent("T.chat.json"))
        let second = try await run(e, first)
        XCTAssertTrue(fake.trashed.contains(id))
        XCTAssertFalse(second.uploaded.contains { $0.path == "T.chat.json" })
    }

    func testAShortFailureIsRetriedWithBackoff() async throws {
        let fake = FakeWorkDriveClient(), store = MemoryShareStore()
        fake.uploadFailures = [(name: "T.mp4", error: .serverTrouble(503), times: 2)]
        let done = try await run(engine(fake, store), record())
        XCTAssertEqual(fake.uploadLog.filter { $0 == "T.mp4" }.count, 3)
        XCTAssertFalse(done.jobOpen)
    }

    func testStorageFullStopsAndTheNextRunResumesWhereItStopped() async throws {
        let fake = FakeWorkDriveClient(), store = MemoryShareStore()
        fake.uploadFailures = [(name: "T.mp4", error: .storageFull(organization: false), times: 1)]
        let e = engine(fake, store)
        do { _ = try await run(e, record()); XCTFail("should stop") }
        catch { XCTAssertEqual(error as? ShareProblem, .storageFull(organization: false)) }
        let kept = try XCTUnwrap(store.records[session.path])
        XCTAssertTrue(kept.jobOpen, "an open job carries on at the next launch")
        XCTAssertEqual(kept.lastProblem, ShareProblem.storageFull(organization: false).message)
        XCTAssertFalse(kept.uploaded.contains { $0.path == "T.mp4" })
        XCTAssertTrue(kept.uploaded.contains { $0.path == "session.json" }, "files before the failure were kept")
        XCTAssertTrue(fake.shareCalls.isEmpty, "nobody is told about a half-uploaded share")
        let sentBefore = fake.uploadLog.count
        let done = try await run(e, kept)
        let again = Array(fake.uploadLog.dropFirst(sentBefore))
        XCTAssertFalse(again.contains("session.json"))
        XCTAssertTrue(again.contains("T.mp4"))
        XCTAssertFalse(done.jobOpen)
        XCTAssertEqual(fake.shareCalls.count, 1)
    }

    func testTooBigAndSignedOutAreNotRetried() async {
        for problem in [ShareProblem.tooBig, .signedOut, .adminBlock] {
            let fake = FakeWorkDriveClient(), store = MemoryShareStore()
            fake.uploadFailures = [(name: nil, error: problem, times: 100)]
            do { _ = try await run(engine(fake, store), record()); XCTFail() }
            catch { XCTAssertEqual(error as? ShareProblem, problem) }
            XCTAssertEqual(fake.uploadLog.count, 1, "\(problem) is not retried")
        }
    }

    func testANameClashFromAnEarlierRunPutsANewVersionOverIt() async throws {
        let fake = FakeWorkDriveClient(), store = MemoryShareStore()
        let first = try await run(engine(fake, store), record())
        // A record that forgot what was uploaded (an app crash before it was saved), but the files are in WorkDrive.
        var forgot = first
        forgot.uploaded = []; forgot.remoteFileIDs = [:]; forgot.sharedWith = []; forgot.lastUpdated = nil
        let done = try await run(engine(fake, store), forgot)
        XCTAssertEqual(done.uploaded.count, 7)
    }

    func testItWaitsWhileARecordingRuns() async throws {
        let fake = FakeWorkDriveClient(), store = MemoryShareStore()
        let polls = Box(0)
        let done = try await run(engine(fake, store), record(), pause: { polls.value += 1; return polls.value <= 3 })
        XCTAssertGreaterThanOrEqual(polls.value, 4)
        XCTAssertFalse(done.jobOpen)
    }

    func testCancelLeavesWhatIsDoneAndMarksItStopped() async throws {
        let fake = FakeWorkDriveClient(), store = MemoryShareStore()
        let control = TransferControl()
        control.cancel()
        let r = record()
        let scan = ShareScanner.scan(folder: session, options: r.options)
        do { _ = try await engine(fake, store).run(record: r, scan: scan, identity: identity, control: control, shouldPause: { false }, progress: { _ in }); XCTFail() }
        catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertEqual(store.records[session.path]?.stopped, true)
        XCTAssertEqual(store.records[session.path]?.jobOpen, false)
    }

    func testFilesOutsideTheSessionAreCopiedAndRewritten() async throws {
        let music = root.appendingPathComponent("theme.mp3")
        try Data("music bytes".utf8).write(to: music)
        try write(#"{"music":{"path":"\#(music.path)"}}"#, "T.edit.json")
        let fake = FakeWorkDriveClient(), store = MemoryShareStore()
        let r = record()
        let scan = ShareScanner.scan(folder: session, options: r.options)
        XCTAssertEqual(scan.copies.count, 1)
        XCTAssertTrue(scan.missing.isEmpty)
        let done = try await engine(fake, store).run(record: r, scan: scan, identity: identity, control: TransferControl(), shouldPause: { false }, progress: { _ in })
        let tree = fake.tree(try XCTUnwrap(done.remoteFolderID))
        let copyName = try XCTUnwrap(tree.keys.first { $0.hasPrefix("shared-media/") })
        XCTAssertEqual(tree[copyName], Data("music bytes".utf8))
        XCTAssertFalse(String(decoding: try XCTUnwrap(tree["T.edit.json"]), as: UTF8.self).contains(root.path))
        // The user's own file and edit are untouched.
        XCTAssertEqual(try Data(contentsOf: music), Data("music bytes".utf8))
        XCTAssertTrue(try String(contentsOf: session.appendingPathComponent("T.edit.json")).contains(music.path))
    }

    func testAMissingOutsideFileRefusesWithAClearLine() async throws {
        try write(#"{"music":{"path":"/nonexistent/folder/theme.mp3"}}"#, "T.edit.json")
        let fake = FakeWorkDriveClient(), store = MemoryShareStore()
        do { _ = try await run(engine(fake, store), record()); XCTFail() }
        catch {
            guard case .other(let text) = error as? ShareProblem else { return XCTFail("\(error)") }
            XCTAssertTrue(text.contains("theme.mp3"))
        }
        XCTAssertTrue(fake.uploadLog.isEmpty)
    }

    func testStopSharingRemovesAccessTrashesTheFolderAndForgets() async throws {
        let fake = FakeWorkDriveClient(), store = MemoryShareStore()
        let e = engine(fake, store)
        let done = try await run(e, record())
        fake.permissionList = [WDPermission(id: "p1", email: "KIM@example.com", roleID: 6), WDPermission(id: "p2", email: "owner@example.com", roleID: 1)]
        try await e.stopSharing(done)
        XCTAssertEqual(fake.removedPermissions, ["p1"])
        XCTAssertTrue(fake.trashed.contains(try XCTUnwrap(done.remoteFolderID)))
        XCTAssertNil(store.records[session.path])
    }

    // MARK: receiving

    func testReceiverListsAGreenroomShareAndIgnoresOthers() async throws {
        let fake = FakeWorkDriveClient(), store = MemoryShareStore()
        let done = try await run(engine(fake, store), record())
        let folder = try await fake.itemInfo(id: try XCTUnwrap(done.remoteFolderID))
        var shared = folder
        shared.createdBy = "Sam Sharer"; shared.sharedMillis = 1_800_000_000_000
        let e = try await ShareReceiver(client: fake).entry(for: shared)
        let entry = try XCTUnwrap(e)
        XCTAssertEqual(entry.title, "Maths")
        XCTAssertEqual(entry.fromName, "Sam Sharer")
        XCTAssertGreaterThan(entry.sizeBytes, 0)
        let plain = try await fake.createFolder(name: "Holiday photos", parentID: fake.myFolders)
        let none = try await ShareReceiver(client: fake).entry(for: plain)
        XCTAssertNil(none)
    }

    func testReceiverDownloadsEverythingThenOnlyWhatChanged() async throws {
        let fake = FakeWorkDriveClient(), store = MemoryShareStore()
        let e = engine(fake, store)
        let music = root.appendingPathComponent("theme.mp3")
        try Data("music bytes".utf8).write(to: music)
        try write(#"{"music":{"path":"\#(music.path)"}}"#, "T.edit.json")
        let first = try await run(e, record())
        let dest = root.appendingPathComponent("Shared/Maths (from Sam)")
        let rx = ShareReceiver(client: fake)
        let m1 = try await rx.download(remoteFolderID: try XCTUnwrap(first.remoteFolderID), into: dest, control: TransferControl(), progress: { _ in })
        XCTAssertEqual(try String(contentsOf: dest.appendingPathComponent("T layers/screen.mp4")), "screen layer")
        XCTAssertEqual(try String(contentsOf: dest.appendingPathComponent("T.mp4")), "take video")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.appendingPathComponent("frames").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dest.appendingPathComponent("T.mp4.part").path))
        // The edit points at the copy of the music on THIS Mac.
        let editData = try Data(contentsOf: dest.appendingPathComponent("T.edit.json"))
        let editJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: editData) as? [String: Any])
        let musicPath = try XCTUnwrap((editJSON["music"] as? [String: Any])?["path"] as? String)
        XCTAssertTrue(musicPath.hasPrefix(dest.path + "/shared-media/"), musicPath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: musicPath))
        XCTAssertEqual(ShareReceiver.state(in: dest)?.updated, m1.updated)
        // Small files first: the first download after the manifest is not the big take.
        // Nothing changed: nothing is downloaded again.
        let resumesBefore = fake.downloadResumes.count
        _ = try await rx.download(remoteFolderID: try XCTUnwrap(first.remoteFolderID), into: dest, control: TransferControl(), progress: { _ in })
        XCTAssertEqual(fake.downloadResumes.count - resumesBefore, 1, "only the manifest")
        // The sender updates one file; only it comes down. Edits made here to another file are kept.
        try "my own note".write(to: dest.appendingPathComponent("local-note.txt"), atomically: true, encoding: .utf8)
        try write(#"{"format":1,"id":"v2"}"#, "T.versions/v2.version.json")
        _ = try await run(e, first)
        let before = fake.downloadResumes.count
        _ = try await rx.download(remoteFolderID: try XCTUnwrap(first.remoteFolderID), into: dest, control: TransferControl(), progress: { _ in })
        XCTAssertEqual(fake.downloadResumes.count - before, 2, "the manifest and the new version")
        XCTAssertTrue(FileManager.default.fileExists(atPath: dest.appendingPathComponent("T.versions/v2.version.json").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dest.appendingPathComponent("local-note.txt").path))
    }

    func testReceiverResumesAPartFileAndSurvivesAServerThatIgnoresRange() async throws {
        for honours in [true, false] {
            let fake = FakeWorkDriveClient(), store = MemoryShareStore()
            fake.honoursRange = honours
            let first = try await run(engine(fake, store), record())
            let dest = root.appendingPathComponent("Resume-\(honours)")
            try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
            try Data("take ".utf8).write(to: dest.appendingPathComponent("T.mp4.part"))
            _ = try await ShareReceiver(client: fake).download(remoteFolderID: try XCTUnwrap(first.remoteFolderID), into: dest, control: TransferControl(), progress: { _ in })
            XCTAssertEqual(try String(contentsOf: dest.appendingPathComponent("T.mp4")), "take video", "honours Range: \(honours)")
            XCTAssertTrue(fake.downloadResumes.contains(5) == true)
        }
    }

    func testReceiverRefusesANewerFormatAndUnsafePaths() async throws {
        let fake = FakeWorkDriveClient()
        let folder = try await fake.createFolder(name: "X", parentID: fake.myFolders)
        _ = try await fake.upload(data: Data(#"{"format":99}"#.utf8), name: "greenroom-share.json", parentID: folder.id, overwrite: false)
        do {
            _ = try await ShareReceiver(client: fake).download(remoteFolderID: folder.id, into: root.appendingPathComponent("nope"), control: TransferControl(), progress: { _ in })
            XCTFail()
        } catch { XCTAssertTrue((error as? ShareProblem)?.message.contains("newer Greenroom") == true) }
        let entry = try await ShareReceiver(client: fake).entry(for: folder)
        XCTAssertEqual(entry?.needsNewerGreenroom, true)
    }

    func testAccessRemovedIsReportedPlainly() async throws {
        let fake = FakeWorkDriveClient()
        fake.downloadFailure = .accessRemoved
        let folder = try await fake.createFolder(name: "X", parentID: fake.myFolders)
        _ = try await fake.upload(data: Data("{}".utf8), name: "greenroom-share.json", parentID: folder.id, overwrite: false)
        do { _ = try await ShareReceiver(client: fake).download(remoteFolderID: folder.id, into: root.appendingPathComponent("gone"), control: TransferControl(), progress: { _ in }); XCTFail() }
        catch { XCTAssertEqual(error as? ShareProblem, .accessRemoved) }
    }

    func testRecordsFileRoundTripsAndToleratesDamage() throws {
        let url = root.appendingPathComponent("shares.json")
        let store = FileShareStore(url: url)
        XCTAssertEqual(store.load(), [])
        var r = record(); r.jobOpen = true
        store.save(r)
        XCTAssertEqual(FileShareStore(url: url).load(), [r])
        store.save(r)
        XCTAssertEqual(store.load().count, 1)
        try Data("damaged".utf8).write(to: url)
        XCTAssertEqual(store.load(), [])
        store.save(r)
        store.remove(folderPath: r.folderPath)
        XCTAssertEqual(store.load(), [])
    }
}
