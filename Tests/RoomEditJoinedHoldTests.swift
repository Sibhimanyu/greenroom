import AVFoundation
import XCTest

/// What a hold does to the cloud copy and the link, what may be added, and a moved folder (V11). The fake WorkDrive,
/// a stand-in for sharing and made-up recordings in a temporary folder.
@MainActor final class RoomEditJoinedHoldTests: XCTestCase {
    private var folder: URL!
    private var roomsWereOn = false
    private let fake = FakeWorkDriveClient()
    private let store = MemoryShareStore()
    private lazy var service = FakePackageService(drive: fake)
    private lazy var engine = ShareEngine(client: fake, service: service, store: store,
                                          now: { Date(timeIntervalSince1970: 1_800_000_000) }, sleep: { _ in })

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("RoomEditJoinedHoldTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        roomsWereOn = RoomShareEditedOnly.roomsOn
        RoomShareEditedOnly.roomsOn = true
    }

    override func tearDown() async throws {
        RoomShareEditedOnly.roomsOn = roomsWereOn
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: Made-up things

    /// A recording that is never played: its file says nothing.
    private func plain(_ name: String) throws -> URL {
        let take = folder.appendingPathComponent(name).appendingPathComponent("talk.mp4")
        try FileManager.default.createDirectory(at: take.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("the \(name)".utf8).write(to: take)
        return take
    }

    private func cut(_ take: URL, _ from: Double = 1) {
        var doc = RoomEditRender.rooms(for: take)
        doc.apply { $0.changes.append(RoomEditChange(kind: .remove, spans: [RoomEditSpan(start: from, end: from + 1)])) }
        XCTAssertTrue(RoomEditStore.save(doc, for: take))
    }

    private func oldJoin(_ take: URL, _ other: URL) throws {
        var old = TakeEditDocument()
        old.joins = [.init(id: UUID(), path: other.path, trimStart: 0, trimEnd: 4, duration: 4)]
        XCTAssertTrue(TakeFolder.saveEdit(old, for: take))
    }

    private func roomsJoin(_ take: URL, _ other: URL) {
        var change = RoomEditChange(kind: .join, path: other.path, name: "Two", duration: 4)
        (change.from, change.made) = (other.path, RoomJoined.mark(other))
        var doc = RoomEditDocument()
        doc.apply { $0.changes.append(change) }
        XCTAssertTrue(RoomEditStore.save(doc, for: take))
    }

    private func made(_ take: URL) throws {
        let copy = RoomSender.editedFile(of: take)
        try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("edited".utf8).write(to: copy)
    }

    private func scan(_ take: URL) -> ShareScan {
        ShareScanner.scan(folder: take.deletingLastPathComponent(), options: ShareOptions())
    }

    private func send(_ take: URL, _ record: ShareRecord? = nil) async throws -> ShareRecord {
        let record = record ?? ShareRecord(folderPath: take.deletingLastPathComponent().path, title: "Talk", recipients: [],
                                           role: .viewer, note: "", options: ShareOptions())
        return try await engine.run(record: record, scan: scan(take),
                                    identity: ShareIdentity(name: "Sam", zuid: "1", greenroomVersion: "1.0"),
                                    control: TransferControl(), shouldPause: { false }, progress: { _ in })
    }

    private var cloud: [String: Data] { fake.tree(fake.myFolders) }

    private func marked(_ take: URL) -> Bool { RoomShareEditedOnly.cloudIsEditedOnly(take.deletingLastPathComponent()) }

    // MARK: 1. A hold never empties an ordinary cloud copy

    func testAHoldLeavesAnOrdinaryCloudCopyAlone() async throws {
        let take = try plain("one"), other = try plain("two")
        try oldJoin(take, other)
        let record = try await send(take)
        let before = cloud
        XCTAssertTrue(before.keys.contains { $0.hasSuffix("talk.mp4") })
        cut(other)
        let why = try XCTUnwrap(RoomJoined.why(take))
        do { _ = try await send(take, record); XCTFail("the update went on") }
        catch { XCTAssertEqual(ShareProblemRules.map(error: error).message, why) }
        XCTAssertEqual(fake.trashed, [])
        XCTAssertEqual(cloud, before)
        XCTAssertFalse(marked(take), "no lasting mark")
        // The join taken back: it goes as it always has.
        try FileManager.default.removeItem(at: TakeFiles.url(.edit, for: take))
        _ = try await send(take, record)
        XCTAssertTrue(cloud.keys.contains { $0.hasSuffix("talk.mp4") })
    }

    func testAHeldFolderThatWasNeverSentSendsNothing() async throws {
        let take = try plain("one"), other = try plain("two")
        try oldJoin(take, other)
        cut(other)
        do { _ = try await send(take); XCTFail("sent") } catch {}
        XCTAssertEqual(cloud, [:])
        XCTAssertFalse(marked(take))
    }

    func testWithRoomsOffAHoldChangesNothing() throws {
        let take = try plain("one"), other = try plain("two")
        try oldJoin(take, other)
        cut(other)
        RoomShareEditedOnly.roomsOn = false
        XCTAssertNil(scan(take).held)
        XCTAssertFalse(scan(take).editedOnly)
    }

    // MARK: An edit of the recording\u{2019}s own that can\u{2019}t be read

    private let unread = "This recording\u{2019}s edits can\u{2019}t be read, so its cloud copy was left as it is. They were made "
        + "by a newer Greenroom, or the file is damaged."

    func testAnOldEditThatCannotBeReadLeavesAnOrdinaryCloudCopyAlone() async throws {
        for (n, bytes) in [#"{"version":999}"#, "not an edit"].enumerated() {
            let take = try plain("own\(n)")
            let record = try await send(take)
            let before = cloud
            try Data(bytes.utf8).write(to: TakeFiles.url(.edit, for: take))
            do { _ = try await send(take, record); XCTFail("the update went on") }
            catch { XCTAssertEqual(ShareProblemRules.map(error: error).message, unread) }
            XCTAssertEqual(fake.trashed, [])
            XCTAssertEqual(cloud, before)
            XCTAssertFalse(marked(take), "nothing is noted")
            // Mended or gone, it goes as before.
            try FileManager.default.removeItem(at: TakeFiles.url(.edit, for: take))
            _ = try await send(take, record)
            XCTAssertTrue(cloud.keys.contains { $0.hasSuffix("own\(n)/talk.mp4") })
        }
    }

    /// An edit made here as well changes nothing about it: nothing of the folder is sent.
    func testAnOldEditThatCannotBeReadHoldsAnEditedRecordingNeverSentAsOne() async throws {
        let take = try plain("one")
        cut(take)
        try Data(#"{"version":999}"#.utf8).write(to: TakeFiles.url(.edit, for: take))
        do { _ = try await send(take); XCTFail("sent") } catch {}
        XCTAssertEqual(cloud, [:])
        XCTAssertFalse(marked(take))
    }

    /// A copy that already is the edited video alone still loses it: what it shows can no longer be told.
    func testAnOldEditThatCannotBeReadStillTakesAnEditedCopysVideoOff() async throws {
        let take = try plain("one")
        cut(take)
        try made(take)
        let record = try await send(take)
        try Data(#"{"version":999}"#.utf8).write(to: TakeFiles.url(.edit, for: take))
        _ = try await send(take, record)
        XCTAssertFalse(cloud.keys.contains { $0.hasSuffix(".mp4") })
    }

    /// The edit file made here, unreadable: the same as the old editor's.
    func testARoomsEditThatCannotBeReadLeavesAnOrdinaryCloudCopyAlone() async throws {
        let take = try plain("one")
        let record = try await send(take)
        let before = cloud
        try Data(#"{"version":999}"#.utf8).write(to: RoomEditStore.url(for: take))
        do { _ = try await send(take, record); XCTFail("the update went on") }
        catch { XCTAssertEqual(ShareProblemRules.map(error: error).message, unread) }
        XCTAssertEqual(fake.trashed, [])
        XCTAssertEqual(cloud, before)
        XCTAssertFalse(marked(take), "nothing is noted")
        try FileManager.default.removeItem(at: RoomEditStore.url(for: take))
        _ = try await send(take, record)
        XCTAssertTrue(cloud.keys.contains { $0.hasSuffix("one/talk.mp4") })
    }

    func testARoomsEditThatCannotBeReadStillTakesAnEditedCopysVideoOff() async throws {
        let take = try plain("one")
        cut(take)
        try made(take)
        let record = try await send(take)
        try Data(#"{"version":999}"#.utf8).write(to: RoomEditStore.url(for: take))
        _ = try await send(take, record)
        XCTAssertFalse(cloud.keys.contains { $0.hasSuffix(".mp4") }, "\(cloud.keys)")
    }

    /// Everyday Greenroom: as it has always been.
    func testWithRoomsOffAnUnreadableOldEditRemovesNothing() async throws {
        RoomShareEditedOnly.roomsOn = false
        let take = try plain("one")
        let record = try await send(take)
        try Data(#"{"version":999}"#.utf8).write(to: TakeFiles.url(.edit, for: take))
        _ = try await send(take, record)
        XCTAssertEqual(fake.trashed, [])
        XCTAssertTrue(cloud.keys.contains { $0.hasSuffix("talk.mp4") })
    }

    /// Clips are cut from the recording as made, and the clipper is not test-compiled: this reads that it asks.
    func testNoSectionClipIsCutFromAHeldFolder() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent("App/Share/SectionClipper.swift"), encoding: .utf8)
        XCTAssertTrue(text.contains("RoomShareEditedOnly.hold(in: folder) != nil"))
    }

    // MARK: 2. A link's video comes off

    func testAHeldEditedCopyLosesItsVideo() async throws {
        let take = try plain("one"), other = try plain("two")
        roomsJoin(take, other)
        try made(take)
        let record = try await send(take)
        XCTAssertTrue(cloud.keys.contains { $0.hasSuffix("talk edited.mp4") })
        cut(other)
        _ = try await send(take, record)
        XCTAssertFalse(cloud.keys.contains { $0.hasSuffix(".mp4") }, "\(cloud.keys)")
    }

    private final class Link: RoomSendBackend {
        var record: ShareRecord!
        var updates = true
        /// Whether an update that was accepted takes the video off.
        var removes = true
        var asked = 0
        var signedIn: Bool { true }
        var account: String? { "one" }
        var connection: RoomSendConnection { .connected }
        var anyoneOffered: Bool { false }
        func refreshConnection() {}
        func connect() {}
        func record(for folder: String) -> ShareRecord? { record }
        func uploading(_ folder: String) -> Double? { nil }
        func problem(_ folder: String) -> String? { nil }
        func share(folder: URL, title: String, length: Double?, emails: [String]) {}
        func remove(_ email: String, folder: String) {}
        func turnOff(folder: String) {}
        func link(sessionID: String) -> String? { nil }
        func isEdited(_ file: URL) -> Bool { true }
        func writeEdit(of file: URL, to destination: URL) async throws { throw RoomEditStore.Unreadable() }
        func whenIdle(_ folder: String) async {}
        func update(folder: String) async -> Bool {
            asked += 1
            if updates && removes { record.uploaded = [] }
            return updates
        }
        func playEdit(folder: String) async {}
        func anyoneOn(sessionID: String) async throws -> String { "" }
        func anyoneOff(sessionID: String) async throws {}
        func watchers(folder: String) -> (emails: Set<String>, web: Int?) { ([], 0) }
        func stopSharing(folder: String) async throws {}
        func rename(folder: URL, to name: String) {}
    }

    /// A recording with a link, whose joined recording is then edited; what the person is told, and the card's line.
    private func held(_ link: Link, edited: Bool) async throws -> (told: [String], card: String?, sender: RoomSender) {
        let take = try plain("one-\(UUID().uuidString)"), other = try plain("two-\(UUID().uuidString)")
        roomsJoin(take, other)
        try made(take)
        if edited { RoomShareEditedOnly.noteCloudIsEditedOnly(take.deletingLastPathComponent()) }
        link.record = ShareRecord(folderPath: take.deletingLastPathComponent().path, title: "Talk",
                                  recipients: ["maya@example.com"], role: .viewer, note: "", options: ShareOptions())
        link.record.uploaded = [ShareFile(path: "shared edit/talk edited.mp4", size: 6, hash: "x")]
        cut(other)
        let sender = RoomSender { link }
        sender.settle = 0
        var told: [String] = []
        sender.warn = { told.append($0) }
        let subject = RoomSender.Subject(file: take, name: "Monday", length: 4, others: 0, received: false)
        sender.resume(subject)
        await sender.settled()
        sender.resume(subject)
        await sender.settled()
        sender.open(subject)
        return (told, sender.card?.problem, sender)
    }

    func testTheVideoComesOffTheLinkByItself() async throws {
        let link = Link()
        let found = try await held(link, edited: true)
        XCTAssertEqual(link.asked, 1, "once")
        XCTAssertEqual(found.card, "Its video was taken off the link.")
        XCTAssertEqual(found.told, [])
    }

    func testAVideoThatCannotBeTakenOffIsSaid() async throws {
        for accepted in [false, true] {
            let link = Link()
            (link.updates, link.removes) = (accepted, false)
            let found = try await held(link, edited: true)
            XCTAssertEqual(found.card, "The video could not be taken off the link, so people may still see it. Turn the link off.")
            XCTAssertEqual(found.told, ["\u{201C}Monday\u{201D}: the video could not be taken off its link, so people may still "
                                        + "see it. Turn the link off under Send."])
        }
    }

    func testAnOrdinaryLinkIsLeftAndSaid() async throws {
        let link = Link()
        let found = try await held(link, edited: false)
        XCTAssertEqual(link.asked, 0)
        XCTAssertEqual(found.card, "The link still shows what was sent before. Turn the link off to stop that.")
        XCTAssertEqual(found.told.count, 1)
    }

    /// The list is not test-compiled: this reads that leaving the editor looks for links that are now held.
    func testAnEditLooksAgainForLinksThatOwe() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent("App/UI/Rooms/Live/RoomSessionsReader.swift"), encoding: .utf8)
        let from = try XCTUnwrap(text.range(of: "publisher(for: .roomEditChanged)"))
        let to = try XCTUnwrap(text.range(of: "publisher(for: .roomEditSaved)"))
        XCTAssertTrue(text[from.upperBound..<to.lowerBound].contains("self.refresh()"))
        XCTAssertTrue(text.contains("sender.warn ="))
    }

    // MARK: 3. A made video or a clip

    private func clip(_ name: String) async throws -> URL {
        let source = folder.appendingPathComponent("\(name)-source.mp4")
        try await RoomEditFixtures.clip(source, seconds: 4, on: [])
        return try RoomEditFixtures.take(from: source, in: folder.appendingPathComponent(name))
    }

    private func add(_ file: URL, to take: URL) async throws -> (change: RoomEditChange?, said: String?) {
        let model = RoomEditModel(take: take, name: "Made up", done: {}, sendPart: { _, _, _ in })
        try await RoomEditFixtures.settle(model)
        model.chooseFile = { _, _ in file }
        model.actions.addRecording()
        try await RoomEditFixtures.settle(model)
        let found = (model.document.changes.last { $0.kind == .join }, model.state.problem)
        if found.0 != nil { model.actions.undo() }
        model.close()
        try await RoomEditFixtures.settle(model)
        return found
    }

    private let stale = "\u{201C}A recording\u{201D} was not added: this edited video is not made from the recording\u{2019}s edit "
        + "as it is now. Add the recording itself."
    private let clipped = "\u{201C}A recording\u{201D} was not added: a clip is cut from the recording as it was made, so it can "
        + "show what was since removed or hidden. Add the recording itself."

    private func editedVideo(of take: URL) throws -> URL {
        let copy = RoomSender.editedFile(of: take)
        try FileManager.default.createDirectory(at: copy.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: copy)
        try FileManager.default.copyItem(at: take, to: copy)
        try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: copy.path)
        return copy
    }

    func testAnOlderEditedVideoIsNotAdded() async throws {
        let take = try await clip("one"), other = try await clip("two")
        var copy = try editedVideo(of: other)
        var found = try await add(copy, to: take)
        XCTAssertEqual(found.said, stale, "the recording has no edit: the video was made from another")
        XCTAssertNil(found.change)
        cut(other)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -60)], ofItemAtPath: copy.path)
        found = try await add(copy, to: take)
        XCTAssertEqual(found.said, stale)
        XCTAssertNil(found.change)
        // Made from the edit as it is: the recording is what is added, so a later change is seen.
        copy = try editedVideo(of: other)
        found = try await add(copy, to: take)
        XCTAssertEqual(found.change?.from, other.path)
        XCTAssertNotEqual(found.change?.path, copy.path)
    }

    func testAClipOfAnEditedRecordingIsNotAdded() async throws {
        let take = try await clip("one"), other = try await clip("two")
        for name in ["Clip 10-00 (1 min).mp4", "Replay 10-00.mp4"] {
            let cutOut = other.deletingLastPathComponent().appendingPathComponent(name)
            try FileManager.default.copyItem(at: other, to: cutOut)
            var found = try await add(cutOut, to: take)
            XCTAssertEqual(found.change?.path, cutOut.path, "no edit: as before")
            XCTAssertEqual(found.change?.from, other.path, "and a later edit of the recording is seen")
            cut(other)
            found = try await add(cutOut, to: take)
            XCTAssertEqual(found.said, clipped)
            XCTAssertNil(found.change)
            XCTAssertTrue(FileManager.default.fileExists(atPath: cutOut.path))
            try FileManager.default.removeItem(at: RoomEditStore.url(for: other))
        }
    }

    // MARK: 4. A moved folder

    func testAMovedRecordingKeepsWhatWasMadeForIt() async throws {
        let take = try await clip("one"), other = try await clip("two")
        cut(other)
        let model = RoomEditModel(take: take, name: "Made up", done: {}, sendPart: { _, _, _ in })
        try await RoomEditFixtures.settle(model)
        model.chooseFile = { _, _ in other }
        model.actions.addRecording()
        try await RoomEditFixtures.settle(model)
        model.close()
        try await RoomEditFixtures.settle(model)
        let file = try String(contentsOf: RoomEditStore.url(for: take), encoding: .utf8)
        XCTAssertFalse(file.contains("one\\/.joined"), "stored from the recording\u{2019}s own folder: \(file)")
        // As an edit saved before this kept it: the whole path.
        let absolute = take.deletingLastPathComponent().path.replacingOccurrences(of: "/", with: "\\/") + "\\/.joined"
        for stored in [file, file.replacingOccurrences(of: "\".joined", with: "\"" + absolute)] {
            try Data(stored.utf8).write(to: RoomEditStore.url(for: take))
            let moved = folder.appendingPathComponent("renamed-\(UUID().uuidString)")
            try FileManager.default.moveItem(at: take.deletingLastPathComponent(), to: moved)
            let now = moved.appendingPathComponent(take.lastPathComponent)
            XCTAssertNil(RoomJoined.why(now))
            let out = folder.appendingPathComponent("out.mp4")
            try? FileManager.default.removeItem(at: out)
            try await RoomEditRender.export(take: now, to: out)
            let length = try await AVURLAsset(url: out).load(.duration).seconds
            XCTAssertEqual(length, 7, accuracy: 0.15)
            try FileManager.default.moveItem(at: moved, to: take.deletingLastPathComponent())
        }
    }
}
