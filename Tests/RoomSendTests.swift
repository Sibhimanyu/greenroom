import XCTest

/// Send, on a stubbed sharing service: nothing is uploaded, asked or shown.
@MainActor final class RoomSendTests: XCTestCase {

    private final class Stub: RoomSendBackend {
        var signedIn = true
        var account: String? = "one"
        var connection = RoomSendConnection.connected
        var records: [String: ShareRecord] = [:]
        var fraction: Double?
        var shared: [(folder: URL, title: String, emails: [String])] = []
        var removed: [String] = []
        var turnedOff: [String] = []

        func refreshConnection() {}
        func connect() { connection = .connecting }
        func record(for folder: String) -> ShareRecord? { records[folder] }
        func uploading(_ folder: String) -> Double? { fraction }
        func problem(_ folder: String) -> String? { nil }
        func share(folder: URL, title: String, length: Double?, emails: [String]) {
            shared.append((folder, title, emails))
            var record = ShareRecord(folderPath: folder.path, title: title, recipients: emails, role: .viewer, note: "",
                                     options: ShareOptions())
            record.sessionID = "7"
            record.jobOpen = true
            records[folder.path] = record
        }
        func remove(_ email: String, folder: String) { removed.append(email) }
        func turnOff(folder: String) { turnedOff.append(folder) }
        func link(sessionID: String) -> String? { "https://example.test/session/?id=" + sessionID }

        var edited = false
        var editFails = false
        /// The video never arrives, so it cannot be put in place.
        var writesNothing = false
        var cut = "edit 1"
        /// What happened, in order.
        var steps: [String] = []
        func isEdited(_ file: URL) -> Bool { edited }
        func writeEdit(of file: URL, to destination: URL) async throws {
            struct Broken: Error {}
            if editFails { throw Broken() }
            steps.append("render")
            if writesNothing { return }
            try Data(cut.utf8).write(to: destination)
        }
        /// The copy finishes, when `finishes`.
        var finishes = true
        func whenIdle(_ folder: String) async {
            guard finishes, records[folder]?.jobOpen == true else { return }
            records[folder]?.jobOpen = false
            records[folder]?.lastUpdated = Date()
        }
        var updates = true
        func update(folder: String) async -> Bool {
            steps.append("update")
            return updates
        }
        func playEdit(folder: String) async { steps.append("play the edit") }

        var anyoneOffered = false
        func watchers(folder: String) -> (emails: Set<String>, web: Int?) { (Set(records[folder]?.recipients ?? []), 0) }
        func stopSharing(folder: String) async throws { turnedOff.append(folder) }
        func rename(folder: URL, to name: String) { steps.append("rename") }
        func refreshDetails(folder: URL) { steps.append("details") }
        var writing = false
        func isBeingWritten(_ file: URL) -> Bool { writing }
        var offFails = false
        var on: [String] = []
        /// What the service says about a link; nil when it cannot be asked.
        var serviceSays: Bool?
        func anyoneState(sessionID: String) async -> Bool? { serviceSays }
        var off: [String] = []
        /// What happens while the service is making the address.
        var duringOn: (() async -> Void)?
        func anyoneOn(sessionID: String) async throws -> String {
            steps.append("anyone on")
            on.append(sessionID)
            await duringOn?()
            return "https://example.test/watch/#token"
        }
        func anyoneOff(sessionID: String) async throws {
            struct Offline: Error {}
            if offFails { throw Offline() }
            // As the real request: a cancelled task sends nothing.
            try Task.checkCancellation()
            off.append(sessionID)
        }
    }

    private let stub = Stub()
    private lazy var sender = RoomSender { [stub] in stub }
    private let file = URL(fileURLWithPath: "/nowhere/Hall - 2026-12-24 10-00/a.mp4")

    /// A recording in a folder of its own on disk, for the edited video to be written beside.
    private func onDisk() throws -> RoomSender.Subject {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("RoomSendTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        let take = home.appendingPathComponent("talk.mp4")
        try Data("original".utf8).write(to: take)
        sender.settle = 0
        return .init(file: take, name: "Monday morning", length: 40, others: 0, received: false)
    }

    func testAFirstLinkOfAnEditedRecordingWaitsForTheEdit() async throws {
        let subject = try onDisk()
        stub.edited = true
        sender.open(subject)
        sender.add("maya@example.com")
        XCTAssertTrue(stub.shared.isEmpty, "nothing leaves before the edited video is there")
        XCTAssertNil(sender.card?.link)
        XCTAssertEqual(sender.card?.progress, "Getting your edit ready. You can leave this page.")
        XCTAssertEqual(sender.card?.people.map(\.state), ["When your edit is ready"])
        XCTAssertEqual(sender.preparing, [subject.file])
        sender.close()
        await sender.settled()
        XCTAssertEqual(stub.shared.map(\.emails), [["maya@example.com"]])
        XCTAssertEqual(try Data(contentsOf: RoomSender.editedFile(of: subject.file)), Data("edit 1".utf8))
        XCTAssertEqual(try Data(contentsOf: subject.file), Data("original".utf8))
        XCTAssertTrue(RoomSender.editedFile(of: subject.file).lastPathComponent.contains("edited"))
    }

    func testAnEditThatCannotBeReadIsNotSentAndTheCardSaysWhy() async throws {
        for file in ["talk.edit.json", "talk.rooms-edit.json"] {
            let subject = try onDisk()
            try Data(#"{"version":999}"#.utf8).write(to: subject.file.deletingLastPathComponent().appendingPathComponent(file))
            sender.open(subject)
            XCTAssertEqual(sender.card?.stage, .blocked(try XCTUnwrap(RoomEditStore.Unreadable().errorDescription)), file)
            sender.add("maya@example.com")
            sender.setAnyone(true)
            await sender.settled()
            XCTAssertTrue(stub.shared.isEmpty && stub.on.isEmpty, file)
        }
    }

    func testAnEditThatCannotBeMadeSendsNothing() async throws {
        let subject = try onDisk()
        stub.edited = true
        stub.editFails = true
        sender.open(subject)
        sender.add("maya@example.com")
        await sender.settled()
        XCTAssertTrue(stub.shared.isEmpty)
        XCTAssertEqual(sender.card?.problem, "The edit could not be made ready. Nothing was sent.")
        XCTAssertEqual(sender.card?.people.map(\.state), ["Not added yet"])
    }

    func testRemovingTheOnlyPersonWaitingSendsNothing() async throws {
        let subject = try onDisk()
        stub.edited = true
        sender.open(subject)
        sender.add("maya@example.com")
        sender.remove("maya@example.com")
        await sender.settled()
        XCTAssertTrue(stub.shared.isEmpty)
        XCTAssertNil(sender.card?.progress)
    }

    func testALaterEditReplacesWhatTheLinkPlays() async throws {
        let subject = try onDisk()
        sender.open(subject)
        sender.add("maya@example.com")
        XCTAssertEqual(stub.shared.count, 1, "not edited: the recording goes as it is")
        sender.edited(subject)
        await sender.settled()
        XCTAssertEqual(stub.steps, ["render", "update", "play the edit"])
        stub.cut = "edit 2"
        sender.edited(subject)
        await sender.settled()
        XCTAssertEqual(try Data(contentsOf: RoomSender.editedFile(of: subject.file)), Data("edit 2".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: RoomSender.owedMark(of: subject.file).path))
        XCTAssertEqual(stub.shared.count, 1, "nobody is asked again")
    }

    func testANewEditedVideoThatCannotBePutInPlaceLeavesTheOldOne() async throws {
        let subject = try onDisk()
        sender.open(subject)
        sender.add("maya@example.com")
        sender.edited(subject)
        await sender.settled()
        stub.writesNothing = true
        sender.edited(subject)
        await sender.settled()
        XCTAssertEqual(try? Data(contentsOf: RoomSender.editedFile(of: subject.file)), Data("edit 1".utf8))
        XCTAssertEqual(sender.card?.problem, "The edit could not be made ready. The link plays what it did before.")
    }

    func testAnEditOfARecordingWithNoLinkSendsNothing() async throws {
        let subject = try onDisk()
        stub.edited = true
        sender.edited(subject)
        await sender.settled()
        XCTAssertTrue(stub.steps.isEmpty && stub.shared.isEmpty)
    }

    func testALinkLeftBehindByQuittingCatchesUp() async throws {
        let subject = try onDisk()
        sender.open(subject)
        sender.add("maya@example.com")
        sender.resume(subject)
        await sender.settled()
        XCTAssertTrue(stub.steps.isEmpty)
        let mark = RoomSender.owedMark(of: subject.file)
        try FileManager.default.createDirectory(at: mark.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data().write(to: mark)
        sender.resume(subject)
        await sender.settled()
        XCTAssertEqual(stub.steps, ["render", "update", "play the edit"])
    }

    func testPeopleWaitingAreNotForgottenByQuitting() async throws {
        let subject = try onDisk()
        stub.edited = true
        stub.editFails = true
        sender.open(subject)
        sender.add("maya@example.com")
        await sender.settled()
        // Quit here, before the edit was ever made: another sender, the same disk.
        stub.editFails = false
        let next = RoomSender { [stub] in stub }
        next.settle = 0
        next.resume(subject)
        await next.settled()
        XCTAssertEqual(stub.shared.map(\.emails), [["maya@example.com"]])
        XCTAssertFalse(FileManager.default.fileExists(atPath: RoomSender.waitingMark(of: subject.file).path))
    }

    func testNobodyNewIsGivenAnEditedVideoThatIsBehind() async throws {
        let subject = try onDisk()
        stub.edited = true
        sender.open(subject)
        sender.add("maya@example.com")
        await sender.settled()
        // The editor saved another change and only marked it.
        stub.cut = "edit 2"
        try Data().write(to: RoomSender.owedMark(of: subject.file))
        sender.add("arun@example.com")
        XCTAssertEqual(stub.shared.count, 1, "not before the new video is there")
        await sender.settled()
        XCTAssertEqual(stub.shared.last?.emails, ["arun@example.com"])
        XCTAssertEqual(try Data(contentsOf: RoomSender.editedFile(of: subject.file)), Data("edit 2".utf8))
    }

    func testAnUpdateThatDidNotStartStaysOwed() async throws {
        let subject = try onDisk()
        sender.open(subject)
        sender.add("maya@example.com")
        stub.updates = false
        sender.edited(subject)
        await sender.settled()
        XCTAssertTrue(RoomSender.isBehind(subject.file))
        XCTAssertEqual(sender.card?.problem, "The edit could not be sent. The link plays the earlier version.")
    }

    func testTheCardSaysWhatPeopleGetOfAnEditedRecordingBeforeAnyoneIsAdded() throws {
        let subject = try onDisk()
        sender.open(subject)
        XCTAssertNil(sender.card?.note)
        stub.edited = true
        XCTAssertTrue(try XCTUnwrap(sender.card?.note).hasPrefix("They get your edit only"))
    }

    func testAFolderLinkSaysItWillNotTakeAnEdit() throws {
        let subject = try onDisk()
        var record = ShareRecord(folderPath: subject.folder, title: "Old", recipients: ["maya@example.com"], role: .viewer,
                                 note: "", options: ShareOptions())
        record.sessionID = "7"
        stub.records[subject.folder] = record
        stub.edited = true
        sender.open(.init(file: subject.file, name: subject.name, length: 40, others: 1, received: false))
        guard case .blocked(let why) = sender.card?.stage else { return XCTFail("a folder link") }
        XCTAssertTrue(why.contains("Your edit is not sent to it"))
        XCTAssertTrue(why.contains("Turn the link off to stop that."))
    }

    func testTheEditedLengthIsAskedOnceAndAgainAfterAChange() async {
        var length: Double? = 40
        var asked = 0
        let lengths = RoomEditedLengths { _ in
            asked += 1
            return length
        }
        let file = URL(fileURLWithPath: "/nowhere/a.mp4")
        var arrived = expectation(description: "first")
        lengths.changed = { arrived.fulfill() }
        XCTAssertNil(lengths.seconds(file))
        await fulfillment(of: [arrived], timeout: 2)
        XCTAssertEqual(lengths.seconds(file), 40)
        XCTAssertEqual(asked, 1)
        arrived = expectation(description: "second")
        length = 25
        lengths.changedEdit(file)
        await fulfillment(of: [arrived], timeout: 2)
        XCTAssertEqual(lengths.seconds(file), 25)
        XCTAssertEqual(asked, 2)
    }

    private func open(others: Int = 0, received: Bool = false) {
        sender.open(.init(file: file, name: "Monday morning", length: 60, others: others, received: received))
    }

    func testAddingPeopleSendsThisRecordingsFolderAndGivesALink() {
        open()
        XCTAssertNil(sender.card?.link)
        sender.add("maya@example.com, arun@example.com")
        XCTAssertEqual(stub.shared.map(\.emails), [["maya@example.com", "arun@example.com"]])
        XCTAssertEqual(stub.shared.first?.folder.lastPathComponent, "Hall - 2026-12-24 10-00")
        XCTAssertEqual(stub.shared.first?.title, "Monday morning")
        XCTAssertEqual(sender.card?.link, "https://example.test/session/?id=7")
        XCTAssertEqual(sender.card?.people.map(\.state), ["When the upload finishes", "When the upload finishes"])
        stub.fraction = 0.4
        XCTAssertEqual(sender.card?.progress, "Uploading to your cloud, 40%. You can leave this page.")
    }

    func testPeopleWaitingAreOnlyEverSentByTheAccountThatAddedThem() async throws {
        let subject = try onDisk()
        stub.edited = true
        sender.open(subject)
        sender.add("maya@example.com")
        stub.account = "two"
        XCTAssertEqual(sender.card?.people.map(\.email), [], "the other account does not see them")
        await sender.settled()
        XCTAssertTrue(stub.shared.isEmpty, "signed over while the edit was being made")
        let other = RoomSender { [stub] in stub }
        other.resume(subject)
        await other.settled()
        XCTAssertTrue(stub.shared.isEmpty)
        other.open(subject)
        other.add("arun@example.com")
        await other.settled()
        XCTAssertEqual(stub.shared.map(\.emails), [["arun@example.com"]])
        stub.account = "one"
        stub.records = [:]
        let back = RoomSender { [stub] in stub }
        back.settle = 0
        back.resume(subject)
        await back.settled()
        XCTAssertEqual(stub.shared.map(\.emails), [["arun@example.com"], ["maya@example.com"]])
        XCTAssertFalse(FileManager.default.fileExists(atPath: RoomSender.waitingMark(of: subject.file).path))
    }

    func testARecordingStillBeingWrittenCannotBeSent() {
        stub.writing = true
        open()
        sender.add("maya@example.com")
        XCTAssertTrue(stub.shared.isEmpty)
        XCTAssertEqual(sender.card?.stage, .blocked("It is still being recorded or saved. Send it once that is done."))
    }

    func testADeletedRecordingSendsNothingThatWasWaiting() async throws {
        let subject = try onDisk()
        stub.edited = true
        sender.open(subject)
        sender.add("maya@example.com")
        sender.forget(subject.file)
        await sender.settled()
        for _ in 0..<50 { await Task.yield() }
        XCTAssertTrue(stub.shared.isEmpty)
        XCTAssertNil(sender.card)
        XCTAssertFalse(FileManager.default.fileExists(atPath: RoomSender.waitingMark(of: subject.file).path))
    }

    func testANewNameGoesWithWhatIsStillWaiting() async throws {
        let subject = try onDisk()
        stub.edited = true
        sender.open(subject)
        sender.add("maya@example.com")
        sender.rename(subject.file, to: "Tuesday", alone: true)
        XCTAssertFalse(stub.steps.contains("details"), "the send that is coming carries the name")
        XCTAssertEqual(sender.card?.name, "Tuesday")
        await sender.settled()
        XCTAssertEqual(stub.shared.map(\.title), ["Tuesday"])
        sender.rename(subject.file, to: "Wednesday", alone: true)
        XCTAssertEqual(stub.steps.last, "details")
    }

    func testARenameRefreshesTheCopyOnlyWhenNoVideoWouldBeSent() {
        let video = ShareFile(path: "talk.mp4", size: 4, hash: "a")
        let details = ShareFile(path: "session.json", size: 9, hash: "new name")
        XCTAssertTrue(RoomSender.sendsNoVideo([video, details], uploaded: [video]))
        XCTAssertFalse(RoomSender.sendsNoVideo([video, details], uploaded: []))
        XCTAssertFalse(RoomSender.sendsNoVideo([ShareFile(path: "talk.mp4", size: 5, hash: "b")], uploaded: [video]))
    }

    func testWorkDriveTroubleSpeaksOfTheCardNotOfSettings() {
        open()
        let folder = file.deletingLastPathComponent().path
        for trouble in [ShareProblem.notConnected, .reconnect] {
            var record = ShareRecord(folderPath: folder, title: "Monday", recipients: [], role: .viewer, note: "",
                                     options: ShareOptions())
            record.lastProblem = trouble.message
            stub.records[folder] = record
            XCTAssertEqual(sender.card?.problem, "Connect WorkDrive, then send again.")
        }
        stub.records[folder]?.lastProblem = ShareProblem.noNetwork.message
        XCTAssertEqual(sender.card?.problem, ShareProblem.noNetwork.message)
    }

    func testAWrongAddressSendsNothing() {
        open()
        sender.add("maya@example.com, maya")
        XCTAssertTrue(stub.shared.isEmpty)
        XCTAssertEqual(sender.card?.problem, "\u{201C}maya\u{201D} is not an email address.")
    }

    func testTheCardSaysWhatIsMissingAndSendsNothing() {
        open()
        stub.signedIn = false
        XCTAssertEqual(sender.card?.stage, .signedOut)
        stub.signedIn = true
        stub.connection = .notConnected
        XCTAssertEqual(sender.card?.stage, .connect(waiting: false))
        sender.connect()
        XCTAssertEqual(sender.card?.stage, .connect(waiting: true))
        sender.add("maya@example.com")
        XCTAssertTrue(stub.shared.isEmpty)
    }

    func testARecordingThatSharesItsFolderCannotBeSent() {
        open(others: 2)
        guard case .blocked = sender.card?.stage else { return XCTFail("a link would show all three") }
        sender.add("maya@example.com")
        XCTAssertTrue(stub.shared.isEmpty)
        open(received: true)
        guard case .blocked = sender.card?.stage else { return XCTFail("someone else's") }
    }

    func testRemovingAndTurningOffReachTheService() {
        open()
        sender.add("maya@example.com")
        sender.remove("maya@example.com")
        sender.turnOff()
        XCTAssertEqual(stub.removed, ["maya@example.com"])
        XCTAssertEqual(stub.turnedOff, [file.deletingLastPathComponent().path])
        sender.close()
        XCTAssertNil(sender.card)
    }

    func testAPartBecomesARecordingOfItsOwnAndTheSourceIsOnlyRead() async throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("RoomSendTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let source = home.appendingPathComponent("long.mp4")
        try Data("original".utf8).write(to: source)

        let part = try await RoomSendPart.make(from: source, range: 10...39, name: "Maya on slides", in: home) { _, target, _ in
            try Data("part".utf8).write(to: target)
        }
        XCTAssertNotEqual(part.deletingLastPathComponent().path, home.path)
        XCTAssertEqual(SessionMetadata.load(in: part.deletingLastPathComponent()).title, "Maya on slides")
        XCTAssertEqual(try Data(contentsOf: source), Data("original".utf8))

        struct Broken: Error {}
        let before = try FileManager.default.contentsOfDirectory(atPath: home.path).sorted()
        do {
            _ = try await RoomSendPart.make(from: source, range: 10...39, name: "Again", in: home) { _, _, _ in throw Broken() }
            XCTFail("the cut failed")
        } catch {}
        do {
            _ = try await RoomSendPart.make(from: source, range: 10...10, name: "Nothing", in: home) { _, _, _ in }
            XCTFail("nothing to cut")
        } catch {}
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: home.path).sorted(), before)
    }

    func testOnlyInTheCloudMeansNoRecordingOfItOnThisMac() {
        func row(_ id: String, key: String, mine: Bool = true, ready: Bool = true) -> AccountRules.Row {
            var row = AccountRules.Row(id: id, title: "Town hall", started: Date(timeIntervalSince1970: 1_700_000_000),
                                       ownerName: "", mine: mine, youtubeID: "")
            row.cloud = CloudInfo(key: key, folderID: "f", ready: ready, size: 1, lengthSeconds: 90, updated: nil, versions: 0)
            return row
        }
        let here = RoomRecordingFile(file: URL(fileURLWithPath: "/nowhere/Hall/a.mp4"), date: Date(timeIntervalSince1970: 1_800_000_000),
                                     bytes: 1, libraryID: "2")
        let rows = [row("1", key: CarrierRules.packageKey(folderName: "Hall")), row("2", key: "x"), row("3", key: "y"),
                    row("4", key: "z", mine: false), row("5", key: "w", ready: false)]
        let away = RoomSessions.cloudOnly(rows, local: [here])
        XCTAssertEqual(away.map(\.id), ["3"])
        let list = RoomSessions.rows([here], cloud: away, rooms: [], facts: .init())
        XCTAssertEqual(list.map(\.cloudOnly), [false, true])
        XCTAssertEqual(list.map(\.length), ["", "1:30"])
    }

    // MARK: Editing (step 20 night 1, item 3)

    private func linked(_ subject: RoomSender.Subject) {
        var record = ShareRecord(folderPath: subject.folder, title: subject.name, recipients: ["maya@example.com"], role: .viewer,
                                 note: "", options: ShareOptions())
        record.sessionID = "7"
        stub.records[subject.folder] = record
    }

    func testASavedChangeMarksTheLinkAsBehindBeforeTheEditorIsLeft() async throws {
        let subject = try onDisk()
        stub.edited = true
        let mark = RoomSender.owedMark(of: subject.file)
        sender.owe(subject)
        XCTAssertFalse(FileManager.default.fileExists(atPath: mark.path), "a recording nobody has is not marked")
        linked(subject)
        sender.owe(subject)
        XCTAssertTrue(FileManager.default.fileExists(atPath: mark.path))
        XCTAssertTrue(stub.steps.isEmpty, "nothing is made while the editor is open")
        // Quit here: the next run finds the mark.
        sender.resume(subject)
        await sender.settled()
        XCTAssertEqual(stub.steps, ["render", "update", "play the edit"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: mark.path))
    }

    func testALinkThatCannotFollowTheEditIsSaid() throws {
        var subject = try onDisk()
        XCTAssertNil(sender.linkNote(subject))
        linked(subject)
        XCTAssertNil(sender.linkNote(subject))
        subject.others = 1
        XCTAssertNotNil(sender.linkNote(subject))
    }

    func testTheTemporaryVideoOfAPartGoesOnEveryWayOut() async throws {
        struct Broken: Error {}
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("RoomSendTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        let temporary = home.appendingPathComponent("room-part.mp4")
        for fails in [false, true] {
            try Data("part".utf8).write(to: temporary)
            _ = try? await RoomSendPart.make(from: temporary, range: 0...5, name: "Part", in: home,
                                             removingSource: true) { source, target, _ in
                if fails { throw Broken() }
                try FileManager.default.copyItem(at: source, to: target)
            }
            XCTAssertFalse(FileManager.default.fileExists(atPath: temporary.path), "failed: \(fails)")
        }
    }

    // MARK: Anyone with the link

    func testACloudOnlyRecordingsLinkIsTurnedOffFromItsPage() async {
        await sender.lookAway(session: "9")
        XCTAssertNil(sender.awayLine(session: "9"), "nothing is claimed when the service can't be asked")
        stub.serviceSays = true
        await sender.lookAway(session: "9")
        XCTAssertEqual(sender.awayLine(session: "9"), RoomSender.stillOpenWords)
        stub.offFails = true
        await sender.stopAway(session: "9")
        XCTAssertEqual(sender.awayLine(session: "9"), RoomSender.notStoppedWords)
        stub.offFails = false
        await sender.stopAway(session: "9")
        XCTAssertEqual(stub.off, ["9"])
        XCTAssertNil(sender.awayLine(session: "9"))
    }

    func testALinkTurnedOnFromAnotherMacShowsAndCanBeTurnedOff() async throws {
        let subject = try onDisk()
        var record = ShareRecord(folderPath: subject.folder, title: "Old", recipients: [], role: .viewer, note: "",
                                 options: ShareOptions())
        record.sessionID = "7"
        stub.records[subject.folder] = record
        stub.serviceSays = true
        sender.open(subject)
        for _ in 0..<50 where sender.card?.anyone?.on != true { await Task.yield() }
        XCTAssertEqual(sender.card?.anyone, .init(on: true, working: false), "offered off the switch, so it can be turned off")
        XCTAssertNil(sender.card?.link, "there is no address to copy")
        sender.setAnyone(false)
        await sender.settled()
        XCTAssertEqual(stub.off, ["7"])
    }

    func testAnyoneIsNotOfferedUntilItIsSwitchedOn() throws {
        sender.open(try onDisk())
        XCTAssertNil(sender.card?.anyone)
        sender.setAnyone(true)
        XCTAssertTrue(stub.shared.isEmpty)
    }

    func testAnyoneUploadsFirstThenGivesTheLink() async throws {
        let subject = try onDisk()
        stub.anyoneOffered = true
        sender.open(subject)
        XCTAssertEqual(sender.card?.anyone, .init())
        sender.setAnyone(true)
        XCTAssertEqual(sender.card?.anyone, .init(on: false, working: true))
        XCTAssertNil(sender.card?.link)
        await sender.settled()
        XCTAssertEqual(stub.shared.map(\.emails), [[]])
        XCTAssertEqual(stub.on, ["7"])
        XCTAssertEqual(sender.card?.anyone, .init(on: true, working: false))
        XCTAssertEqual(sender.card?.link, "https://example.test/watch/#token")
        sender.setAnyone(false)
        await sender.settled()
        XCTAssertEqual(stub.off, ["7"])
        XCTAssertEqual(sender.card?.anyone, .init())
    }

    func testAnyoneNeverOpensOnAnEditedRecordingBeforeItsEdit() async throws {
        let subject = try onDisk()
        stub.anyoneOffered = true
        stub.edited = true
        sender.open(subject)
        sender.setAnyone(true)
        XCTAssertTrue(stub.shared.isEmpty)
        await sender.settled()
        XCTAssertEqual(stub.steps.first, "render")
        XCTAssertEqual(stub.shared.count, 1)
        XCTAssertEqual(stub.on, ["7"])

        // A later edit reaches it too.
        stub.cut = "edit 2"
        sender.edited(subject)
        await sender.settled()
        XCTAssertEqual(try String(contentsOf: RoomSender.editedFile(of: subject.file), encoding: .utf8), "edit 2")
        XCTAssertTrue(stub.steps.contains("update"))
    }

    func testAnyoneStaysOffWhenTheEditOrTheUploadFails() async throws {
        let subject = try onDisk()
        stub.anyoneOffered = true
        stub.edited = true
        stub.editFails = true
        sender.open(subject)
        sender.setAnyone(true)
        await sender.settled()
        XCTAssertTrue(stub.on.isEmpty)
        XCTAssertTrue(stub.shared.isEmpty)
        stub.editFails = false
        stub.finishes = false
        sender.setAnyone(true)
        await sender.settled()
        XCTAssertTrue(stub.on.isEmpty)
        XCTAssertEqual(sender.card?.problem, "It is not in your cloud yet, so the link is not on. Try again.")
    }

    func testALinkThatCannotBeTurnedOffSaysSoAndStays() async throws {
        let subject = try onDisk()
        stub.anyoneOffered = true
        sender.open(subject)
        sender.setAnyone(true)
        await sender.settled()
        stub.offFails = true
        let off = await sender.endAnyone(subject.file)
        XCTAssertFalse(off)
        XCTAssertEqual(sender.card?.problem, "Could not turn it off. Try again.")
        XCTAssertEqual(sender.card?.anyone?.on, true)
        // Switched off by hand meanwhile: still shown, to be turned off.
        stub.anyoneOffered = false
        stub.offFails = false
        XCTAssertEqual(sender.card?.anyone?.on, true)
        sender.turnOff()
        await sender.settled()
        XCTAssertEqual(stub.off, ["7"])
        XCTAssertNil(sender.card?.anyone)
    }

    // MARK: A link for anyone that is called off while it is being made

    private func whileTurningOn(_ subject: RoomSender.Subject, _ act: @escaping @MainActor () async -> Void) async {
        stub.anyoneOffered = true
        sender.open(subject)
        let acted = expectation(description: "called off")
        stub.duringOn = {
            await act()
            acted.fulfill()
        }
        sender.setAnyone(true)
        await fulfillment(of: [acted], timeout: 5)
        for _ in 0..<200 { await Task.yield() }
        await sender.settled()
    }

    /// The service is slow enough that the switching off is all done before the address arrives.
    private func switchOffBeforeTheAnswer() async {
        sender.setAnyone(false)
        for _ in 0..<50 { await Task.yield() }
    }

    func testALinkSwitchedOffWhileItIsBeingMadeIsOff() async throws {
        let subject = try onDisk()
        await whileTurningOn(subject) { await self.switchOffBeforeTheAnswer() }
        XCTAssertEqual(stub.off, ["7"])
        XCTAssertNil(RoomSender.anyone(of: subject.file))
    }

    func testARecordingDeletedWhileItsLinkIsBeingMadeLeavesNoLinkAndNoFolder() async throws {
        let subject = try onDisk()
        await whileTurningOn(subject) {
            self.sender.forget(subject.file)
            try? FileManager.default.removeItem(atPath: subject.folder)
        }
        XCTAssertEqual(stub.off, ["7"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: subject.folder), "the folder is not made again")
    }

    func testALinkThatCannotBeCalledBackShowsAsOn() async throws {
        let subject = try onDisk()
        stub.offFails = true
        await whileTurningOn(subject) { await self.switchOffBeforeTheAnswer() }
        XCTAssertEqual(sender.card?.anyone?.on, true, "still open, so it can be turned off")
        XCTAssertEqual(sender.card?.problem, "Could not turn it off. Try again.")
    }

    func testStoppingSharingForADeleteEndsALinkStillOnItsWay() async throws {
        let subject = try onDisk()
        stub.anyoneOffered = true
        stub.edited = true
        sender.settle = 0
        sender.open(subject)
        sender.setAnyone(true)
        let stopped = await sender.stopSharing([subject.file]) {}
        XCTAssertNil(stopped)
        for _ in 0..<200 { await Task.yield() }
        await sender.settled()
        XCTAssertTrue(stub.on.isEmpty)
        XCTAssertTrue(stub.shared.isEmpty, "nothing is uploaded after sharing was stopped")
    }
}

/// A video made only to draw reactions on is never called an edit.
final class RoomSendReactionWordsTests: XCTestCase {
    private func words(_ card: RoomSend) -> String {
        var all = [card.note, card.progress, card.problem].compactMap { $0 } + card.people.map(\.state)
        if case .blocked(let why) = card.stage { all.append(why) }
        return all.joined(separator: " ")
    }

    func testAVideoWithOnlyItsReactionsDrawnIsNeverCalledAnEdit() {
        var facts = RoomSendFacts(name: "Take")
        facts.edited = { true }
        facts.waiting = ["a@example.com"]
        facts.preparing = true
        facts.written = 40
        facts.problem = "The edit could not be sent. The link plays the earlier version."
        XCTAssertTrue(words(facts.card).contains("your edit"), "the person's own changes are still called one")

        facts.onlyReactions = { true }
        let card = facts.card
        XCTAssertTrue(card.onlyReactions)
        XCTAssertFalse(words(card).lowercased().contains("edit"), words(card))
        XCTAssertEqual(card.progress?.hasPrefix("Getting your video ready, 40%."), true, "progress shows as for an edit")
    }

    func testEverySentenceAboutAnEditHasItsOwnWords() {
        for line in ["They get your edit only. The original stays on this Mac, not in your cloud.",
                     "You stopped the copy, so your edit is not in your cloud.",
                     "Your edit is not in your cloud yet. Anyone with the link still sees the earlier version, "
                        + "which may show what you removed. Press Send your edit to send it.",
                     RoomSender.unkeptWords, "The edit could not be made ready."] {
            XCTAssertFalse(RoomSendReactionsOnly.said(line).lowercased().contains("edit"), line)
        }
    }
}
