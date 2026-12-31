import XCTest

/// The review of the sending work (n2-V17): the real engine on the fake WorkDrive, real files in temporary folders.
@MainActor final class RoomSendReviewTests: XCTestCase {
    private final class Engine: RoomSendBackend {
        let drive = FakeWorkDriveClient()
        let store = MemoryShareStore()
        lazy var service = FakePackageService(drive: drive)
        private var job: Task<Void, Never>?
        var problems: [String] = []
        var renders = 0
        var renderFails = false
        var signedIn = true
        var account: String? = "one"
        var connection = RoomSendConnection.connected
        var anyoneOffered = false

        func start(_ folder: String) {
            guard job == nil, var record = self.record(for: folder) else { return }
            (record.jobOpen, record.stopped, record.lastProblem) = (true, false, nil)
            store.save(record)
            let engine = ShareEngine(client: drive, service: service, store: store, sleep: { _ in })
            let scan = ShareScanner.scan(folder: URL(fileURLWithPath: folder), options: record.options)
            job = Task { [weak self] in
                do {
                    _ = try await engine.run(record: record, scan: scan,
                                             identity: ShareIdentity(name: "Sam", zuid: "1", greenroomVersion: "1.0"),
                                             control: TransferControl(), shouldPause: { false }) { _ in }
                } catch { self?.problems.append(ShareProblemRules.map(error: error).message) }
                self?.job = nil
            }
        }
        func idle() async { while let going = job { await going.value } }
        func refreshConnection() {}
        func connect() {}
        func record(for folder: String) -> ShareRecord? { store.load().first { $0.folderPath == folder } }
        func uploading(_ folder: String) -> Double? { nil }
        func problem(_ folder: String) -> String? { nil }
        func share(folder: URL, title: String, length: Double?, emails: [String]) {
            var record = self.record(for: folder.path)
                ?? ShareRecord(folderPath: folder.path, title: title, recipients: [], role: .viewer, note: "", options: ShareOptions())
            record.recipients += emails.filter { !record.recipients.contains($0) }
            store.save(record)
            start(folder.path)
        }
        func remove(_ email: String, folder: String) {}
        func turnOff(folder: String) {}
        func link(sessionID: String) -> String? { nil }
        func isEdited(_ file: URL) -> Bool { RoomEditRender.hasEdit(take: file) }
        func writeEdit(of file: URL, to destination: URL) async throws {
            struct Broken: Error {}
            renders += 1
            if renderFails { throw Broken() }
            try Data("cut \(RoomEditRender.rooms(for: file).changes.count)".utf8).write(to: destination)
        }
        func whenIdle(_ folder: String) async { await idle() }
        func update(folder: String) async -> Bool {
            await idle(); start(folder)
            return record(for: folder)?.jobOpen == true
        }
        func playEdit(folder: String) async { await idle() }
        func anyoneOn(sessionID: String) async throws -> String { "" }
        func anyoneOff(sessionID: String) async throws {}
        func watchers(folder: String) -> (emails: Set<String>, web: Int?) { ([], 0) }
        func stopSharing(folder: String) async throws {}
        func rename(folder: URL, to name: String) {}
    }

    private var roomsWereOn = false
    override func setUp() async throws { roomsWereOn = RoomShareEditedOnly.roomsOn; RoomShareEditedOnly.roomsOn = true }
    override func tearDown() async throws { RoomShareEditedOnly.roomsOn = roomsWereOn }

    private let engine = Engine()
    private lazy var sender = sending()

    private func sending() -> RoomSender {
        let made = RoomSender { [engine] in engine }
        made.settle = 0
        return made
    }

    private func session() throws -> (folder: URL, take: URL) {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("review-\(UUID().uuidString)")
        let folder = root.appendingPathComponent("Hall")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let take = folder.appendingPathComponent("talk.mp4")
        try Data("all of it, with the secret".utf8).write(to: take)
        return (folder, take)
    }

    private func cut(_ take: URL, _ n: Int = 1) throws {
        var doc = RoomEditDocument()
        for i in 0..<n {
            doc.apply { $0.changes.append(.init(id: UUID(), kind: .remove, spans: [.init(start: Double(i), end: Double(i) + 0.5)])) }
        }
        try JSONEncoder().encode(doc).write(to: RoomEditStore.url(for: take))
    }

    private func subject(_ take: URL, others: Int = 0) -> RoomSender.Subject {
        .init(file: take, name: "Talk", length: 40, others: others, received: false)
    }

    private func there(_ folder: URL) throws -> [String: String] {
        let record = try XCTUnwrap(engine.record(for: folder.path))
        return engine.drive.tree(try XCTUnwrap(record.remoteFolderID))
            .filter { $0.key != ShareManifest.fileName }.mapValues { String(decoding: $0, as: UTF8.self) }
    }

    private func settle(_ one: RoomSender? = nil) async {
        await (one ?? sender).settled()
        await engine.idle()
        for _ in 0..<100 { await Task.yield() }
    }

    private func shareEdited() async throws -> (folder: URL, take: URL) {
        let made = try session()
        try cut(made.take)
        sender.open(subject(made.take))
        sender.add("kim@example.com")
        await settle()
        XCTAssertEqual(try there(made.folder), ["shared edit/talk edited.mp4": "cut 1"])
        return made
    }

    private func secondRecording(_ folder: URL) throws -> URL {
        let second = folder.appendingPathComponent("talk 2.mp4")
        try Data("second".utf8).write(to: second)
        return second
    }

    // MARK: 1

    func testALaterHideStillReachesTheLinkAfterASecondRecordingLands() async throws {
        let (folder, take) = try await shareEdited()
        let second = try secondRecording(folder)
        try cut(take, 2)
        sender.owe(subject(take, others: 1))
        sender.edited(subject(take, others: 1))
        await settle()
        XCTAssertEqual(try there(folder), ["shared edit/talk edited.mp4": "cut 2"])
        sender.open(subject(take, others: 1))
        XCTAssertEqual(sender.card?.stage, .ready)
        XCTAssertNil(sender.linkNote(subject(take, others: 1)))
        sender.add("lee@example.com")
        await settle()
        XCTAssertEqual(engine.service.shared.map(\.email), ["kim@example.com", "lee@example.com"])
        sender.open(subject(second, others: 1))
        XCTAssertEqual(sender.card?.stage, .blocked(RoomSender.otherRecordingWords))
        XCTAssertNil(sender.linkNote(subject(second, others: 1)))
    }

    // MARK: 2

    func testTheRecordingLeftCanBeSentOnceTheDeletedOnesVideoIsOffTheCopy() async throws {
        let (folder, take) = try await shareEdited()
        let second = try secondRecording(folder)
        guard case .files(let files) = RoomSessions.removal(of: take, others: [second], clipExports: { _ in [] })
        else { return XCTFail("one of two") }
        for file in files { try FileManager.default.removeItem(at: file) }
        sender.forget(take)
        sender.open(subject(second))
        XCTAssertEqual(sender.card?.stage, .ready)
        sender.add("lee@example.com")
        await settle()
        XCTAssertEqual(try there(folder), ["talk 2.mp4": "second"])
        XCTAssertEqual(engine.service.shared.map(\.email), ["kim@example.com", "lee@example.com"])
        XCTAssertEqual(engine.record(for: folder.path)?.jobOpen, false)
        XCTAssertFalse(RoomShareEditedOnly.cloudIsEditedOnly(folder))
    }

    func testARenamedRecordingFileNeverTakesTheFolderBackToOrdinary() async throws {
        let (folder, take) = try await shareEdited()
        // The same recording under another name, its edit left behind or gone.
        let renamed = folder.appendingPathComponent("renamed.mp4")
        try FileManager.default.moveItem(at: take, to: renamed)
        for left in [RoomEditStore.url(for: take), RoomSender.editedFile(of: take)] {
            try FileManager.default.removeItem(at: left)
        }
        engine.start(folder.path)
        await engine.idle()
        XCTAssertNil(try there(folder)["renamed.mp4"], "it holds what was cut")
        XCTAssertTrue(RoomShareEditedOnly.cloudIsEditedOnly(folder))
        sender.open(subject(renamed))
        XCTAssertEqual(sender.card?.stage, .blocked(RoomShareEditedOnly.goneLine))
    }

    // MARK: 3

    func testAnEditMadeBeforeTheCopyExistsIsMadeAndACopyWithoutAVideoIsNotFinished() async throws {
        let (folder, take) = try session()
        try cut(take)
        sender.owe(subject(take))
        engine.share(folder: folder, title: "Talk", length: 40, emails: [])
        await engine.idle()
        XCTAssertEqual(try there(folder), [:])
        XCTAssertEqual(engine.record(for: folder.path)?.jobOpen, true, "not finished")
        XCTAssertEqual(engine.problems, [ShareEngine.noVideoYetLine])
        XCTAssertEqual(RoomSessionsScan.owing([folder]).count, 1)
        XCTAssertEqual(RoomSessionsScan.scan([folder], isRecording: { $0.pathExtension == "mp4" }).owed.map(\.lastPathComponent),
                       ["talk.mp4"])
        sender.resume(subject(take))
        await settle()
        XCTAssertEqual(try there(folder), ["shared edit/talk edited.mp4": "cut 1"])
        XCTAssertEqual(engine.record(for: folder.path)?.jobOpen, false)
        XCTAssertEqual(engine.renders, 1)
    }

    // MARK: 4

    func testARenameThatChangesOnlyLetterCaseKeepsTheLink() throws {
        let (folder, _) = try session()
        let lower = folder.deletingLastPathComponent().appendingPathComponent("hall")
        var record = ShareRecord(folderPath: folder.path, title: "T", recipients: [], role: .viewer, note: "", options: ShareOptions())
        record.sessionID = "7"
        XCTAssertNil(RoomSender.adoptable("7", among: [record], to: lower.path), "nothing was renamed")
        try FileManager.default.moveItem(at: folder, to: lower)
        XCTAssertNotNil(RoomSender.adoptable("7", among: [record], to: lower.path))
    }

    // MARK: 5

    func testARefusedQueuedVideoSaysWhatIsTrueAndOffersNoRetry() throws {
        XCTAssertFalse(DirectEditor.queuedHeldLine.contains("may show"), "it may have been made after the edit")
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent("App/Share/ShareController.swift"), encoding: .utf8)
        XCTAssertTrue(text.contains("refusedForGood(item, reason: DirectEditor.queuedHeldLine"))
    }

    // MARK: 6

    func testAnEditThatCouldNotBeMadeWaitsForAPressOrANewChange() async throws {
        let (folder, take) = try await shareEdited()
        engine.renderFails = true
        try cut(take, 2)
        sender.owe(subject(take))
        sender.edited(subject(take))
        await settle()
        XCTAssertEqual(engine.renders, 2)
        for _ in 0..<3 { sender.resume(subject(take)); await settle() }
        XCTAssertEqual(engine.renders, 2, "not again by itself")
        sender.open(subject(take))
        XCTAssertNotNil(sender.card?.problem)
        XCTAssertEqual(sender.card?.offersEdit, true)
        try await Task.sleep(nanoseconds: 20_000_000)
        engine.renderFails = false
        try cut(take, 3)
        sender.resume(subject(take))
        await settle()
        XCTAssertEqual(try there(folder), ["shared edit/talk edited.mp4": "cut 3"])
    }

    func testPeopleWaitingForAnEditThatFailedHaveAButton() async throws {
        let (folder, take) = try session()
        try cut(take)
        engine.renderFails = true
        sender.open(subject(take))
        sender.add("kim@example.com")
        await settle()
        XCTAssertEqual(sender.card?.offersEdit, true)
        engine.renderFails = false
        sender.sendEdit()
        await settle()
        XCTAssertEqual(try there(folder), ["shared edit/talk edited.mp4": "cut 1"])
        XCTAssertEqual(engine.service.shared.map(\.email), ["kim@example.com"])
    }
}

/// Send pressed before sharing has been heard from (`RoomSender.lookThenSend`).
@MainActor final class RoomSendUnknownTests: XCTestCase {
    private let cloud = RoomSendStandIn()
    private var warned: [String] = []
    private var sender: RoomSender!
    private let subject = RoomSender.Subject(file: URL(fileURLWithPath: "/tmp/room-send-unknown/talk.mp4"), name: "Monday",
                                             length: 40, others: 0, received: false)

    override func setUp() async throws {
        cloud.connection = .unknown
        sender = RoomSender { [cloud] in cloud }
        sender.warn = { [unowned self] in warned.append($0) }
        sender.subject = subject
    }

    private func press() async {
        sender.add("maya@example.com")
        XCTAssertTrue(cloud.shared.isEmpty, "not asked yet is not ready")
        XCTAssertEqual(sender.card?.progress, "Checking your connection\u{2026}")
        for _ in 0..<500 where !sender.looking.isEmpty { try? await Task.sleep(nanoseconds: 2_000_000) }
    }

    func testNoAnswerSendsNothingAndSaysSo() async {
        await press()
        XCTAssertTrue(cloud.shared.isEmpty)
        XCTAssertEqual(sender.card?.problem, "No internet, so nothing was sent. Press Send again when you\u{2019}re back.")
        XCTAssertEqual(sender.card?.people, [])
    }

    func testAnAnswerSends() async {
        cloud.found = (.connected, nil)
        await press()
        XCTAssertEqual(cloud.shared.map(\.emails), [["maya@example.com"]])
        XCTAssertNil(sender.card?.problem)
    }

    func testAnotherReasonIsSaid() async {
        cloud.found = (.unknown, "Zoho is having trouble right now.")
        await press()
        XCTAssertTrue(cloud.shared.isEmpty)
        XCTAssertEqual(sender.card?.problem, "Nothing was sent. Zoho is having trouble right now.")
    }

    func testNotConnectedShowsTheCardsOwnStage() async {
        cloud.found = (.notConnected, nil)
        await press()
        XCTAssertTrue(cloud.shared.isEmpty)
        XCTAssertEqual(sender.card?.stage, .connect(waiting: false))
    }

    func testASlowAnswerIsNotWaitedForAndASecondPressDoesNotAskTwice() async {
        cloud.found = (.connected, nil)
        cloud.lookTakes = 60_000_000_000
        sender.lookLimit = 50_000_000
        sender.add("maya@example.com")
        await press()
        XCTAssertEqual(cloud.looks, 1)
        XCTAssertTrue(cloud.shared.isEmpty)
        XCTAssertEqual(sender.card?.problem, RoomSender.offlineWords)
    }

    func testACardClosedMeanwhileIsStillTold() async {
        sender.add("maya@example.com")
        sender.close()
        for _ in 0..<500 where !sender.looking.isEmpty { try? await Task.sleep(nanoseconds: 2_000_000) }
        XCTAssertEqual(warned, ["\u{201C}Monday\u{201D}: " + RoomSender.offlineWords])
    }
}
