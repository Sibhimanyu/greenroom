import XCTest

/// An edit made while its recording is going to the cloud, a second Mac without the edit, and a video that was
/// already queued. All on the fake WorkDrive and throwaway folders.
@MainActor final class RoomShareWhileGoingTests: XCTestCase {
    /// Runs a closure after each save, so a test can act between two invitations.
    private final class HookedStore: ShareRecordStore {
        let inner = MemoryShareStore()
        var saved: ((ShareRecord) -> Void)?
        func load() -> [ShareRecord] { inner.load() }
        func save(_ record: ShareRecord) { inner.save(record); saved?(record) }
        func remove(folderPath: String) { inner.remove(folderPath: folderPath) }
    }

    private var session: URL!
    private var take: URL!
    private let fake = FakeWorkDriveClient()
    private let store = HookedStore()
    private lazy var service = FakePackageService(drive: fake)
    private lazy var engine = ShareEngine(client: fake, service: service, store: store,
                                          now: { Date(timeIntervalSince1970: 1_800_000_000) }, sleep: { _ in })
    private var roomsWereOn = false

    override func setUpWithError() throws {
        roomsWereOn = RoomShareEditedOnly.roomsOn
        RoomShareEditedOnly.roomsOn = true
        session = FileManager.default.temporaryDirectory.appendingPathComponent("going-\(UUID().uuidString)")
        take = session.appendingPathComponent("talk.mp4")
        try FileManager.default.createDirectory(at: session.appendingPathComponent("shared edit"), withIntermediateDirectories: true)
        try write("all of it, with the secret", "talk.mp4")
        try write(#"{"title":"Talk"}"#, "session.json")
    }

    override func tearDownWithError() throws {
        RoomShareEditedOnly.roomsOn = roomsWereOn
        try? FileManager.default.removeItem(at: session)
    }

    private func write(_ text: String, _ path: String) throws {
        try Data(text.utf8).write(to: session.appendingPathComponent(path))
    }

    private nonisolated func saveAnEdit(of take: URL) {
        var doc = RoomEditDocument()
        doc.apply { $0.changes.append(.init(id: UUID(), kind: .remove, spans: [.init(start: 1, end: 2)])) }
        try? JSONEncoder().encode(doc).write(to: RoomEditStore.url(for: take))
    }

    private var owed: Bool { FileManager.default.fileExists(atPath: RoomSender.owedMark(of: take).path) }

    private func record(_ people: [String] = ["kim@example.com"]) -> ShareRecord {
        ShareRecord(folderPath: session.path, title: "Talk", recipients: people, role: .viewer, note: "", options: ShareOptions())
    }

    private func send(_ record: ShareRecord, during: (@Sendable () -> Void)? = nil) async throws -> ShareRecord {
        try await engine.run(record: record, scan: ShareScanner.scan(folder: session, options: record.options),
                             identity: ShareIdentity(name: "Sam", zuid: "1", greenroomVersion: "1.0"),
                             control: TransferControl(), shouldPause: { false }, progress: { _ in during?() })
    }

    private func failure(_ record: ShareRecord, during: (@Sendable () -> Void)? = nil) async -> String? {
        do { _ = try await send(record, during: during); return nil }
        catch { return ShareProblemRules.map(error: error).message }
    }

    private var stored: ShareRecord { get throws { try XCTUnwrap(store.load().first) } }
    private var invited: [String] { service.shared.map(\.email) }

    private func makeTheEditedVideo() throws {
        try write("cut", "shared edit/talk edited.mp4")
        try? FileManager.default.removeItem(at: RoomSender.owedMark(of: take))
    }

    // MARK: an edit made while it uploads (F1)

    func testAnEditMadeWhileItUploadsIsNotPublishedAndNobodyIsInvited() async throws {
        let take = take!
        let why = await failure(record(), during: { self.saveAnEdit(of: take) })
        XCTAssertEqual(why, ShareEngine.editedWhileUploadingLine)
        XCTAssertEqual(service.commits.count, 0)
        XCTAssertEqual(invited, [])
        XCTAssertTrue(owed, "the edit is sent once it is made")
        // Somebody added meanwhile is invited with the edit, not before.
        var next = try stored
        next.recipients.append("lee@example.com")
        store.save(next)
        try makeTheEditedVideo()
        _ = try await send(try stored)
        XCTAssertEqual(service.commits.count, 1)
        XCTAssertEqual(invited, ["kim@example.com", "lee@example.com"])
        XCTAssertEqual(Set(fake.tree(try XCTUnwrap(try stored.remoteFolderID)).keys),
                       ["shared edit/talk edited.mp4", "greenroom-share.json"])
    }

    func testAnEditedVideoMadeAgainWhileTheFirstUploadsIsNotPublished() async throws {
        saveAnEdit(of: take)
        try makeTheEditedVideo()
        let edited = RoomSender.editedFile(of: take)
        let why = await failure(record(), during: { try? Data("cut again, shorter".utf8).write(to: edited) })
        XCTAssertEqual(why, ShareEngine.editedWhileUploadingLine)
        XCTAssertEqual(service.commits.count, 0)
        XCTAssertEqual(invited, [])
    }

    func testAnEditBetweenTwoInvitationsStopsTheRest() async throws {
        let take = take!
        store.saved = { [weak self] r in if r.sharedWith.count == 1 { self?.saveAnEdit(of: take) } }
        let why = await failure(record(["kim@example.com", "lee@example.com"]))
        XCTAssertEqual(why, ShareEngine.editedBeforeInvitingLine)
        XCTAssertEqual(invited, ["kim@example.com"])
        XCTAssertTrue(owed)
        XCTAssertNotNil(try stored.lastUpdated, "a copy is up")
        store.saved = nil
        try makeTheEditedVideo()
        _ = try await send(try stored)
        XCTAssertEqual(invited, ["kim@example.com", "lee@example.com"])
    }

    /// Carried on before the edited video is made: the recording is taken out, and nobody is invited to nothing.
    func testNobodyIsInvitedWhileTheEditedVideoIsNotReady() async throws {
        let take = take!
        _ = await failure(record(), during: { self.saveAnEdit(of: take) })
        let why = await failure(try stored)
        XCTAssertEqual(why, ShareEngine.editNotReadyLine)
        XCTAssertEqual(invited, [])
        XCTAssertEqual(Set(fake.tree(try XCTUnwrap(try stored.remoteFolderID)).keys), ["greenroom-share.json"])
        try makeTheEditedVideo()
        _ = try await send(try stored)
        XCTAssertEqual(invited, ["kim@example.com"])
    }

    func testRoomsOffAnEditMadeWhileItUploadsChangesNothing() async throws {
        RoomShareEditedOnly.roomsOn = false
        let take = take!
        let done = try await send(record(), during: { self.saveAnEdit(of: take) })
        XCTAssertEqual(service.commits.count, 1)
        XCTAssertEqual(invited, ["kim@example.com"])
        XCTAssertFalse(owed)
        XCTAssertNotNil(fake.tree(try XCTUnwrap(done.remoteFolderID))["talk.mp4"])
    }

    // MARK: a second Mac, or a copy of the folder, without the edit (F7b)

    /// The cloud copy holds the edit; this folder is then as another Mac has it: no edit, no edited video, no mark.
    private func sendTheEditThenForgetIt(video: Bool = true) async throws -> ShareRecord {
        saveAnEdit(of: take)
        if video { try makeTheEditedVideo() }
        // A copy that never had a video is not finished (n2-V17, 3).
        if video { _ = try await send(record([])) } else { _ = await failure(record([])) }
        let first = try stored
        try FileManager.default.removeItem(at: session.appendingPathComponent("shared edit"))
        try FileManager.default.removeItem(at: RoomEditStore.url(for: take))
        store.inner.records = [:]
        var there = record([])
        there.sessionID = first.sessionID
        return there
    }

    func testAFolderWithoutTheEditDoesNotPutTheRecordingBesideIt() async throws {
        for video in [true, false] {
            let there = try await sendTheEditThenForgetIt(video: video)
            let folder = try XCTUnwrap(fake.nodes.first { $0.value.item.name == session.lastPathComponent }?.key)
            let before = fake.tree(folder), commits = service.commits.count
            let why = await failure(there)
            XCTAssertEqual(why, ShareEngine.editIsElsewhereLine)
            XCTAssertEqual(fake.tree(folder), before)
            XCTAssertEqual(service.commits.count, commits)
            XCTAssertEqual(fake.trashed, [])
            fake.nodes[folder] = nil
            store.inner.records = [:]
            try FileManager.default.createDirectory(at: session.appendingPathComponent("shared edit"), withIntermediateDirectories: true)
        }
    }

    func testRoomsOffAFolderWithoutTheEditGoesAsBefore() async throws {
        let there = try await sendTheEditThenForgetIt()
        RoomShareEditedOnly.roomsOn = false
        let done = try await send(there)
        XCTAssertNotNil(fake.tree(try XCTUnwrap(done.remoteFolderID))["talk.mp4"])
    }

    // MARK: a video that was already queued

    private func queued() throws -> RenderUploadJob {
        try write("made before the edit, with the secret", "out.mp4")
        return RenderUploadJob(sessionID: "S1", folder: session.path, file: session.appendingPathComponent("out.mp4").path,
                               title: "Talk", remoteName: "out.mp4", size: 1)
    }

    private func sendQueued(_ job: RenderUploadJob, _ direct: FakeDirectService,
                            save: @Sendable (RenderUploadJob) -> Void = { _ in }) async throws -> Bool {
        do {
            _ = try await DirectEditor.sendQueued(job, client: fake, service: direct, save: save)
            return true
        } catch is QueuedVideoHeld { return false }
    }

    func testAQueuedVideoIsNotSentAfterAnEdit() async throws {
        let direct = try await FakeDirectService(drive: fake)
        let job = try queued()
        saveAnEdit(of: take)
        let sent = try await sendQueued(job, direct)
        XCTAssertFalse(sent)
        XCTAssertEqual(direct.created, [])
        XCTAssertTrue(direct.committed.isEmpty)
        XCTAssertEqual(fake.tree(direct.renders), [:])
    }

    func testAQueuedVideoIsNotPublishedWhenEditedWhileItGoes() async throws {
        let direct = try await FakeDirectService(drive: fake)
        let take = take!
        let sent = try await sendQueued(try queued(), direct, save: { if $0.stage == .uploaded { self.saveAnEdit(of: take) } })
        XCTAssertFalse(sent)
        XCTAssertTrue(direct.committed.isEmpty)
    }

    func testAQueuedVideoOfARecordingNotEditedGoes() async throws {
        let direct = try await FakeDirectService(drive: fake)
        let sent = try await sendQueued(try queued(), direct)
        XCTAssertTrue(sent)
        XCTAssertEqual(direct.committed.count, 1)
    }

    func testRoomsOffAQueuedVideoGoesAsBefore() async throws {
        RoomShareEditedOnly.roomsOn = false
        let direct = try await FakeDirectService(drive: fake)
        saveAnEdit(of: take)
        let sent = try await sendQueued(try queued(), direct)
        XCTAssertTrue(sent)
        XCTAssertEqual(direct.committed.count, 1)
    }
}
