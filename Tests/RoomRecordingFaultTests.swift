import XCTest

/// Recordings are never lost and never wrong: faults found on 26 Dec, on throwaway folders and a stand-in for sending.
@MainActor final class RoomRecordingFaultTests: XCTestCase {
    private var home: URL!

    override func setUpWithError() throws {
        home = FileManager.default.temporaryDirectory.appendingPathComponent("RoomRecordingFaultTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: home) }

    private func write(_ text: String, _ file: URL) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    private func subject(_ folder: String = "Hall") throws -> RoomSender.Subject {
        let take = home.appendingPathComponent(folder).appendingPathComponent("talk.mp4")
        try write("original", take)
        return .init(file: take, name: "Talk", length: 40, others: 0, received: false)
    }

    private func sender(_ service: RoomSendStandIn) -> RoomSender {
        let sender = RoomSender { service }
        sender.settle = 0
        return sender
    }

    func testDeletingOneOfSeveralTakesItsEditedVideoWithIt() throws {
        let take = try subject().file
        let other = take.deletingLastPathComponent().appendingPathComponent("other.mp4")
        try write("other", other)
        let mine = [RoomSender.editedFile(of: take), RoomSender.owedMark(of: take)]
        let theirs = RoomSender.editedFile(of: other)
        for file in mine + [theirs] { try write("x", file) }
        guard case .files(let going) = RoomSessions.removal(of: take, others: [other], clipExports: { _ in [] }) else {
            return XCTFail("the folder is shared")
        }
        for file in mine { XCTAssertTrue(going.map(\.path).contains(file.path), "\(file.lastPathComponent) is left behind") }
        XCTAssertFalse(going.map(\.path).contains(theirs.path))
    }

    func testAFolderThatGoesWhileTheEditIsMadeIsNotWaitedForForEver() async throws {
        let subject = try subject()
        let service = RoomSendStandIn()
        service.edited = true
        service.duringRender = { try? FileManager.default.removeItem(at: URL(fileURLWithPath: subject.folder)) }
        let sender = sender(service)
        sender.open(subject)
        sender.add("maya@example.com")
        for _ in 0..<200 { await Task.yield() }
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(sender.preparing, [], "it says Getting your edit ready for ever")
        XCTAssertTrue(service.shared.isEmpty)
        XCTAssertNotNil(sender.card?.problem)
        XCTAssertFalse(FileManager.default.fileExists(atPath: subject.folder), "a folder that has gone is not made again")
    }

    func testAChangeSavedWhileTheLinkIsBeingTurnedOnIsInWhatItPlays() async throws {
        let subject = try subject()
        let service = RoomSendStandIn()
        service.edited = true
        service.anyoneOffered = true
        let sender = sender(service)
        var renders = 0
        service.duringRender = {
            renders += 1
            guard renders == 1 else { return }
            service.cut = "edit 2"
            sender.owe(subject)
        }
        var playedWhenOn: String?
        service.duringOn = { playedWhenOn = try? String(contentsOf: RoomSender.editedFile(of: subject.file), encoding: .utf8) }
        sender.open(subject)
        sender.setAnyone(true)
        await sender.settled()
        XCTAssertEqual(playedWhenOn, "edit 2", "the link was turned on without the change")
    }

    func testPeopleWaitingAreKeptWhenTheShareIsNotTaken() async throws {
        let subject = try subject()
        let service = RoomSendStandIn()
        service.edited = true
        service.refusesShare = true
        let sender = sender(service)
        sender.open(subject)
        sender.add("maya@example.com")
        await sender.settled()
        XCTAssertEqual(sender.card?.people.map(\.email), ["maya@example.com"], "the names are gone")
        XCTAssertEqual(sender.card?.people.map(\.state), ["Not added yet"])
        service.refusesShare = false
        sender.add("maya@example.com")
        await sender.settled()
        XCTAssertEqual(service.record(for: subject.folder)?.recipients, ["maya@example.com"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: RoomSender.waitingMark(of: subject.file).path))
    }

    func testSendingARecordingRemovedInFinderDoesNotMakeItsFolderAgain() async throws {
        let subject = try subject()
        let service = RoomSendStandIn()
        service.edited = true
        let sender = sender(service)
        sender.open(subject)
        try FileManager.default.removeItem(atPath: subject.folder)
        sender.add("maya@example.com")
        sender.owe(subject)
        await sender.settled()
        XCTAssertFalse(FileManager.default.fileExists(atPath: subject.folder))
        XCTAssertTrue(service.shared.isEmpty)
    }

    func testAnotherRecordingInTheFolderBeforeTheEditIsReadyStopsTheSend() async throws {
        let subject = try subject()
        let service = RoomSendStandIn()
        service.edited = true
        service.duringRender = {
            try? Data("another".utf8).write(to: subject.file.deletingLastPathComponent().appendingPathComponent("next.mp4"))
        }
        let sender = sender(service)
        sender.open(subject)
        sender.add("maya@example.com")
        await sender.settled()
        XCTAssertTrue(service.shared.isEmpty, "the other recording would go as it was made")
        XCTAssertEqual(sender.card?.people.map(\.state), ["Not added yet"])
        XCTAssertNotNil(sender.card?.problem)
    }

    func testAddingSomeoneAfterAQuitDoesNotDropWhoWasAlreadyWaiting() async throws {
        let subject = try subject()
        let service = RoomSendStandIn()
        service.edited = true
        service.renderFails = true
        var run = sender(service)
        run.open(subject)
        run.add("maya@example.com")
        await run.settled()
        // Quit, and opened again: the card is up before anything has been resumed.
        service.renderFails = false
        run = sender(service)
        run.open(subject)
        XCTAssertEqual(run.card?.people.map(\.email), ["maya@example.com"])
        run.add("arun@example.com")
        await run.settled()
        XCTAssertEqual(service.shared.map(\.emails), [["maya@example.com", "arun@example.com"]])
    }

    func testTakingThePersonOffWhileTheLinkIsBeingTurnedOnStillWaitsForTheEdit() async throws {
        let subject = try subject()
        let service = RoomSendStandIn()
        service.edited = true
        service.anyoneOffered = true
        service.turns = 5
        let sender = sender(service)
        var playedWhenOn: String?
        service.duringOn = { playedWhenOn = try? String(contentsOf: RoomSender.editedFile(of: subject.file), encoding: .utf8) }
        sender.open(subject)
        sender.add("maya@example.com")
        sender.setAnyone(true)
        for _ in 0..<2 { await Task.yield() }
        sender.remove("maya@example.com")
        await sender.settled()
        XCTAssertEqual(playedWhenOn, "edit 1", "the link was turned on with no edited video")
    }

    /// Writes half and fails, as a full drive does.
    private final class FullDrive: FileManager {
        override func copyItem(at source: URL, to target: URL) throws {
            try Data("ha".utf8).write(to: target)
            throw CocoaError(.fileWriteOutOfSpace)
        }
    }

    func testAFirstCopyThatDoesNotFitLeavesNothingHalfWritten() throws {
        let take = try subject().file
        let target = home.appendingPathComponent("copy.mp4")
        XCTAssertThrowsError(try RoomSessions.saveCopy(take, to: target, fileManager: FullDrive()))
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path), "half a video would be played or sent")
    }

    func testAPartStillBeingCutIsNotInTheList() async throws {
        let source = try subject().file
        var listed: [String] = []
        let made = try await RoomSendPart.make(from: source, range: 0...10, name: "Part", in: home) { _, target, _ in
            try Data("half".utf8).write(to: target)
            listed = RoomSessions.read(target.deletingLastPathComponent()) { $0.pathExtension == "mp4" }.map(\.file.lastPathComponent)
        }
        XCTAssertEqual(listed, [], "it can be sent or deleted half written")
        XCTAssertEqual(RoomSessions.read(made.deletingLastPathComponent()) { $0.pathExtension == "mp4" }.count, 1)
    }
}

/// Delete, on a stand-in for the app: nothing goes to the person's Trash.
@MainActor final class RoomRecordingDeleteTests: XCTestCase {
    private final class Door: RoomDeleteDoor {
        var use = RoomFolderUse()
        var gone: [URL] = []
        func use(of folder: URL) -> RoomFolderUse { use }
        let clipFiles: @Sendable (URL) -> [URL] = { _ in [] }
        func hasCloudCopy(_ folder: String) -> Bool { false }
        func trash(folder: URL) { gone.append(folder); try? FileManager.default.removeItem(at: folder) }
        func trash(files: [URL]) { gone += files; files.forEach { try? FileManager.default.removeItem(at: $0) } }
    }

    private var root: URL!
    private var folder: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("RoomRecordingDeleteTests-\(UUID().uuidString)")
        folder = root.appendingPathComponent("Hall")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: folder.appendingPathComponent("talk.mp4"))
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    private func read(_ list: RoomRecordingList) async throws {
        for _ in 0..<2000 where list.isReading { try await Task.sleep(nanoseconds: 500_000) }
    }

    private func world(_ door: Door) async throws -> (RoomRecordingList, RoomRecordingDeleter, said: () -> [String], yes: () -> Void) {
        let list = RoomRecordingList(roots: { [root = root!] in [root] }, isRecording: { $0.pathExtension == "mp4" })
        list.refresh()
        try await read(list)
        let service = RoomSendStandIn()
        let deleter = RoomRecordingDeleter(list: list, sender: RoomSender { service }, door: door)
        var said: [String] = []
        var answer: (() -> Void)?
        deleter.page = .init(ask: { _, yes in answer = yes }, say: { said.append($0) })
        return (list, deleter, { said }, { answer?() })
    }

    func testARecordingThatWentToTheTrashIsSaidSo() async throws {
        let door = Door()
        let (list, deleter, _, yes) = try await world(door)
        var trashed = 0
        deleter.page.trashed = { trashed += 1 }
        let id = try XCTUnwrap(list.recordings.first?.id)
        deleter.ask(id)
        XCTAssertEqual(trashed, 0, "nothing until yes")
        yes()
        XCTAssertEqual(trashed, 1)
    }

    func testADeleteIsRefusedWhileItIsBeingCopiedOrRecorded() async throws {
        let door = Door()
        let (list, deleter, said, yes) = try await world(door)
        let id = try XCTUnwrap(list.recordings.first?.id)
        door.use.copying = true
        deleter.ask(id)
        door.use.copying = false
        // A take opened by a second running copy of the app, or still being saved.
        TakeMarkerStore.write(TakeMarker(file: "next.mp4", startedAt: Date(), pid: getppid()), in: folder)
        deleter.ask(id)
        XCTAssertEqual(said(), ["It is still being uploaded.", "Stop recording first."])
        // Its app is gone: left over from a crash, and no reason to keep the folder.
        TakeMarkerStore.write(TakeMarker(file: "next.mp4", startedAt: Date(), pid: 99_999_999), in: folder)
        deleter.ask(id)
        yes()
        XCTAssertEqual(door.gone.map(\.lastPathComponent), ["Hall"])
        XCTAssertEqual(list.recordings, [])
    }

    func testAReadOnItsWayDoesNotPutBackWhatWasDeletedOrDropWhatWasAdded() async throws {
        let door = Door()
        let (list, deleter, _, yes) = try await world(door)
        let other = root.appendingPathComponent("New")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try Data("y".utf8).write(to: other.appendingPathComponent("new.mp4"))
        deleter.ask(try XCTUnwrap(list.recordings.first?.id))
        list.refresh()
        yes()
        XCTAssertEqual(list.recordings.map(\.file.lastPathComponent), [])
        list.adopt(other.appendingPathComponent("new.mp4"))
        var seen: Set<[String]> = []
        list.changed = { [unowned list] in seen.insert(list.recordings.map(\.file.lastPathComponent)) }
        try await read(list)
        XCTAssertEqual(list.recordings.map(\.file.lastPathComponent), ["new.mp4"])
        XCTAssertFalse(seen.contains { $0 != ["new.mp4"] }, "\(seen)")
    }
}
