import XCTest

/// A link that follows an edit through a quit, a cancel, a failure and a moved folder (n2-R1: F2, F3, F6, F9, F10).
/// Sharing is stood in for; the files are real ones in a temporary folder.
@MainActor final class RoomSendFollowsTests: XCTestCase {

    /// Sharing as the engine leaves its record: what is uploaded is what is on disk when the copy finishes.
    private final class Cloud: RoomSendBackend {
        enum End { case finishes, fails, cancelled }
        var signedIn = true
        var account: String? = "one"
        var connection = RoomSendConnection.connected
        var anyoneOffered = false
        var edited = true
        var records: [String: ShareRecord] = [:]
        var end = End.finishes
        /// The quit: the send is accepted and nothing ever comes of it.
        var quits = false
        var steps: [String] = []
        var renderError: Error?
        var on: [String] = []
        var off: [String] = []
        var offFails = false

        func refreshConnection() {}
        func connect() {}
        func record(for folder: String) -> ShareRecord? { records[folder] }
        func uploading(_ folder: String) -> Double? { nil }
        func problem(_ folder: String) -> String? { nil }
        func share(folder: URL, title: String, length: Double?, emails: [String]) {
            steps.append("share")
            var record = records[folder.path] ?? ShareRecord(folderPath: folder.path, title: title, recipients: [],
                                                             role: .viewer, note: "", options: ShareOptions())
            record.recipients += emails.filter { !record.recipients.contains($0) }
            record.sessionID = "7"
            record.jobOpen = true
            record.stopped = false
            records[folder.path] = record
        }
        func remove(_ email: String, folder: String) {}
        func turnOff(folder: String) {}
        func link(sessionID: String) -> String? { "https://example.test/session/?id=" + sessionID }
        func isEdited(_ file: URL) -> Bool { edited }
        func writeEdit(of file: URL, to destination: URL) async throws {
            steps.append("render")
            if let renderError { throw renderError }
            try Data("edited".utf8).write(to: destination)
        }
        func whenIdle(_ folder: String) async {
            guard !quits, var record = records[folder], record.jobOpen, !record.stopped, record.lastProblem == nil else { return }
            switch end {
            case .finishes:
                record.jobOpen = false
                record.lastUpdated = Date()
                record.uploaded = [Self.file(in: URL(fileURLWithPath: folder))]
            case .fails: record.lastProblem = "No internet connection."
            case .cancelled: (record.jobOpen, record.stopped) = (false, true)
            }
            records[folder] = record
        }
        func update(folder: String) async -> Bool {
            steps.append("update")
            guard !quits else { return true }
            records[folder]?.jobOpen = true
            records[folder]?.stopped = false
            records[folder]?.lastProblem = nil
            return true
        }
        func playEdit(folder: String) async { await whenIdle(folder) }
        func watchers(folder: String) -> (emails: Set<String>, web: Int?) { ([], 0) }
        func stopSharing(folder: String) async throws {}
        func rename(folder: URL, to name: String) {}
        func adopt(session: String, folder: String) -> Bool {
            guard records[folder] == nil, let old = RoomSender.adoptable(session, among: Array(records.values), to: folder)
            else { return false }
            var moved = old
            moved.folderPath = folder
            records[old.folderPath] = nil
            records[folder] = moved
            return true
        }
        func anyoneOn(sessionID: String) async throws -> String {
            on.append(sessionID)
            return "https://example.test/watch/#token"
        }
        func anyoneOff(sessionID: String) async throws {
            struct Offline: Error {}
            if offFails { throw Offline() }
            off.append(sessionID)
        }

        /// The edited video as the engine lists it, or the recording when there is none.
        static func file(in folder: URL) -> ShareFile {
            var url = folder.appendingPathComponent("shared edit/talk edited.mp4"), path = "shared edit/talk edited.mp4"
            if !FileManager.default.fileExists(atPath: url.path) { (url, path) = (folder.appendingPathComponent("talk.mp4"), "talk.mp4") }
            let size = Int64((try? Data(contentsOf: url).count) ?? 0)
            return ShareFile(path: path, size: size, hash: ShareScanner.hash(url, size: size))
        }
    }

    private let cloud = Cloud()
    private lazy var sender = sending()
    private let reassurance = "The original stays on this Mac"

    private func sending() -> RoomSender {
        let made = RoomSender { [cloud] in cloud }
        made.settle = 0
        return made
    }

    private func onDisk() throws -> RoomSender.Subject {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("RoomSendFollows-\(UUID().uuidString)")
        let home = root.appendingPathComponent("Hall")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let take = home.appendingPathComponent("talk.mp4")
        try Data("original".utf8).write(to: take)
        return .init(file: take, name: "Monday", length: 40, others: 0, received: false)
    }

    /// The recording as it was made is in the cloud, and somebody may have it.
    private func sent(_ subject: RoomSender.Subject, to people: [String] = ["maya@example.com"]) {
        var record = ShareRecord(folderPath: subject.folder, title: subject.name, recipients: people, role: .viewer,
                                 note: "", options: ShareOptions())
        record.sharedWith = people
        record.sessionID = "7"
        record.lastUpdated = Date()
        record.uploaded = [Cloud.file(in: URL(fileURLWithPath: subject.folder))]
        cloud.records[subject.folder] = record
    }

    private var updates: Int { cloud.steps.filter { $0 == "update" }.count }

    private func assertStillOwed(_ sender: RoomSender, file: StaticString = #filePath, line: UInt = #line) {
        let note = sender.card?.note ?? ""
        XCTAssertFalse(note.contains(reassurance), note, file: file, line: line)
        XCTAssertTrue(note.contains("still sees the earlier version"), note, file: file, line: line)
    }

    // MARK: F2

    func testAQuitAfterTheEditedVideoIsMadeStillSendsItNextTime() async throws {
        let subject = try onDisk()
        sent(subject)
        cloud.quits = true
        sender.edited(subject)
        await sender.settled()
        cloud.quits = false
        let next = sending()
        next.open(subject)
        assertStillOwed(next)
        next.resume(subject)
        await next.settled()
        XCTAssertEqual(updates, 2)
        XCTAssertTrue(try XCTUnwrap(next.card?.note).contains(reassurance), "the cloud holds it now")
        next.resume(subject)
        await next.settled()
        XCTAssertEqual(updates, 2, "nothing is owed any more")
    }

    func testACancelIsNotUndoneByItselfAndTheCardOffersTheEdit() async throws {
        let subject = try onDisk()
        sent(subject)
        cloud.end = .cancelled
        sender.edited(subject)
        await sender.settled()
        let next = sending()
        next.open(subject)
        next.resume(subject)
        await next.settled()
        XCTAssertEqual(updates, 1, "not by itself")
        assertStillOwed(next)
        XCTAssertTrue(try XCTUnwrap(next.card?.note).contains("You stopped the copy"))
        XCTAssertEqual(next.card?.offersEdit, true)
        cloud.end = .finishes
        next.sendEdit()
        await next.settled()
        XCTAssertEqual(updates, 2)
        XCTAssertEqual(next.card?.offersEdit, false)
        XCTAssertTrue(try XCTUnwrap(next.card?.note).contains(reassurance))
    }

    func testACancelWhileTheEditWaitsForAnEarlierCopyDoesNotStartAnother() async throws {
        let subject = try onDisk()
        sent(subject)
        cloud.records[subject.folder]?.jobOpen = true
        cloud.end = .cancelled
        sender.open(subject)
        sender.edited(subject)
        await sender.settled()
        XCTAssertEqual(updates, 0)
        assertStillOwed(sender)
        XCTAssertEqual(sender.card?.offersEdit, true)
    }

    func testAFailedCopyKeepsSayingPeopleSeeTheEarlierVersion() async throws {
        let subject = try onDisk()
        sent(subject)
        cloud.end = .fails
        sender.open(subject)
        sender.edited(subject)
        await sender.settled()
        assertStillOwed(sender)
        XCTAssertEqual(sender.card?.offersEdit, true)
    }

    func testAnyoneIsNotTurnedOnWhileTheCloudStillHoldsTheOriginal() async throws {
        let subject = try onDisk()
        sent(subject)
        cloud.anyoneOffered = true
        cloud.end = .cancelled
        sender.open(subject)
        sender.edited(subject)
        await sender.settled()
        sender.setAnyone(true)
        await sender.settled()
        XCTAssertEqual(cloud.on, [])
    }

    func testACancelWithPeopleStillWaitingDoesNotSendThemByItself() async throws {
        let subject = try onDisk()
        sent(subject)
        cloud.records[subject.folder]?.jobOpen = true
        cloud.end = .cancelled
        sender.open(subject)
        sender.add("arun@example.com")
        await sender.settled()
        XCTAssertEqual(cloud.steps, ["render"])
        let next = sending()
        next.open(subject)
        next.resume(subject)
        await next.settled()
        XCTAssertEqual(cloud.steps, ["render"], "nothing by itself")
        XCTAssertEqual(next.card?.people.map(\.state), ["Can watch", "Not added yet"])
        cloud.end = .finishes
        next.sendEdit()
        await next.settled()
        XCTAssertEqual(cloud.records[subject.folder]?.recipients, ["maya@example.com", "arun@example.com"])
    }

    // MARK: F3

    func testACloudCopyNobodyWasInvitedToFromHereStillGetsTheEdit() async throws {
        let subject = try onDisk()
        sent(subject, to: [])
        sender.owe(subject)
        XCTAssertTrue(RoomSender.isBehind(subject.file))
        sender.edited(subject)
        await sender.settled()
        XCTAssertEqual(updates, 1)
    }

    // MARK: F6

    func testAMovedFolderKeepsItsLink() async throws {
        let subject = try onDisk()
        sent(subject)
        sender.open(subject)
        let moved = URL(fileURLWithPath: subject.folder).deletingLastPathComponent().appendingPathComponent("Assembly")
        try FileManager.default.moveItem(atPath: subject.folder, toPath: moved.path)
        let renamed = RoomSender.Subject(file: moved.appendingPathComponent("talk.mp4"), name: "Monday", length: 40,
                                         others: 0, received: false)
        let next = sending()
        next.open(renamed)
        XCTAssertEqual(next.card?.people.map(\.email), ["maya@example.com"])
        next.edited(renamed)
        await next.settled()
        XCTAssertEqual(updates, 1)
    }

    func testARecordIsTakenOnlyWhenTheIdMatchesAndTheOldFolderIsReallyGone() throws {
        let subject = try onDisk()
        let root = URL(fileURLWithPath: subject.folder).deletingLastPathComponent()
        var record = ShareRecord(folderPath: root.appendingPathComponent("Old").path, title: "t", recipients: [],
                                 role: .viewer, note: "", options: ShareOptions())
        record.sessionID = "7"
        XCTAssertNotNil(RoomSender.adoptable("7", among: [record], to: subject.folder))
        XCTAssertNil(RoomSender.adoptable("8", among: [record], to: subject.folder))
        record.folderPath = subject.folder + "/nothing"
        try FileManager.default.createDirectory(atPath: record.folderPath, withIntermediateDirectories: true)
        XCTAssertNil(RoomSender.adoptable("7", among: [record], to: subject.folder), "the old folder is still there")
        // An unplugged drive takes the folder around it too.
        record.folderPath = "/Volumes/NotPluggedIn-\(UUID().uuidString)/Hall"
        XCTAssertNil(RoomSender.adoptable("7", among: [record], to: subject.folder), "not gone: not connected")
    }

    // MARK: A record that moves with its folder, on disk

    private nonisolated func kept(_ path: String, _ session: String) -> ShareRecord {
        var record = ShareRecord(folderPath: path, title: "t", recipients: ["maya@example.com"], role: .viewer, note: "",
                                 options: ShareOptions())
        record.sessionID = session
        return record
    }

    func testARecordIsMovedOnlyFromWhereItIsToWhereThereIsNone() {
        let all = [kept("/a/old", "1"), kept("/a/other", "2")]
        let moved = ShareStatusRules.moved(all, from: "/a/old", to: "/a/new")
        XCTAssertEqual(moved?.map(\.folderPath), ["/a/new", "/a/other"])
        XCTAssertEqual(moved?.first?.recipients, ["maya@example.com"])
        XCTAssertNil(ShareStatusRules.moved(all, from: "/a/gone", to: "/a/new"))
        XCTAssertNil(ShareStatusRules.moved(all, from: "/a/old", to: "/a/other"))
    }

    func testMovingARecordLosesNothingSavedAtTheSameMoment() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("RoomSendMove-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        let store = FileShareStore(url: home.appendingPathComponent("shares.json"))
        store.save(kept("/a/old", "1"))
        DispatchQueue.concurrentPerform(iterations: 60) { n in
            if n == 30 { XCTAssertTrue(store.move(folderPath: "/a/old", to: "/a/new")) }
            else { store.save(self.kept("/b/\(n)", "\(n)")) }
        }
        XCTAssertEqual(store.load().count, 60)
        XCTAssertTrue(store.load().contains { $0.folderPath == "/a/new" && $0.sessionID == "1" })
        XCTAssertFalse(store.move(folderPath: "/a/old", to: "/a/newer"))
    }

    // MARK: F9 and F10

    /// Nothing can be written beside the recording: a file sits where the folder for it would go.
    private func unwritable(_ subject: RoomSender.Subject) throws {
        try Data().write(to: URL(fileURLWithPath: subject.folder).appendingPathComponent("shared edit"))
    }

    func testAnyoneWhoseMarkCannotBeKeptIsTurnedBackOff() async throws {
        let subject = try onDisk()
        sent(subject)
        try unwritable(subject)
        cloud.anyoneOffered = true
        // The recording as it is: nothing to make first.
        cloud.edited = false
        sender.open(subject)
        sender.setAnyone(true)
        await sender.settled()
        XCTAssertEqual(cloud.on, ["7"])
        XCTAssertEqual(cloud.off, ["7"])
        XCTAssertEqual(sender.card?.anyone?.on, false)
    }

    func testAnyoneThatCanNeitherBeKeptNorTurnedOffShowsAsOn() async throws {
        let subject = try onDisk()
        sent(subject)
        try unwritable(subject)
        cloud.anyoneOffered = true
        cloud.offFails = true
        cloud.edited = false
        sender.open(subject)
        sender.setAnyone(true)
        await sender.settled()
        XCTAssertEqual(sender.card?.anyone?.on, true)
        XCTAssertEqual(sender.card?.problem, "Could not turn it off. Try again.")
        cloud.offFails = false
        sender.setAnyone(false)
        await sender.settled()
        XCTAssertEqual(cloud.off, ["7"])
        XCTAssertEqual(sender.card?.anyone?.on, false)
    }

    func testPeopleWaitingWhoCannotBeKeptAreSaid() throws {
        let subject = try onDisk()
        try unwritable(subject)
        sender.open(subject)
        sender.add("maya@example.com")
        XCTAssertTrue(try XCTUnwrap(sender.card?.problem).contains("could not be kept"))
    }

    // MARK: What the card says before anything is pressed

    func testAFolderOfSeveralRecordingsWithAnEditSaysSoBeforeAnythingIsSent() throws {
        let was = RoomShareEditedOnly.roomsOn
        RoomShareEditedOnly.roomsOn = true
        defer { RoomShareEditedOnly.roomsOn = was }
        let subject = try onDisk()
        let second = subject.file.deletingLastPathComponent().appendingPathComponent("second.mp4")
        try Data("more".utf8).write(to: second)
        var doc = RoomEditDocument()
        doc.apply { $0.changes.append(.init(id: UUID(), kind: .remove, spans: [.init(start: 1, end: 2)])) }
        try JSONEncoder().encode(doc).write(to: RoomEditStore.url(for: subject.file))
        for file in [subject.file, second] {
            sender.open(.init(file: file, name: "Monday", length: 40, others: 1, received: false))
            XCTAssertEqual(sender.card?.stage, .blocked(RoomShareEditedOnly.severalLine))
        }
        XCTAssertFalse(RoomShareEditedOnly.severalLine.contains("still sees"), "nothing was sent from here")
        sent(subject)
        sender.open(.init(file: subject.file, name: "Monday", length: 40, others: 1, received: false))
        XCTAssertEqual(sender.card?.stage, .blocked(RoomShareEditedOnly.severalLine
            + " Anyone with a link still sees what was sent before."))
        cloud.records[subject.folder]?.lastProblem = RoomShareEditedOnly.said(RoomShareEditedOnly.severalLine, sent: true)
        XCTAssertNil(sender.card?.problem, "said once")
    }

    func testTheCardClaimsNothingAboutWhatIsNotCut() throws {
        let subject = try onDisk()
        sender.open(subject)
        XCTAssertEqual(sender.card?.note, "They get your edit only. The original stays on this Mac, not in your cloud.")
    }

    // MARK: Why

    func testAnEditThatCannotBeMadeSaysWhy() async throws {
        let full = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteOutOfSpaceError)
        for (error, why) in [(full as Error, "There is not enough free space on this Mac."),
                             (RoomEditRender.Held(errorDescription: "A joined recording hides something."),
                              "A joined recording hides something.")] {
            let subject = try onDisk()
            sent(subject)
            cloud.renderError = error
            sender.open(subject)
            sender.edited(subject)
            await sender.settled()
            XCTAssertEqual(sender.card?.problem,
                           "The edit could not be made ready. \(why) The link plays what it did before.")
        }
    }
}

/// The same, end to end: the real engine on the fake WorkDrive, so a run it stops is carried on by what is owed.
@MainActor final class RoomSendThroughTheEngineTests: XCTestCase {

    /// `ShareController` in short: one run at a time, its record in the store.
    private final class Engine: RoomSendBackend {
        let drive = FakeWorkDriveClient()
        let store = MemoryShareStore()
        lazy var service = FakePackageService(drive: drive)
        /// Once, while a file is going up.
        var during: (() -> Void)?
        private var job: Task<Void, Never>?
        var problems: [String] = []
        var signedIn = true
        var account: String? = "one"
        var connection = RoomSendConnection.connected
        var anyoneOffered = false

        private func start(_ folder: String) {
            guard job == nil, var record = self.record(for: folder) else { return }
            (record.jobOpen, record.stopped, record.lastProblem) = (true, false, nil)
            store.save(record)
            let engine = ShareEngine(client: drive, service: service, store: store, sleep: { _ in })
            let scan = ShareScanner.scan(folder: URL(fileURLWithPath: folder), options: record.options)
            job = Task { [weak self] in
                do {
                    _ = try await engine.run(record: record, scan: scan,
                                             identity: ShareIdentity(name: "Sam", zuid: "1", greenroomVersion: "1.0"),
                                             control: TransferControl(), shouldPause: { false }) { _ in
                        DispatchQueue.main.sync { MainActor.assumeIsolated {
                            let act = self?.during
                            self?.during = nil
                            act?()
                        } }
                    }
                } catch {
                    self?.problems.append(ShareProblemRules.map(error: error).message)
                }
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
                ?? ShareRecord(folderPath: folder.path, title: title, recipients: [], role: .viewer, note: "",
                               options: ShareOptions())
            record.recipients += emails.filter { !record.recipients.contains($0) }
            store.save(record)
            start(folder.path)
        }
        func remove(_ email: String, folder: String) {}
        func turnOff(folder: String) {}
        func link(sessionID: String) -> String? { nil }
        func isEdited(_ file: URL) -> Bool { RoomEditRender.hasEdit(take: file) }
        func writeEdit(of file: URL, to destination: URL) async throws { try Data("cut".utf8).write(to: destination) }
        func whenIdle(_ folder: String) async { await idle() }
        func update(folder: String) async -> Bool {
            await idle()
            start(folder)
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

    override func setUp() async throws {
        roomsWereOn = RoomShareEditedOnly.roomsOn
        RoomShareEditedOnly.roomsOn = true
    }

    override func tearDown() async throws { RoomShareEditedOnly.roomsOn = roomsWereOn }

    func testSomethingHiddenWhileTheFirstUploadGoesIsSentByItselfAndTheOriginalNeverPublished() async throws {
        let session = FileManager.default.temporaryDirectory.appendingPathComponent("through-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: session, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: session) }
        let take = session.appendingPathComponent("talk.mp4")
        try Data("all of it, with the secret".utf8).write(to: take)
        let engine = Engine()
        let sender = RoomSender { engine }
        sender.settle = 0
        let subject = RoomSender.Subject(file: take, name: "Talk", length: 40, others: 0, received: false)
        engine.during = {
            var doc = RoomEditDocument()
            doc.apply { $0.changes.append(.init(id: UUID(), kind: .remove, spans: [.init(start: 1, end: 2)])) }
            try? JSONEncoder().encode(doc).write(to: RoomEditStore.url(for: take))
            sender.owe(subject)
            sender.edited(subject)
            sender.add("lee@example.com")
        }
        sender.open(subject)
        sender.add("kim@example.com")
        await engine.idle()
        await sender.settled()
        await engine.idle()
        for _ in 0..<100 { await Task.yield() }

        XCTAssertEqual(engine.problems, [ShareEngine.editedWhileUploadingLine], "the first run published nothing")
        XCTAssertEqual(engine.service.commits.count, 1)
        XCTAssertEqual(engine.service.shared.map(\.email).sorted(), ["kim@example.com", "lee@example.com"])
        let record = try XCTUnwrap(engine.record(for: session.path))
        let there = engine.drive.tree(try XCTUnwrap(record.remoteFolderID))
        XCTAssertEqual(Set(there.keys), ["shared edit/talk edited.mp4", "greenroom-share.json"])
        XCTAssertEqual(there["shared edit/talk edited.mp4"], Data("cut".utf8))
        XCTAssertTrue(RoomSender.cloudHolds(take, record))
        XCTAssertFalse(FileManager.default.fileExists(atPath: RoomSender.unsentMark(of: take).path))
        XCTAssertTrue(try XCTUnwrap(sender.card?.note).contains("The original stays on this Mac"))
    }
}
