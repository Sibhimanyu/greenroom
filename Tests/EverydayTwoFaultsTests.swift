import XCTest

/// Day 26, two faults of everyday Greenroom: a recording's folder that is gone while an update waits, and an old "Stop
/// recording?". All on the fake WorkDrive and throwaway folders, with rooms off and on.
@MainActor final class EverydayTwoFaultsTests: XCTestCase {
    private var session: URL!
    private var away: URL!
    private let fake = FakeWorkDriveClient()
    private let store = MemoryShareStore()
    private lazy var service = FakePackageService(drive: fake)
    private lazy var engine = ShareEngine(client: fake, service: service, store: store,
                                          now: { Date(timeIntervalSince1970: 1_800_000_000) }, sleep: { _ in })
    private var roomsWereOn = false
    private let line = "This session is not on this Mac now, so its cloud copy was left as it is."

    override func setUpWithError() throws {
        roomsWereOn = RoomShareEditedOnly.roomsOn
        RoomShareEditedOnly.roomsOn = false
        session = FileManager.default.temporaryDirectory.appendingPathComponent("gone-\(UUID().uuidString)")
        away = session.appendingPathExtension("moved")
        try FileManager.default.createDirectory(at: session, withIntermediateDirectories: true)
        try write("the class", "talk.mp4")
        try write("another", "second.mp4")
        try write(#"{"title":"Talk"}"#, "session.json")
    }

    override func tearDownWithError() throws {
        RoomShareEditedOnly.roomsOn = roomsWereOn
        for url in [session!, away!] { try? FileManager.default.removeItem(at: url) }
    }

    private func write(_ text: String, _ path: String) throws {
        try Data(text.utf8).write(to: session.appendingPathComponent(path))
    }

    private func move() { try? FileManager.default.moveItem(at: session, to: away) }
    private func moveBack() { try? FileManager.default.moveItem(at: away, to: session) }
    private func scan() -> ShareScan { ShareScanner.scan(folder: session, options: ShareOptions()) }

    private func send(_ record: ShareRecord, _ scan: ShareScan? = nil) async throws -> ShareRecord {
        try await engine.run(record: record, scan: scan ?? self.scan(), identity: ShareIdentity(name: "Sam", zuid: "1", greenroomVersion: "1.0"),
                             control: TransferControl(), shouldPause: { false }, progress: { _ in })
    }

    private func uploaded() async throws -> ShareRecord {
        try await send(ShareRecord(folderPath: session.path, title: "Talk", recipients: [], role: .viewer, note: "", options: ShareOptions()))
    }

    private var cloud: [String: Data] { fake.tree(fake.myFolders) }

    /// The update stops with the line, and the cloud holds what it held.
    private func assertLeftAlone(_ record: ShareRecord, _ scan: ShareScan? = nil, file: StaticString = #filePath, at: UInt = #line) async {
        let before = cloud, commits = service.commits.count
        do { _ = try await send(record, scan); XCTFail("the update went on", file: file, line: at) }
        catch { XCTAssertEqual(ShareProblemRules.map(error: error).message, line, file: file, line: at) }
        XCTAssertEqual(fake.trashed, [], file: file, line: at)
        XCTAssertEqual(cloud, before, file: file, line: at)
        XCTAssertEqual(service.commits.count, commits, file: file, line: at)
    }

    private func bothWays(_ body: () async throws -> Void) async throws {
        for on in [false, true] {
            try tearDownFolders(); try setUpFolders()
            RoomShareEditedOnly.roomsOn = on
            try await body()
        }
    }

    private func setUpFolders() throws {
        try FileManager.default.createDirectory(at: session, withIntermediateDirectories: true)
        try write("the class", "talk.mp4")
        try write("another", "second.mp4")
        try write(#"{"title":"Talk"}"#, "session.json")
    }

    private func tearDownFolders() throws {
        for url in [session!, away!] { try? FileManager.default.removeItem(at: url) }
        for node in fake.nodes.keys where node != fake.myFolders { fake.nodes[node] = nil }
        store.records = [:]
    }

    func testAFolderThatIsGoneChangesNothing() async throws {
        try await bothWays {
            let record = try await uploaded()
            move()
            await assertLeftAlone(record)
        }
    }

    func testAScanTakenWhileTheFolderWasAwayChangesNothingOnceItIsBack() async throws {
        let record = try await uploaded()
        move()
        let empty = scan()
        moveBack()
        await assertLeftAlone(record, empty)
    }

    func testAFolderThatGoesWhileTheUpdateRunsLosesNothing() async throws {
        let record = try await uploaded()
        try FileManager.default.removeItem(at: session.appendingPathComponent("second.mp4"))
        let taken = scan()
        fake.onDownload = { [unowned self] in move() }   // the manifest is read before anything is removed
        await assertLeftAlone(record, taken)
    }

    func testAnEditedCopyIsNotSweptWhenTheFolderGoes() async throws {
        RoomShareEditedOnly.roomsOn = true
        try FileManager.default.removeItem(at: session.appendingPathComponent("second.mp4"))
        let record = try await uploaded()
        try FileManager.default.createDirectory(at: session.appendingPathComponent("shared edit"), withIntermediateDirectories: true)
        try write("cut", "shared edit/talk edited.mp4")
        RoomShareEditedOnly.noteCloudIsEditedOnly(session)
        let taken = scan()
        XCTAssertTrue(taken.editedOnly)
        fake.onDownload = { [unowned self] in move() }
        await assertLeftAlone(record, taken)
    }

    func testAFileDeletedFromAFolderThatIsThereStillGoesFromTheCloud() async throws {
        try await bothWays {
            let record = try await uploaded()
            try FileManager.default.removeItem(at: session.appendingPathComponent("second.mp4"))
            let trashed = fake.trashed.count
            _ = try await send(record)
            XCTAssertEqual(fake.trashed.count, trashed + 1)
            XCTAssertFalse(cloud.keys.contains { $0.hasSuffix("second.mp4") })
            XCTAssertTrue(cloud.keys.contains { $0.hasSuffix("talk.mp4") })
        }
    }

    private func appSource(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    /// The controller and the co-host service are not test-compiled (AppKit): these read that they ask.
    func testAWaitingUpdateLooksForItsFolderBeforeItStarts() throws {
        let text = try appSource("App/Share/ShareController.swift")
        let begin = try XCTUnwrap(text.range(of: "private func begin(_ record: ShareRecord, updating: Bool) {"))
        let engine = try XCTUnwrap(text.range(of: "let engine = ShareEngine(", range: begin.upperBound..<text.endIndex))
        let before = text[begin.upperBound..<engine.lowerBound]
        XCTAssertTrue(before.contains("guard ShareEngine.hasFolder(record.folderPath) else {"))
        XCTAssertTrue(before.contains("JobCenter.shared.fail(Self.jobID(record.folderPath), reason: ShareEngine.folderGoneLine)"))
    }

    func testEveryRecordingIsNumberedNotOnlyARooms() throws {
        let text = try appSource("App/CoHost/CoHostService.swift")
        XCTAssertTrue(text.contains("\n        if kinds.contains(\"rec.start\") { roomTakes.began(cid: ledger.outbox.last { $0.kind == \"rec.start\" }?.cid) }\n"))
        var takes = CoHostConcurrency.RoomTakes()
        takes.began(cid: "a"); takes.numbered(2, cid: "a")
        let rolling = CoHostConcurrency.Facts(recording: true)
        func verdict(_ stopFor: Int?, _ take: Int) -> CoHostConcurrency.Verdict {
            CoHostConcurrency.verdict(.stopRecording, facts: rolling, last: nil, stopFor: stopFor, take: take)
        }
        XCTAssertEqual(verdict(1, takes.current(countingDown: false)), .refuse(CoHostConcurrency.takeStopped))
        XCTAssertEqual(verdict(2, takes.current(countingDown: false)), .perform)
        XCTAssertEqual(verdict(nil, takes.current(countingDown: false)), .perform)   // an older page
        XCTAssertEqual(verdict(1, takes.current(countingDown: true)), .perform)      // any doubt: it stops
    }

    // MARK: A damaged edit or version file

    private func damagedLine(_ name: String) -> String {
        "\u{201C}\(name)\u{201D} is damaged, so the cloud copy was left as it is. "
            + "Move that file out of the session\u{2019}s folder to update without it; any recordings or music only it uses leave the cloud copy too."
    }

    /// The file names a video outside the folder, so a copy of it was sent. Damaged, the copy must not be taken off.
    private func damaged(_ name: String, roomsOn: Bool) async throws {
        RoomShareEditedOnly.roomsOn = roomsOn
        let music = away.appendingPathComponent("music.mp3")
        for (n, bytes) in [#"{"music":{"path":"#, "not an edit", ""].enumerated() {
            try tearDownFolders(); try setUpFolders()
            try FileManager.default.createDirectory(at: away, withIntermediateDirectories: true)
            try Data("a song".utf8).write(to: music)
            try write(#"{"music":{"path":"\#(music.path)"}}"#, name)
            var record = try await uploaded()
            record = try await send(record)
            XCTAssertTrue(cloud.keys.contains { $0.contains("shared-media/") }, "sent once")
            let before = cloud, commits = service.commits.count, trashed = fake.trashed
            try write(bytes, name)
            do { _ = try await send(record); XCTFail("the update went on, \(n)") }
            catch { XCTAssertEqual(ShareProblemRules.map(error: error).message, damagedLine(name)) }
            XCTAssertEqual(fake.trashed, trashed, "\(n)")
            XCTAssertEqual(cloud, before, "\(n)")
            XCTAssertEqual(service.commits.count, commits, "\(n)")
            // The way out it names works.
            try FileManager.default.removeItem(at: session.appendingPathComponent(name))
            _ = try await send(record)
        }
    }

    func testADamagedEditFileStopsTheUpdate() async throws {
        try await damaged("talk.edit.json", roomsOn: false)
    }

    func testADamagedVersionFileStopsTheUpdate() async throws {
        try await damaged("talk.v1.version.json", roomsOn: false)
        try await damaged("talk.v2.version.json", roomsOn: true)
    }

    /// Nothing is in the cloud yet, so nothing can be lost: a first share goes as it always has.
    func testAFirstShareWithADamagedFileGoesAsBefore() async throws {
        try write("not an edit", "talk.edit.json")
        _ = try await uploaded()
        XCTAssertTrue(cloud.keys.contains { $0.hasSuffix("talk.mp4") })
    }
}
