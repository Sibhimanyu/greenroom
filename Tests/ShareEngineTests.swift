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
        // Sharing as the everyday app does it. What a rooms recording may send is in RoomSendTests and RoomEditOldTests; the
        // made-up edit file here is not one the editor could read, which there means nothing is sent.
        RoomShareEditedOnly.roomsOn = false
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

    override func tearDownWithError() throws {
        RoomShareEditedOnly.roomsOn = RoomsSurface.isOn
        try? FileManager.default.removeItem(at: root)
    }

    private func write(_ text: String, _ path: String) throws {
        try Data(text.utf8).write(to: session.appendingPathComponent(path))
    }

    private func engine(_ fake: FakeWorkDriveClient, _ store: MemoryShareStore, _ service: FakePackageService? = nil) -> ShareEngine {
        ShareEngine(client: fake, service: service ?? FakePackageService(drive: fake), store: store, now: { Date(timeIntervalSince1970: 1_800_000_000) }, sleep: { _ in })
    }

    private func record(options: ShareOptions = ShareOptions()) -> ShareRecord {
        ShareRecord(folderPath: session.path, title: "Maths", recipients: ["kim@example.com"], role: .editor, note: "", options: options)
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

    func testFirstShareBuildsTheFolderUploadsFilesManifestLastThenPublishesAndShares() async throws {
        let fake = FakeWorkDriveClient(), store = MemoryShareStore(), svc = FakePackageService(drive: fake)
        let done = try await run(engine(fake, store, svc), record())
        let root = try await fake.listChildren(folderID: fake.myFolders)
        XCTAssertEqual(root.map(\.name), ["Greenroom Rooms"])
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
        XCTAssertEqual(svc.created.map(\.key), ["Maths---2026-12-01-10-00"])
        XCTAssertEqual(svc.published.map(\.folder), [sessions[0].id])
        XCTAssertEqual(svc.shared.count, 1)
        XCTAssertEqual(svc.shared[0].email, "kim@example.com")
        XCTAssertEqual(svc.shared[0].role, .editor)
        XCTAssertEqual(svc.shared[0].session, "S1")
        XCTAssertEqual(done.sessionID, "S1")
        XCTAssertNil(tree["T.versions/none"])
        XCTAssertFalse(done.jobOpen)
        XCTAssertNotNil(done.lastUpdated)
        XCTAssertEqual(store.records[session.path]?.sharedWith, ["kim@example.com"])
        XCTAssertNil(tree["frames/f1.jpg"])
    }

    func testTheEngineKeepsWhatTheServiceSaidAboutTheInvitationEmail() async throws {
        let fake = FakeWorkDriveClient(), store = MemoryShareStore(), svc = FakePackageService(drive: fake)
        svc.deliveryAnswer = InviteDelivery(email: "kim@example.com", mail: .sentFallback, via: "g@greenroom.app")
        let done = try await run(engine(fake, store, svc), record())
        XCTAssertEqual(done.deliveries?["kim@example.com"], InviteDelivery(email: "kim@example.com", mail: .sentFallback, via: "g@greenroom.app"))
        XCTAssertEqual(store.load().first?.deliveries?["kim@example.com"]?.mail, .sentFallback, "kept on the record, so the sheet can show it later")
    }

    func testAnUpdateUploadsOnlyWhatChangedAndNeverSharesTwice() async throws {
        let fake = FakeWorkDriveClient(), store = MemoryShareStore(), svc = FakePackageService(drive: fake)
        let e = engine(fake, store, svc)
        let first = try await run(e, record())
        let before = fake.uploadLog.count
        // A new saved version and an edited edit file.
        try write(#"{"format":1,"id":"v2"}"#, "T.versions/v2.version.json")
        try write(#"{"trim":[1,6]}"#, "T.edit.json")
        let second = try await run(e, first)
        let sent = Array(fake.uploadLog.dropFirst(before))
        XCTAssertEqual(Set(sent), ["v2.version.json", "T.edit.json", "greenroom-share.json"])
        XCTAssertFalse(sent.contains("T.mp4"))
        XCTAssertEqual(svc.shared.count, 1, "the person was added once")
        XCTAssertEqual(svc.created.count, 1, "the library session was made once")
        XCTAssertEqual(svc.published.count, 2, "every update publishes again")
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
        let fake = FakeWorkDriveClient(), store = MemoryShareStore(), svc = FakePackageService(drive: fake)
        fake.uploadFailures = [(name: "T.mp4", error: .storageFull(organization: false), times: 1)]
        let e = engine(fake, store, svc)
        do { _ = try await run(e, record()); XCTFail("should stop") }
        catch { XCTAssertEqual(error as? ShareProblem, .storageFull(organization: false)) }
        let kept = try XCTUnwrap(store.records[session.path])
        XCTAssertTrue(kept.jobOpen, "an open job carries on at the next launch")
        XCTAssertEqual(kept.lastProblem, ShareProblem.storageFull(organization: false).message)
        XCTAssertFalse(kept.uploaded.contains { $0.path == "T.mp4" })
        XCTAssertTrue(kept.uploaded.contains { $0.path == "session.json" }, "files before the failure were kept")
        XCTAssertTrue(svc.shared.isEmpty && svc.published.isEmpty, "nobody is told about a half-uploaded share")
        let sentBefore = fake.uploadLog.count
        let done = try await run(e, kept)
        let again = Array(fake.uploadLog.dropFirst(sentBefore))
        XCTAssertFalse(again.contains("session.json"))
        XCTAssertTrue(again.contains("T.mp4"))
        XCTAssertFalse(done.jobOpen)
        XCTAssertEqual(svc.shared.count, 1)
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

    // Removing somebody while the upload runs stays removed (AC7).
    func testSomebodyRemovedDuringTheUploadIsNotSharedWithAndStaysRemoved() async throws {
        let fake = FakeWorkDriveClient(), store = MemoryShareStore(), svc = FakePackageService(drive: fake)
        var r = record()
        r.recipients = ["kim@example.com", "lee@example.com"]
        store.save(r)
        let path = session.path
        let removedOnce = Box(false)
        let done = try await run(engine(fake, store, svc), r, pause: {
            if !removedOnce.value, var now = store.records[path] {
                removedOnce.value = true
                now.recipients = ["kim@example.com"]; now.personRoles = ["kim@example.com": .viewer]
                store.save(now)
            }
            return false
        })
        XCTAssertEqual(svc.shared.map(\.email), ["kim@example.com"])
        XCTAssertEqual(svc.shared.first?.role, .viewer, "the role changed during the upload is the one used")
        XCTAssertEqual(done.recipients, ["kim@example.com"])
        XCTAssertEqual(store.records[path]?.recipients, ["kim@example.com"])
    }

    func testARecordRemovedDuringTheUploadSharesWithNobody() async throws {
        let fake = FakeWorkDriveClient(), store = MemoryShareStore(), svc = FakePackageService(drive: fake)
        let r = record()
        store.save(r)
        let path = session.path
        let stopped = Box(false)
        _ = try? await run(engine(fake, store, svc), r, pause: {
            if !stopped.value, store.records[path] != nil { stopped.value = true; store.remove(folderPath: path) }
            return false
        })
        XCTAssertTrue(svc.shared.isEmpty, "sharing was stopped while it uploaded")
    }

    // An update compares with the cloud's own manifest (AC9).
    func testAnUpdateAfterACanceledOnePutsTheCloudCopyRight() async throws {
        let fake = FakeWorkDriveClient(), store = MemoryShareStore()
        let e = engine(fake, store)
        let first = try await run(e, record())
        // Half an update: the edit file reached the cloud, this Mac then went back to what it had, and its record never learned of it.
        let folder = try XCTUnwrap(first.remoteFolderID)
        _ = try await fake.upload(data: Data(#"{"trim":[9,9]}"#.utf8), name: "T.edit.json", parentID: folder, overwrite: true)
        var manifest = try XCTUnwrap(ShareManifestCoding.decode(try XCTUnwrap(fake.tree(folder)["greenroom-share.json"])))
        manifest.files = manifest.files.map { $0.path == "T.edit.json" ? ShareFile(path: $0.path, size: 14, hash: "sha256:other") : $0 }
        _ = try await fake.upload(data: try ShareManifestCoding.encode(manifest), name: "greenroom-share.json", parentID: folder, overwrite: true)
        _ = try await run(e, first)
        XCTAssertEqual(String(decoding: try XCTUnwrap(fake.tree(folder)["T.edit.json"]), as: UTF8.self), #"{"trim":[0,5]}"#)
        let after = try XCTUnwrap(ShareManifestCoding.decode(try XCTUnwrap(fake.tree(folder)["greenroom-share.json"])))
        XCTAssertEqual(after.files.sorted { $0.path < $1.path }, ShareScanner.scan(folder: session, options: ShareOptions()).files.sorted { $0.path < $1.path })
    }

    func testAnUpdateStopsWhenTheCloudCannotBeRead() async throws {
        let fake = FakeWorkDriveClient(), store = MemoryShareStore()
        let e = engine(fake, store)
        let first = try await run(e, record())
        try write(#"{"trim":[1,6]}"#, "T.edit.json")
        let before = fake.uploadLog.count
        fake.downloadFailure = .serverTrouble(503)
        do { _ = try await run(e, first); XCTFail("should stop") } catch {}
        XCTAssertEqual(fake.uploadLog.count, before, "nothing is changed on a guess")
    }

    func testCancelOfAFirstUploadForgetsIt() async throws {
        let fake = FakeWorkDriveClient(), store = MemoryShareStore()
        let control = TransferControl()
        control.cancel()
        let r = record()
        let scan = ShareScanner.scan(folder: session, options: r.options)
        do { _ = try await engine(fake, store).run(record: r, scan: scan, identity: identity, control: control, shouldPause: { false }, progress: { _ in }); XCTFail() }
        catch { XCTAssertTrue(error is CancellationError) }
        // A canceled FIRST upload is forgotten on both sides (the service removes the session; see CloudLifecycleTests for an update).
        XCTAssertNil(store.records[session.path])
    }

    // account-safety.md AM2: queued as A, A signs out, the app is relaunched, A signs in again.
    func testAnUploadStoppedByAnAccountSwitchIsKeptAndCarriesOnForItsOwner() async throws {
        let fake = FakeWorkDriveClient(), store = MemoryShareStore(), svc = FakePackageService(drive: fake)
        let control = TransferControl()
        control.suspend()
        var r = record()
        r.ownerID = "A"; r.ownerEmail = "a@example.com"
        let scan = ShareScanner.scan(folder: session, options: r.options)
        do { _ = try await engine(fake, store, svc).run(record: r, scan: scan, identity: identity, control: control, shouldPause: { false }, progress: { _ in }); XCTFail() }
        catch { XCTAssertTrue(error is CancellationError) }
        let kept = try XCTUnwrap(store.records[session.path])
        XCTAssertTrue(kept.jobOpen)
        XCTAssertFalse(kept.stopped)
        XCTAssertFalse(svc.events.contains("cancel"), "the service is not told to forget it")
        XCTAssertFalse(AccountRules.mayRun(owner: kept.ownerID, current: "B", serverChecks: kept.sessionID != nil))
        XCTAssertTrue(AccountRules.mayRun(owner: kept.ownerID, current: "A"))
        let done = try await run(engine(fake, store, svc), kept)
        XCTAssertFalse(done.jobOpen)
        XCTAssertNotNil(done.lastUpdated)
        XCTAssertEqual(done.ownerID, "A")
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

    func testStopSharingTellsTheServiceAndForgets() async throws {
        for deleteCopy in [false, true] {
            let fake = FakeWorkDriveClient(), store = MemoryShareStore(), svc = FakePackageService(drive: fake)
            let e = engine(fake, store, svc)
            let done = try await run(e, record())
            try await e.stopSharing(done, deleteCopy: deleteCopy)
            XCTAssertEqual(svc.removed.map(\.deleteCopy), [deleteCopy])
            XCTAssertEqual(svc.removed.map(\.session), ["S1"])
            XCTAssertNil(store.records[session.path])
        }
    }

    func testAServiceFailureStopsTheShareWithAPlainLineAndKeepsTheJobOpen() async throws {
        let fake = FakeWorkDriveClient(), store = MemoryShareStore(), svc = FakePackageService(drive: fake)
        svc.failure = .notSetUp
        do { _ = try await run(engine(fake, store, svc), record()); XCTFail() }
        catch { XCTAssertEqual(error as? ShareProblem, .notSetUp) }
        XCTAssertTrue(fake.uploadLog.isEmpty, "nothing is uploaded when the service cannot make the session")
        XCTAssertEqual(store.records[session.path]?.lastProblem, "WorkDrive isn't set up on the server yet.")
    }

    // MARK: receiving

    func testReceiverDownloadsEverythingThenOnlyWhatChanged() async throws {
        let fake = FakeWorkDriveClient(), store = MemoryShareStore(), svc = FakePackageService(drive: fake)
        let e = engine(fake, store, svc)
        let music = root.appendingPathComponent("theme.mp3")
        try Data("music bytes".utf8).write(to: music)
        try write(#"{"music":{"path":"\#(music.path)"}}"#, "T.edit.json")
        let first = try await run(e, record())
        let dest = root.appendingPathComponent("Shared/Maths (from Sam)")
        let rx = ShareReceiver(source: svc)
        let m1 = try await rx.download(sessionID: "S1", updated: "100", into: dest, control: TransferControl(), progress: { _ in })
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
        XCTAssertEqual(ShareReceiver.state(in: dest)?.updated, "100")
        XCTAssertEqual(ShareReceiver.state(in: dest)?.sessionID, "S1")
        XCTAssertEqual(m1.title, "Maths")
        // Nothing changed: only the manifest is downloaded again.
        let resumesBefore = fake.downloadResumes.count
        _ = try await rx.download(sessionID: "S1", updated: "100", into: dest, control: TransferControl(), progress: { _ in })
        XCTAssertEqual(fake.downloadResumes.count - resumesBefore, 1, "only the manifest")
        // The sender updates one file; only it comes down. Files added here are kept.
        try "my own note".write(to: dest.appendingPathComponent("local-note.txt"), atomically: true, encoding: .utf8)
        try write(#"{"format":1,"id":"v2"}"#, "T.versions/v2.version.json")
        _ = try await run(e, first)
        let before = fake.downloadResumes.count
        _ = try await rx.download(sessionID: "S1", updated: "200", into: dest, control: TransferControl(), progress: { _ in })
        XCTAssertEqual(fake.downloadResumes.count - before, 2, "the manifest and the new version")
        XCTAssertTrue(FileManager.default.fileExists(atPath: dest.appendingPathComponent("T.versions/v2.version.json").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: dest.appendingPathComponent("local-note.txt").path))
    }

    func testReceiverResumesAPartFileAndSurvivesAServerThatIgnoresRange() async throws {
        for honours in [true, false] {
            let fake = FakeWorkDriveClient(), store = MemoryShareStore(), svc = FakePackageService(drive: fake)
            fake.honoursRange = honours
            _ = try await run(engine(fake, store, svc), record())
            let dest = root.appendingPathComponent("Resume-\(honours)")
            try FileManager.default.createDirectory(at: dest, withIntermediateDirectories: true)
            try Data("take ".utf8).write(to: dest.appendingPathComponent("T.mp4.part"))
            _ = try await ShareReceiver(source: svc).download(sessionID: "S1", updated: "1", into: dest, control: TransferControl(), progress: { _ in })
            XCTAssertEqual(try String(contentsOf: dest.appendingPathComponent("T.mp4")), "take video", "honours Range: \(honours)")
            XCTAssertTrue(fake.downloadResumes.contains(5))
        }
    }

    func testReceiverRefusesANewerFormat() async throws {
        let fake = FakeWorkDriveClient(), svc = FakePackageService(drive: fake)
        let folder = try await fake.createFolder(name: "X", parentID: fake.myFolders)
        svc.folderID = folder.id
        _ = try await fake.upload(data: Data(#"{"format":99}"#.utf8), name: "greenroom-share.json", parentID: folder.id, overwrite: false)
        do {
            _ = try await ShareReceiver(source: svc).download(sessionID: "S1", updated: "1", into: root.appendingPathComponent("nope"), control: TransferControl(), progress: { _ in })
            XCTFail()
        } catch { XCTAssertTrue((error as? ShareProblem)?.message.contains("newer Greenroom") == true) }
    }

    func testAccessRemovedAndAnOwnerWhoMustReconnectAreReportedPlainly() async throws {
        let fake = FakeWorkDriveClient(), svc = FakePackageService(drive: fake)
        svc.linkFailure = .accessRemoved
        do { _ = try await ShareReceiver(source: svc).download(sessionID: "S1", updated: "1", into: root.appendingPathComponent("gone"), control: TransferControl(), progress: { _ in }); XCTFail() }
        catch { XCTAssertEqual(error as? ShareProblem, .accessRemoved) }
        svc.linkFailure = .ownerNotConnected("Sam needs to reconnect WorkDrive in Greenroom.")
        do { _ = try await ShareReceiver(source: svc).download(sessionID: "S1", updated: "1", into: root.appendingPathComponent("gone2"), control: TransferControl(), progress: { _ in }); XCTFail() }
        catch { XCTAssertEqual((error as? ShareProblem)?.message, "Sam needs to reconnect WorkDrive in Greenroom.") }
    }

    func testVersionsFromOthersLandWhereTheEditorLooks() throws {
        let id = "20261218T101500Z-a1b2c3d4"
        let path = CarrierRules.versionPath(takeFileName: "T.mp4", versionID: id)
        XCTAssertEqual(path, "T.versions/\(id).version.json")
        XCTAssertTrue(ShareVersionFiles.install(path: path, content: "{}", in: root))
        XCTAssertFalse(ShareVersionFiles.install(path: path, content: "{\"changed\":1}", in: root), "an existing version is never replaced")
        XCTAssertEqual(try String(contentsOf: root.appendingPathComponent(path)), "{}")
        XCTAssertFalse(ShareVersionFiles.install(path: "../evil.version.json", content: "x", in: root))
        XCTAssertFalse(ShareVersionFiles.install(path: "T.versions/not-an-id.version.json", content: "x", in: root))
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
