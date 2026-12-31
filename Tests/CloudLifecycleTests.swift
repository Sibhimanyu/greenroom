import XCTest

/// The Mac's side of the cloud copy's life: the service's state is the truth (RemoteCloudState), the engine tells it begin,
/// progress, commit, cancel and fail, a commit names the files the service checks, and this Mac's records are a cache.
final class CloudLifecycleTests: XCTestCase {
    private var root: URL!
    private var session: URL!
    private let identity = ShareIdentity(name: "Sam", zuid: "1", greenroomVersion: "1.0")

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("lifecycle-\(UUID().uuidString)")
        session = root.appendingPathComponent("Maths - 2026-12-01 10-00", isDirectory: true)
        try FileManager.default.createDirectory(at: session, withIntermediateDirectories: true)
        try Data("take video".utf8).write(to: session.appendingPathComponent("T.mp4"))
        try Data(#"{"title":"Maths"}"#.utf8).write(to: session.appendingPathComponent("session.json"))
    }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func record(lastUpdated: Date? = nil) -> ShareRecord {
        var r = ShareRecord(folderPath: session.path, title: "Maths", recipients: [], role: .viewer, note: "", options: ShareOptions())
        r.lastUpdated = lastUpdated
        return r
    }
    private func engine(_ fake: FakeWorkDriveClient, _ store: MemoryShareStore, _ svc: FakePackageService) -> ShareEngine {
        ShareEngine(client: fake, service: svc, store: store, now: { Date(timeIntervalSince1970: 1_800_000_000) }, sleep: { _ in })
    }
    private func run(_ e: ShareEngine, _ r: ShareRecord, control: TransferControl = TransferControl(), poster: Bool = false) async throws -> ShareRecord {
        var scan = ShareScanner.scan(folder: session, options: r.options)
        if poster { scan.addPoster(Data("jpeg bytes".utf8)) }
        return try await e.run(record: r, scan: scan, identity: identity, control: control, shouldPause: { false }, progress: { _ in })
    }

    // MARK: the words

    func testStateParsingAndWords() {
        XCTAssertEqual(RemoteCloudState.parse("canceled", ready: false), .canceled)
        XCTAssertEqual(RemoteCloudState.parse(nil, ready: true), .ready)
        XCTAssertEqual(RemoteCloudState.parse(nil, ready: false), .pending)
        XCTAssertEqual(RemoteCloudState.parse("nonsense", ready: true), .ready)
        XCTAssertEqual(RemoteCloudWords.line(.uploading, percent: 42, hasLiveCopy: false), "Uploading to the cloud \u{B7} 42%")
        XCTAssertEqual(RemoteCloudWords.line(.uploading, percent: 7, hasLiveCopy: true), "Updating the cloud copy \u{B7} 7%")
        XCTAssertEqual(RemoteCloudWords.line(.canceled, percent: nil, hasLiveCopy: false), "Upload canceled")
        XCTAssertEqual(RemoteCloudWords.line(.canceled, percent: nil, hasLiveCopy: true), "Update canceled")
        XCTAssertEqual(RemoteCloudWords.line(.stale, percent: nil, hasLiveCopy: false), "Upload didn\u{2019}t finish")
        XCTAssertEqual(RemoteCloudWords.line(.failed, percent: nil, hasLiveCopy: true), "Update didn\u{2019}t finish")
        XCTAssertNil(RemoteCloudWords.line(.ready, percent: nil, hasLiveCopy: true))
    }

    private func row(_ id: String, state: RemoteCloudState, ready: Bool, percent: Int? = nil, mine: Bool = true) -> LibraryRowInfo {
        LibraryRowInfo(id: id, title: "T", started: Date(timeIntervalSince1970: 0), ownerName: "Me", mine: mine, hasPackage: ready, canEdit: mine,
                       cloud: CloudInfo(key: "Maths", folderID: "f", ready: ready, size: 1, lengthSeconds: nil, updated: nil, versions: 0, state: state, percent: percent),
                       sharedCount: 0)
    }
    private func status(_ r: LibraryRowInfo, uploading: Double? = nil) -> CloudStatus {
        CloudMerge.status(row: r, uploading: uploading, problem: nil, changedSinceUpload: false, localVersions: 0, published: true, shared: false)
    }

    func testTheServersStateDecidesWhatTheMacShows() {
        let up = status(row("1", state: .uploading, ready: false, percent: 42))
        XCTAssertFalse(up.inCloud); XCTAssertEqual(up.presence, .uploading); XCTAssertEqual(up.uploading ?? 0, 0.42, accuracy: 0.001)
        let cancelled = status(row("1", state: .canceled, ready: false))
        XCTAssertFalse(cancelled.inCloud); XCTAssertEqual(cancelled.presence, .stopped); XCTAssertEqual(cancelled.label, "Upload canceled")
        XCTAssertEqual(cancelled.symbol, "exclamationmark.icloud")
        XCTAssertEqual(status(row("1", state: .stale, ready: false)).label, "Upload didn\u{2019}t finish")
        let updateCanceled = status(row("1", state: .canceled, ready: true))
        XCTAssertTrue(updateCanceled.inCloud, "the previous version stays live")
        XCTAssertEqual(updateCanceled.presence, .cloudAndMac); XCTAssertEqual(updateCanceled.attemptLine, "Update canceled")
        let ok = status(row("1", state: .ready, ready: true))
        XCTAssertNil(ok.attemptLine); XCTAssertEqual(ok.label, "In the cloud and on this Mac")
        // this Mac's own live progress wins over the service's number
        XCTAssertEqual(status(row("1", state: .uploading, ready: false, percent: 10), uploading: 0.9).uploading, 0.9)
    }

    func testOnlyReadyCopiesCountAsInTheCloud() {
        let up = status(row("1", state: .uploading, ready: false, percent: 5))
        let stopped = status(row("2", state: .failed, ready: false))
        let live = status(row("3", state: .canceled, ready: true))
        XCTAssertFalse(CloudPlace.inTheCloud.matches(up)); XCTAssertFalse(CloudPlace.inTheCloud.matches(stopped))
        XCTAssertTrue(CloudPlace.inTheCloud.matches(live))
    }

    func testStoppedCopiesOfferToTryAgainAndToDelete() {
        let s = status(row("1", state: .canceled, ready: false))
        let names = CloudRules.actions(for: s, context: CloudContext(signedIn: true, connected: true)).map(\.action)
        XCTAssertTrue(names.contains(.saveToCloud)); XCTAssertTrue(names.contains(.deleteEverywhere))
        XCTAssertFalse(names.contains(.removeFromMac), "nothing finished is in the cloud, so the Mac's copy is never freed")
    }

    func testRemoteRowsShowStoppedAndRunningUploadsToo() {
        let rows = [row("1", state: .canceled, ready: false), row("2", state: .uploading, ready: false, percent: 30), row("3", state: .pending, ready: false), row("4", state: .ready, ready: true)]
        let out = CloudMerge.remote(rows: rows, matched: [], hidden: [], uploading: [:])
        XCTAssertEqual(out.map(\.rowID), ["1", "2", "4"])
        XCTAssertEqual(out[0].status.presence, .stopped); XCTAssertEqual(out[1].status.presence, .uploading)
    }

    // MARK: the commit

    func testCommitNamesTheManifestTheMainVideoAndThePoster() {
        let files = [ShareFile(path: "greenroom-share.json", size: 50, hash: "x"), ShareFile(path: "T.mp4", size: 900, hash: "x"),
                     ShareFile(path: "T layers/screen.mp4", size: 5000, hash: "x"), ShareFile(path: "poster.jpg", size: 30, hash: "x"), ShareFile(path: "session.json", size: 3, hash: "x")]
        let ids = ["greenroom-share.json": "m", "T.mp4": "v", "poster.jpg": "p"]
        let c = CloudCommitRules.make(uploaded: files, ids: ids, folderID: "F", lengthSeconds: 60, title: "Maths")
        XCTAssertEqual(c.files, [CloudCommitFile(path: "greenroom-share.json", id: "m", size: 50), CloudCommitFile(path: "T.mp4", id: "v", size: 900),
                                 CloudCommitFile(path: "poster.jpg", id: "p", size: 30, poster: true)])
        XCTAssertEqual(c.size, 5983); XCTAssertEqual(c.fileCount, 5)
        let body = String(decoding: CarrierRules.commitBody(c), as: UTF8.self)
        XCTAssertTrue(body.contains("\"poster\":true")); XCTAssertTrue(body.contains("\"folderId\":\"F\""))
    }

    func testMainVideoPrefersAnExportThenBrowserFormatsAndNeverThePieces() {
        func f(_ p: String, _ n: Int64) -> ShareFile { ShareFile(path: p, size: n, hash: "") }
        XCTAssertEqual(CloudCommitRules.mainVideo(in: [f("Take 1.mp4", 900), f("Edited/Launch.mp4", 400), f("Take 1 layers/screen.mp4", 9000)])?.path, "Edited/Launch.mp4")
        XCTAssertEqual(CloudCommitRules.mainVideo(in: [f("Take.mov", 9000), f("Take.mp4", 10)])?.path, "Take.mp4")
        XCTAssertNil(CloudCommitRules.mainVideo(in: [f("camera.mov", 1), f("x layers/a.mp4", 1), f("notes.json", 1)]))
        XCTAssertNil(CloudCommitRules.mainVideo(in: [f("T voices/Ada.m4a", 1)]))
    }

    func testProgressIsToldOftenEnoughButNotAFlood() {
        let t = Date(timeIntervalSince1970: 1000)
        XCTAssertTrue(CloudProgressRules.shouldSend(lastAt: nil, lastPercent: nil, now: t, percent: 1))
        XCTAssertFalse(CloudProgressRules.shouldSend(lastAt: t, lastPercent: 10, now: t.addingTimeInterval(1), percent: 11), "too soon")
        XCTAssertFalse(CloudProgressRules.shouldSend(lastAt: t, lastPercent: 10, now: t.addingTimeInterval(60), percent: 10), "no change")
        XCTAssertTrue(CloudProgressRules.shouldSend(lastAt: t, lastPercent: 10, now: t.addingTimeInterval(6), percent: 11))
        XCTAssertEqual(CloudProgressRules.percent(done: 5, total: 10), 50); XCTAssertEqual(CloudProgressRules.percent(done: 50, total: 10), 100)
        XCTAssertEqual(CloudProgressRules.percent(done: 1, total: 0), 0)
    }

    // MARK: the engine tells the service

    func testVideoAndClipProgressIsPostedAtMostEveryFiveSecondsPlusTheLast() {
        let clock = Box(Date(timeIntervalSince1970: 1_000))
        let t = ProgressThrottle(now: { clock.value })
        var sent: [Int64] = []
        for i in 1...100 {
            clock.value = Date(timeIntervalSince1970: 1_000 + Double(i) * 0.2)
            if t.shouldSend(done: Int64(i), total: 100) { sent.append(Int64(i)) }
        }
        XCTAssertEqual(sent, [1, 26, 51, 76, 100])
        XCTAssertFalse(t.shouldSend(done: 100, total: 100), "the last one only once")
    }

    func testAnUploadBeginsThenCommitsWithThePosterAndNothingElseSaysReady() async throws {
        let fake = FakeWorkDriveClient(), store = MemoryShareStore(), svc = FakePackageService(drive: fake)
        _ = try await run(engine(fake, store, svc), record(), poster: true)
        XCTAssertEqual(svc.events.first, "begin"); XCTAssertEqual(svc.events.last, "commit")
        XCTAssertEqual(svc.events.filter { $0 == "commit" }.count, 1)
        let c = try XCTUnwrap(svc.commits.first)
        XCTAssertTrue(c.files.contains { $0.path == "greenroom-share.json" && !$0.id.isEmpty })
        XCTAssertTrue(c.files.contains { $0.path == "T.mp4" })
        XCTAssertTrue(c.files.contains { $0.path == "poster.jpg" && $0.poster })
        XCTAssertEqual(fake.uploadLog.filter { $0 == "poster.jpg" }.count, 1, "the poster is uploaded like any file")
    }

    func testACanceledFirstUploadIsForgottenOnBothSides() async throws {
        let fake = FakeWorkDriveClient(), store = MemoryShareStore(), svc = FakePackageService(drive: fake)
        let control = TransferControl(); control.cancel()
        do { _ = try await run(engine(fake, store, svc), record(), control: control); XCTFail("should be canceled") } catch { XCTAssertTrue(error is CancellationError) }
        XCTAssertTrue(svc.events.contains("cancel"))
        XCTAssertFalse(svc.events.contains("commit"))
        XCTAssertNil(store.records[session.path], "the record goes, so the session reads as on this Mac only")
    }

    func testACanceledUpdateKeepsTheRecordAndTheLiveCopy() async throws {
        let fake = FakeWorkDriveClient(), store = MemoryShareStore(), svc = FakePackageService(drive: fake)
        svc.cancelRemoves = false
        let done = try await run(engine(fake, store, svc), record())
        XCTAssertNotNil(done.lastUpdated)
        try Data("changed".utf8).write(to: session.appendingPathComponent("session.json"))
        let control = TransferControl(); control.cancel()
        do { _ = try await run(engine(fake, store, svc), done, control: control); XCTFail("should be canceled") } catch { XCTAssertTrue(error is CancellationError) }
        let kept = try XCTUnwrap(store.records[session.path])
        XCTAssertTrue(kept.stopped); XCTAssertFalse(kept.jobOpen)
        XCTAssertNotNil(kept.lastUpdated, "the previous finished version is still the live one")
        XCTAssertEqual(svc.events.filter { $0 == "commit" }.count, 1, "the canceled update never committed")
    }

    func testACommitTheServiceRefusesIsAnErrorNotAReadyCopy() async throws {
        let fake = FakeWorkDriveClient(), store = MemoryShareStore(), svc = FakePackageService(drive: fake)
        svc.commitFailure = .other("The upload is not complete in WorkDrive yet.")
        do { _ = try await run(engine(fake, store, svc), record()); XCTFail("should fail") } catch { XCTAssertEqual((error as? ShareProblem)?.message, "The upload is not complete in WorkDrive yet.") }
        let kept = try XCTUnwrap(store.records[session.path])
        XCTAssertNil(kept.lastUpdated, "never finished")
        XCTAssertNotNil(kept.lastProblem)
    }

    func testAFailureThatCannotBeRetriedIsToldToTheService() async throws {
        let fake = FakeWorkDriveClient(), store = MemoryShareStore(), svc = FakePackageService(drive: fake)
        fake.uploadFailures = [(name: "T.mp4", error: .storageFull(organization: false), times: 1)]
        do { _ = try await run(engine(fake, store, svc), record()); XCTFail("should stop") } catch {}
        XCTAssertTrue(svc.events.contains("begin")); XCTAssertTrue(svc.events.contains("fail")); XCTAssertFalse(svc.events.contains("commit"))
    }

    // MARK: the record is a cache of the service

    func testRecordsFollowTheServiceRows() {
        var gone = record(lastUpdated: Date()); gone.sessionID = "S9"; gone.remoteFolderID = "F"; gone.uploaded = [ShareFile(path: "a", size: 1, hash: "h")]
        var unfinished = record(lastUpdated: Date()); unfinished.folderPath = "/b"; unfinished.sessionID = "S2"
        var fine = record(lastUpdated: Date()); fine.folderPath = "/c"; fine.sessionID = "S3"
        var running = record(lastUpdated: nil); running.folderPath = "/d"; running.sessionID = "S4"; running.remoteFolderID = "F4"
        let rows = [row("S2", state: .canceled, ready: false), row("S3", state: .ready, ready: true)]
        let out = ShareReconcileRules.reconcile([gone, unfinished, fine, running], rows: rows, skipping: ["/d"])
        XCTAssertNil(out[0].sessionID); XCTAssertNil(out[0].remoteFolderID); XCTAssertTrue(out[0].uploaded.isEmpty); XCTAssertNil(out[0].lastUpdated)
        XCTAssertEqual(out[1].sessionID, "S2"); XCTAssertNil(out[1].lastUpdated, "finished is only believed while the service has a committed copy")
        XCTAssertEqual(out[2], fine)
        XCTAssertEqual(out[3], running, "a record with an upload running now is left alone")
        XCTAssertEqual(ShareReconcileRules.reconcile([gone], rows: nil), [gone], "no answer from the service, no change")
    }

    func testResumeOnlyWhatIsStillWanted() {
        var open = record(); open.jobOpen = true; open.sessionID = "S1"
        XCTAssertTrue(ShareReconcileRules.needsResume(open, rows: nil))
        XCTAssertTrue(ShareReconcileRules.needsResume(open, rows: [row("S1", state: .stale, ready: false)]))
        XCTAssertFalse(ShareReconcileRules.needsResume(open, rows: [row("S1", state: .canceled, ready: false)]), "canceled elsewhere: not resumed unasked")
        var stopped = open; stopped.stopped = true
        XCTAssertFalse(ShareReconcileRules.needsResume(stopped, rows: nil))
        XCTAssertFalse(ShareReconcileRules.needsResume(record(), rows: nil))
    }
}
