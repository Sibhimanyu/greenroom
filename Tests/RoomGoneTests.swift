import XCTest

/// A video deleted straight in WorkDrive or YouTube (day 30): what is read, what is said, and "Upload again". The
/// drive, the service and the sharing are stood in for.
@MainActor final class RoomGoneTests: XCTestCase {
    private let folder = URL(fileURLWithPath: "/nowhere/Hall - 2026-12-24 10-00")

    private func rows(_ extra: String, mine: Bool = true) throws -> [AccountRules.Row] {
        let key = CarrierRules.packageKey(folderName: folder.lastPathComponent)
        let json = #"{"sessions":[{"id":"7","title":"Hall","mine":\#(mine),\#(extra.replacingOccurrences(of: "KEY", with: key))}]}"#
        return try XCTUnwrap(AccountRules.decodeList(Data(json.utf8)))
    }
    private let videoGone = #""cloud":{"key":"KEY","ready":true,"gone":true}"#

    // MARK: Reading

    func testTheRowsSayWhatIsGoneAndAbsentIsNot() throws {
        let gone = try XCTUnwrap(rows(videoGone + #","youtubeGone":true"#).first)
        XCTAssertEqual(gone.cloud?.gone, true)
        XCTAssertTrue(gone.youtubeGone)
        let older = try XCTUnwrap(rows(#""cloud":{"key":"KEY","ready":true}"#).first)
        XCTAssertEqual(older.cloud?.gone, false)
        XCTAssertFalse(older.youtubeGone)
    }

    func testTheWordsAreKeptForALaunchWithNoInternet() throws {
        let kept = try XCTUnwrap(SessionLibraryRules.cache(try rows(videoGone + #","youtubeGone":true"#)))
        let back = try XCTUnwrap(SessionLibraryRules.restore(kept).first)
        XCTAssertEqual(back.cloud?.gone, true)
        XCTAssertTrue(back.youtubeGone)
    }

    func testOnlyMyOwnRowsAreAskedByIdThenByTheFoldersKey() throws {
        let found = RoomRecordingPlaces.GoneRows(try rows(videoGone))
        XCTAssertTrue(found.of(folder: folder, libraryID: "7", recordID: nil).video)
        XCTAssertTrue(found.of(folder: URL(fileURLWithPath: "/x/Other"), libraryID: nil, recordID: "7").video)
        XCTAssertTrue(found.of(folder: folder, libraryID: nil, recordID: nil).video)
        XCTAssertFalse(found.of(folder: URL(fileURLWithPath: "/x/Other"), libraryID: nil, recordID: nil).video)
        XCTAssertTrue(RoomRecordingPlaces.GoneRows(try rows(videoGone, mine: false)).isEmpty)
    }

    private func place(_ record: ShareRecord?, _ gone: RoomGone, copying: Double? = nil) -> RoomRecordingPlace {
        let file = RoomRecordingFile(file: folder.appendingPathComponent("a.mp4"), date: .distantPast, bytes: 1)
        return RoomRecordingPlaces.place(file, marker: nil, recording: false, received: false, copying: copying,
                                         record: record, gone: gone)
    }

    func testTheRecordingSaysItAndANewCopyUnderWayDoesNot() {
        var record = RoomSendStandIn.record(folder.path, session: "7")
        record.recipients = ["maya@example.com"]
        record.sharedWith = record.recipients
        XCTAssertEqual(place(record, .init(video: true)), .deletedFromCloud)
        XCTAssertEqual(place(record, .init(video: true, youtube: true)).words, "Deleted from the cloud")
        XCTAssertEqual(place(record, .init(youtube: true)).words, "Deleted from YouTube")
        XCTAssertEqual(place(nil, .init(video: true)), .deletedFromCloud)
        XCTAssertEqual(place(record, .init(video: true), copying: 0.4), .copying(percent: 40))
        record.forgetCopy()
        XCTAssertEqual(place(record, .init(video: true)), .waitingToCopy)
        record.jobOpen = false
        record.lastProblem = "No."
        XCTAssertEqual(place(record, .init(video: true)), .copyStopped)
        // Stopped by the person: gone again, and offered again.
        record.lastProblem = nil
        record.stopped = true
        XCTAssertEqual(place(record, .init(video: true)), .deletedFromCloud)
        // Restored in WorkDrive's trash after that: the row says so, and the words go.
        XCTAssertNotEqual(place(record, .init()), .deletedFromCloud)
    }

    /// The service says "gone" for the whole of the new upload, until it is published.
    func testOnlyTheCopyAskedForGetsThroughWhileTheRowStillSaysGone() {
        XCTAssertTrue(RoomGoneRules.holds(rowGone: true, newCopy: nil, stopped: false))
        XCTAssertFalse(RoomGoneRules.holds(rowGone: true, newCopy: true, stopped: false))
        XCTAssertTrue(RoomGoneRules.holds(rowGone: true, newCopy: true, stopped: true))
        XCTAssertFalse(RoomGoneRules.holds(rowGone: false, newCopy: true, stopped: true))
    }

    func testOneOnlyInTheCloudThatWasDeletedOffersNoWatch() throws {
        let video = RoomSessions.cloudRow(try XCTUnwrap(rows(videoGone).first), rooms: [])
        XCTAssertFalse(video.watchable)
        // Only the YouTube one is gone: the WorkDrive copy downloads and plays.
        let youtube = RoomSessions.cloudRow(try XCTUnwrap(rows(#""cloud":{"key":"KEY","ready":true},"youtubeGone":true"#).first),
                                            rooms: [])
        XCTAssertTrue(youtube.watchable)
    }

    func testUploadAgainIsOfferedOnlyForTheCloudAndOnlyWithTheFileHere() throws {
        let file = RoomRecordingFile(file: folder.appendingPathComponent("a.mp4"), date: .distantPast, bytes: 1)
        func row(_ place: RoomRecordingPlace) -> RoomRecording {
            RoomSessions.row(file, rooms: [], facts: .init(places: [file.file: place]))
        }
        XCTAssertTrue(row(.deletedFromCloud).offersUploadAgain)
        XCTAssertFalse(row(.deletedFromYouTube).offersUploadAgain)
        XCTAssertTrue(row(.deletedFromYouTube).gone)
        let away = RoomSessions.cloudRow(try XCTUnwrap(rows(videoGone).first), rooms: [])
        XCTAssertEqual(away.place, "Deleted from the cloud")
        XCTAssertFalse(away.offersUploadAgain)
    }

    // MARK: The card

    func testTheCardOffersANewCopyAndNothingThatWouldWriteOrPointAtTheOldOne() {
        var record = RoomSendStandIn.record(folder.path, session: "7")
        record.recipients = ["maya@example.com"]
        record.sharedWith = record.recipients
        var facts = RoomSendFacts(name: "Hall", record: record, link: { "https://example.test/" + $0 })
        facts.gone = .init(video: true)
        let card = facts.card
        XCTAssertEqual(card.stage, .blocked("Deleted from the cloud"))
        XCTAssertTrue(card.offersUploadAgain)
        XCTAssertNil(card.link)
        XCTAssertEqual(card.people.map(\.state), ["Keeps access"])
        facts.signedIn = false
        XCTAssertEqual(facts.card.stage, .signedOut)
        XCTAssertFalse(facts.card.offersUploadAgain)
        facts.signedIn = true
        facts.gone = .init(youtube: true)
        XCTAssertEqual(facts.card.stage, .ready)
        XCTAssertTrue(facts.card.youtubeGone)
        XCTAssertNotNil(facts.card.link)
    }

    // MARK: Nothing goes by itself

    private func onDisk() throws -> RoomSender.Subject {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("RoomGoneTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        let take = home.appendingPathComponent("talk.mp4")
        try Data("original".utf8).write(to: take)
        return .init(file: take, name: "Hall", length: 40, others: 0, received: false)
    }

    func testAnEditOrARestartSendsNothingAndAPressSendsTheEdit() async throws {
        let subject = try onDisk()
        let stub = GoneStandIn()
        var record = RoomSendStandIn.record(subject.folder, session: "7")
        record.recipients = ["maya@example.com"]
        stub.inner.records[subject.folder] = record
        stub.deleted = .init(video: true)
        stub.inner.edited = true
        let sender = RoomSender { stub }
        sender.settle = 0
        sender.edited(subject)
        sender.resume(subject)
        await sender.settled()
        XCTAssertEqual(stub.updates, 0)
        XCTAssertTrue(stub.copies.isEmpty)

        let started = await sender.uploadAgain(subject)
        await sender.settled()
        XCTAssertTrue(started)
        XCTAssertEqual(stub.copies, [subject.folder])
        XCTAssertEqual(stub.updates, 1)
        XCTAssertEqual(try Data(contentsOf: RoomSender.editedFile(of: subject.file)), Data("edit 1".utf8))
        XCTAssertEqual(stub.inner.records[subject.folder]?.recipients, ["maya@example.com"])
    }

    func testAPressThatCannotStartChangesNothing() async throws {
        let subject = try onDisk()
        let stub = GoneStandIn()
        stub.deleted = .init(video: true)
        stub.canStart = false
        let started = await RoomSender { stub }.uploadAgain(subject)
        XCTAssertFalse(started)
        XCTAssertEqual(stub.updates, 0)
    }

    // MARK: The upload is made whole

    func testANewCopyGoesIntoAFolderOfItsOwnAndLeavesTheOldOneAsItWas() async throws {
        RoomShareEditedOnly.roomsOn = false
        defer { RoomShareEditedOnly.roomsOn = RoomsSurface.isOn }
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("RoomGoneTests-\(UUID().uuidString)")
        let session = home.appendingPathComponent("Hall", isDirectory: true)
        try FileManager.default.createDirectory(at: session, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: session.appendingPathComponent("a layers"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: session.appendingPathComponent("a.versions"), withIntermediateDirectories: true)
        try Data("take".utf8).write(to: session.appendingPathComponent("a.mp4"))
        try Data("screen".utf8).write(to: session.appendingPathComponent("a layers/screen.mp4"))
        try Data(#"{"format":1,"id":"v1","edit":{}}"#.utf8).write(to: session.appendingPathComponent("a.versions/v1.version.json"))

        let drive = FakeWorkDriveClient(), store = MemoryShareStore(), service = FakePackageService(drive: drive)
        let engine = ShareEngine(client: drive, service: service, store: store, sleep: { _ in })
        func run(_ record: ShareRecord) async throws -> ShareRecord {
            var scan = ShareScanner.scan(folder: session, options: record.options)
            scan.addPoster(Data("a picture".utf8))
            return try await engine.run(record: record, scan: scan,
                                 identity: .init(name: "Sam", zuid: "1", greenroomVersion: "1"), control: TransferControl(),
                                 shouldPause: { false }, progress: { _ in })
        }
        var record = try await run(ShareRecord(folderPath: session.path, title: "Hall", recipients: ["kim@example.com"],
                                               role: .viewer, note: "", options: ShareOptions()))
        let old = try XCTUnwrap(record.remoteFolderID)
        // Only the video is deleted in WorkDrive; its folder and manifest are still there.
        try await drive.trash(id: try XCTUnwrap(record.remoteFileIDs["a.mp4"]))
        let kept = drive.tree(old)
        let trashed = drive.trashed.count
        let oldIDs = Set(record.remoteFileIDs.values), oldFolders = Set(record.remoteFolders.values)
        XCTAssertEqual(record.remoteFolders.count, 2)

        record.forgetCopy()
        store.save(record)
        record = try await run(record)

        XCTAssertNotEqual(record.remoteFolderID, old)
        XCTAssertNil(record.newCopy)
        XCTAssertEqual(record.sessionID, "S1")
        // Nothing the Mac kept about the old folder is used again: every file and folder is made afresh.
        XCTAssertEqual(Set(drive.tree(try XCTUnwrap(record.remoteFolderID)).keys),
                       ["a.mp4", "a layers/screen.mp4", "a.versions/v1.version.json", "poster.jpg", "greenroom-share.json"])
        XCTAssertTrue(oldIDs.isDisjoint(with: record.remoteFileIDs.values))
        XCTAssertTrue(oldFolders.isDisjoint(with: record.remoteFolders.values))
        let commit = try XCTUnwrap(service.commits.last)
        XCTAssertEqual(commit.folderID, record.remoteFolderID)
        XCTAssertTrue(oldIDs.isDisjoint(with: commit.files.map(\.id)))
        XCTAssertTrue(service.removed.isEmpty, "the same session, never removed")
        XCTAssertEqual(drive.tree(old), kept)
        XCTAssertEqual(drive.trashed.count, trashed)
        XCTAssertEqual(service.shared.count, 1, "the people keep it; nobody is invited twice")
    }

    func testWhatWasHalfWayIntoTheOldFolderStartsOver() {
        var version = DirectVersionJob(sessionID: "7", folder: "/a", path: "a.versions/v.version.json")
        version.media = [.init(path: "m", id: "old", size: 1)]
        version.envelope = version.media[0]
        version.envelopeName = "v.json"
        version.ownerID = "me"
        let again = version.restarted()
        XCTAssertEqual(again.stage, .start)
        XCTAssertTrue(again.media.isEmpty)
        XCTAssertNil(again.envelope)
        XCTAssertNil(again.envelopeName)
        XCTAssertEqual(again.ownerID, "me")
        var render = RenderUploadJob(sessionID: "7", folder: "/a", file: "/a/x.mp4", title: "T", remoteName: "x.mp4", size: 1)
        render.renderID = "r"
        render.fileID = "old"
        XCTAssertNil(render.restarted().renderID)
        XCTAssertNil(render.restarted().fileID)
        XCTAssertEqual(render.restarted().stage, .start)
    }

    func testAFreeFolderName() {
        XCTAssertEqual(ShareEngine.freeName("Hall", taken: []), "Hall")
        XCTAssertEqual(ShareEngine.freeName("Hall", taken: ["Hall", "Hall (2)"]), "Hall (3)")
    }

    // MARK: Looking when it is opened

    func testOpeningAsksOnceAndReadsTheListOnlyWhenTheAnswerDiffers() async {
        let t = FakeServiceTransport()
        let list = #"{"sessions":[{"id":"7","title":"Hall","mine":true,"cloud":{"ready":true}}]}"#
        let gone = #"{"sessions":[{"id":"7","title":"Hall","mine":true,"cloud":{"ready":true,"gone":true}}]}"#
        t.script = [.reply(200, list), .reply(200, #"{"session":{"cloud":{"ready":true}}}"#),
                    .reply(500, "x"), .reply(200, #"{"session":{"cloud":{"ready":true,"gone":true}}}"#), .reply(200, gone)]
        let client = LibraryClient(service: ServiceClient(origin: "https://svc.example", transport: t, token: { "T" },
                                                          onSignedOut: {}), isSignedIn: { true })
        await client.refresh()
        await client.checkGone("7")
        await client.checkGone("7")
        XCTAssertEqual(t.requests.count, 3)
        await client.checkGone("7")
        XCTAssertEqual(t.requests.count, 5)
        XCTAssertEqual(client.rows.first?.cloud?.gone, true)
        client.noteCopied(id: "7")
        XCTAssertEqual(client.rows.first?.cloud?.gone, false)
    }
}

/// The stand-in for sharing, with a video deleted from the cloud.
@MainActor final class GoneStandIn: RoomSendBackend {
    let inner = RoomSendStandIn()
    var deleted = RoomGone()
    var canStart = true
    var copies: [String] = []
    var updates = 0

    func gone(folder: String) -> RoomGone { deleted }
    func startNewCopy(folder: String, title: String, length: Double?) async -> Bool {
        guard canStart else { return false }
        copies.append(folder)
        inner.records[folder]?.forgetCopy()
        deleted = .init()
        return true
    }
    var signedIn: Bool { inner.signedIn }
    var account: String? { inner.account }
    var connection: RoomSendConnection { inner.connection }
    var anyoneOffered: Bool { false }
    func refreshConnection() {}
    func lookAgain() async -> String? { nil }
    func connect() {}
    func record(for folder: String) -> ShareRecord? { inner.record(for: folder) }
    func uploading(_ folder: String) -> Double? { nil }
    func problem(_ folder: String) -> String? { nil }
    func share(folder: URL, title: String, length: Double?, emails: [String]) {
        inner.share(folder: folder, title: title, length: length, emails: emails)
    }
    func remove(_ email: String, folder: String) {}
    func turnOff(folder: String) {}
    func link(sessionID: String) -> String? { inner.link(sessionID: sessionID) }
    func isEdited(_ file: URL) -> Bool { inner.edited }
    func hasOwnEdit(_ file: URL) -> Bool { inner.edited }
    func writeEdit(of file: URL, to destination: URL) async throws { try await inner.writeEdit(of: file, to: destination) }
    func whenIdle(_ folder: String) async {}
    func update(folder: String) async -> Bool { updates += 1; return true }
    func playEdit(folder: String) async {}
    func anyoneOn(sessionID: String) async throws -> String { "" }
    func anyoneOff(sessionID: String) async throws {}
    func watchers(folder: String) -> (emails: Set<String>, web: Int?) { ([], 0) }
    func stopSharing(folder: String) async throws {}
    func rename(folder: URL, to name: String) {}
    func isBeingWritten(_ file: URL) -> Bool { false }
    func team(sessionID: String) async -> [RoomSend.Teammate] { [] }
}
