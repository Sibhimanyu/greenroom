import XCTest

/// The old editor's files and damaged side files, in what rooms makes and shares (night 2, round 16).
@MainActor final class RoomEditOldTests: XCTestCase {
    private var folder: URL!
    private var take: URL!
    private var roomsWereOn = false

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("RoomEditOldTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("shared edit"), withIntermediateDirectories: true)
        take = folder.appendingPathComponent("talk.mp4")
        try Data("original".utf8).write(to: take)
        roomsWereOn = RoomShareEditedOnly.roomsOn
        RoomShareEditedOnly.roomsOn = true
    }

    override func tearDownWithError() throws {
        RoomShareEditedOnly.roomsOn = roomsWereOn
        try? FileManager.default.removeItem(at: folder)
    }

    private func cut(_ take: URL) -> RoomEditDocument {
        var doc = RoomEditDocument()
        doc.apply { $0.changes.append(.init(kind: .remove, spans: [.init(start: 1, end: 2)])) }
        XCTAssertTrue(RoomEditStore.save(doc, for: take))
        return doc
    }

    private func hideInOldEditor() {
        var removals = TimelineEdits()
        removals.hiddenChatIDs = ["secret-message"]
        removals.hiddenReactionIDs = ["secret-reaction"]
        XCTAssertTrue(TakeFolder.saveRemovals(removals, for: take))
    }

    private func made(_ doc: RoomEditDocument) -> TakeEditDocument {
        RoomEditRender.compile(takeDuration: 12, old: RoomEditRender.old(for: take, rooms: doc), changes: doc.changes)
    }

    private func editedVideo(age: TimeInterval) throws {
        let edited = RoomSender.editedFile(of: take)
        try Data("cut".utf8).write(to: edited)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: edited.path)
    }

    /// By name: the folder's path can come back through /private.
    private var shared: [String]? { RoomShareEditedOnly.videos(in: folder)?.map(\.lastPathComponent) }

    // MARK: 1. What the old editor hid stays hidden

    func testChatHiddenInTheOldEditorStaysHiddenInARoomsEdit() {
        hideInOldEditor()
        let edit = made(cut(take))
        XCTAssertEqual(edit.removals.hiddenChatIDs, ["secret-message"])
        XCTAssertEqual(edit.removals.hiddenReactionIDs, ["secret-reaction"])
    }

    func testItStaysHiddenWhenTheOldEditorsOtherChangesAreTakenBack() {
        hideInOldEditor()
        var doc = cut(take)
        doc.takeBackOld(joins: [])
        XCTAssertEqual(made(doc).removals.hiddenChatIDs, ["secret-message"])
        XCTAssertTrue(RoomEditRender.hasEdit(take: take), "so a copy or a link is drawn without it")
    }

    func testOnlyItsOwnRowBringsTheHiddenChatBackAndSaysWhat() {
        hideInOldEditor()
        var doc = cut(take)
        let old = RoomOldEdit.read(take).document
        let rows = RoomEditDrawn.rows([], files: RoomEditRender.files(takeDuration: 12, old: nil, changes: []), old: old,
                                      names: { $0 })
        XCTAssertEqual(rows.map(\.title), ["Hidden in the old editor"])
        XCTAssertEqual(rows.map(\.detail), ["Taking it back shows 1 message and 1 reaction again."])
        doc.takeBackEverything(of: old)
        XCTAssertEqual(made(doc).removals.hiddenChatIDs, ["secret-message"], "not part of everything")
        doc.takeBack(row: RoomEditState.hiddenRow, of: old, joins: [])
        XCTAssertTrue(made(doc).removals.isEmpty)
        // Something hidden there afterwards is hidden here too.
        var more = old.removals
        more.hiddenChatIDs.insert("another")
        XCTAssertTrue(TakeFolder.saveRemovals(more, for: take))
        XCTAssertEqual(made(doc).removals.hiddenChatIDs, ["another"])
        doc.undo()
        XCTAssertEqual(made(doc).removals.hiddenChatIDs, ["secret-message", "another"])
    }

    // MARK: 2. A later hide or cut in the old editor

    func testABlurMadeAfterTheOldChangesWereTakenBackIsStillHidden() {
        var old = TakeEditDocument()
        old.cuts = [.init(id: UUID(), start: 1, end: 2)]
        XCTAssertTrue(TakeFolder.saveEdit(old, for: take))
        var doc = cut(take)
        doc.takeBack(row: RoomEditState.oldRow, of: RoomOldEdit.read(take).document, joins: [])
        XCTAssertEqual(made(doc).cuts.count, 1, "the rooms cut alone")
        old.annotations = [.init(id: UUID(), kind: "blur", rect: NormRect(x: 0, y: 0, width: 0.5, height: 0.5), start: 3,
                                 end: 4, text: "", color: "")]
        XCTAssertTrue(TakeFolder.saveEdit(old, for: take))
        XCTAssertEqual(made(doc).cuts.count, 1, "what was taken back stays so")
        XCTAssertEqual(made(doc).annotations.filter { $0.kind == "blur" }.count, 1)
    }

    func testAnEarlierVideoIsMadeAgainBeforeAnyoneNewGetsIt() async throws {
        let stub = RoomSendStandIn()
        let sender = RoomSender { stub }
        sender.settle = 0
        let subject = RoomSender.Subject(file: take, name: "Talk", length: 12, others: 0, received: false)
        try editedVideo(age: 60)
        XCTAssertFalse(RoomShareEditedOnly.isOutdated(take))
        hideInOldEditor()
        stub.edited = true
        XCTAssertTrue(sender.isStale(subject))
        XCTAssertEqual(RoomSessionsScan.owing([folder]), [folder], "found again after a quit")
        sender.open(subject)
        sender.add("maya@example.com")
        XCTAssertTrue(stub.shared.isEmpty, "not the earlier video")
        await sender.settled()
        XCTAssertEqual(stub.shared.map(\.emails), [["maya@example.com"]])
        XCTAssertFalse(RoomShareEditedOnly.isOutdated(take))
    }

    func testALaterCutInTheOldEditorStalesTheEditedVideo() throws {
        _ = cut(take)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -90)],
                                              ofItemAtPath: RoomEditStore.url(for: take).path)
        try editedVideo(age: 60)
        XCTAssertEqual(shared, ["talk edited.mp4"])
        hideInOldEditor()
        XCTAssertEqual(shared, [], "the earlier video still shows it")
    }

    // MARK: 3. A file of no bytes

    /// The old editor’s files only: a rooms edit of no bytes holds everything (`RoomWhatMayGoTests`).
    func testASideFileOfNoBytesBlocksNothing() throws {
        let voices = VoiceStore.folder(for: take)
        try FileManager.default.createDirectory(at: voices, withIntermediateDirectories: true)
        for file in [TakeFiles.url(.edit, for: take), TakeFiles.url(.removals, for: take), TakeFiles.url(.arrangement, for: take),
                     VoiceMixStore.url(in: voices)] {
            try Data().write(to: file)
            XCTAssertNil(RoomEditRender.refusal(for: take), file.lastPathComponent)
            XCTAssertNil(shared, file.lastPathComponent)
            try Data("half".utf8).write(to: file)
            XCTAssertNotNil(RoomEditRender.refusal(for: take), "bytes that cannot be read: \(file.lastPathComponent)")
            try FileManager.default.removeItem(at: file)
        }
    }

    func testAnEmptyEditFileDoesNotHideTheOlderFiles() throws {
        hideInOldEditor()
        let older = TakeFiles.url(.removals, for: take)
        var removals = TimelineEdits()
        removals.hiddenChatIDs = ["secret-message"]
        try XCTUnwrap(TimelineEditsStore.encode(removals)).write(to: older)
        try Data().write(to: TakeFiles.url(.edit, for: take))
        XCTAssertEqual(made(cut(take)).removals.hiddenChatIDs, ["secret-message"])
    }

    func testAFileThatCannotBeReadHoldsAnOrdinaryCopyUntilItIsMended() throws {
        // Either edit file: nothing is taken off an ordinary copy, because the folder is not sent at all.
        for file in [TakeFiles.url(.edit, for: take), RoomEditStore.url(for: take)] {
            try Data("half".utf8).write(to: file)
            XCTAssertNotNil(RoomShareEditedOnly.hold(in: folder), file.lastPathComponent)
            XCTAssertNil(shared, file.lastPathComponent)
            try FileManager.default.removeItem(at: file)
            XCTAssertNil(RoomShareEditedOnly.hold(in: folder), file.lastPathComponent)
        }
    }

    // MARK: 4. A way out

    private func open() async throws -> RoomEditModel {
        try FileManager.default.removeItem(at: take)
        try await RoomEditFixtures.clip(take, seconds: 6, on: [1...2])
        RoomEditWordsFile(words: [], verbatim: true).save(for: take)
        let model = RoomEditModel(take: take, name: "Made up", done: {}, sendPart: { _, _, _ in })
        try await RoomEditFixtures.settle(model)
        return model
    }

    private var names: [String] { (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] }

    func testStartingAgainSetsTheUnreadableFilesAsideAndLeavesNoEdit() async throws {
        for bad in ["rooms-edit", "edit", "arrange"] {
            _ = cut(take)
            hideInOldEditor()
            let file = take.deletingPathExtension().appendingPathExtension(bad + ".json")
            // The older files are only read where there is no edit file.
            if bad == "arrange" { try? FileManager.default.removeItem(at: TakeFiles.url(.edit, for: take)) }
            try Data("half".utf8).write(to: file)
            let model = try await open()
            defer { model.close() }
            XCTAssertTrue(model.state.canStartAgain, bad)
            var asked = 0
            model.confirmStartAgain = { asked += 1; return false }
            model.actions.startAgain()
            XCTAssertEqual(try Data(contentsOf: file), Data("half".utf8), "nothing without a yes, \(bad)")
            model.confirmStartAgain = { asked += 1; return true }
            model.actions.startAgain()
            try await RoomEditFixtures.settle(model)
            XCTAssertEqual(asked, 2)
            XCTAssertNil(RoomEditRender.refusal(for: take), bad)
            XCTAssertFalse(model.state.canStartAgain, bad)
            XCTAssertNil(model.state.problem, bad)
            XCTAssertTrue(model.state.canSendPart, bad)
            XCTAssertEqual(model.state.changes, [], bad)
            XCTAssertFalse(RoomEditRender.hasEdit(take: take), "the recording as it was made, \(bad)")
            let kept = try XCTUnwrap(names.first { $0.hasPrefix("talk.\(bad).unreadable-") }, bad)
            XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent(kept)), Data("half".utf8))
            for name in names where name.hasPrefix("talk.") && name != "talk.mp4" {
                try FileManager.default.removeItem(at: folder.appendingPathComponent(name))
            }
        }
    }

    func testARecordingWithReadableEditsOffersNoStartingAgain() async throws {
        hideInOldEditor()
        _ = cut(take)
        let model = try await open()
        defer { model.close() }
        XCTAssertFalse(model.state.canStartAgain)
        XCTAssertEqual(RoomAskFirst.startAgain.returns(), 1, "not by a reflex Return")
    }

    func testDeleteTakesTheRoomsEditSetAsideToo() throws {
        let second = folder.appendingPathComponent("second.mp4")
        try Data().write(to: second)
        let aside = folder.appendingPathComponent("talk.rooms-edit.unreadable-20261226T000000.json")
        try Data("half".utf8).write(to: aside)
        guard case .files(let files) = RoomSessions.removal(of: take, others: [second], clipExports: { _ in [] }) else {
            return XCTFail("the folder")
        }
        XCTAssertTrue(files.map(\.lastPathComponent).contains(aside.lastPathComponent))
    }

    func testASaveInTheOldEditorWhileTheVideoIsWrittenWritesItAgain() async throws {
        let stub = RoomSendStandIn()
        stub.edited = true
        let sender = RoomSender { stub }
        sender.settle = 0
        var renders = 0
        stub.duringRender = { [self] in
            renders += 1
            if renders == 1 { hideInOldEditor() }
        }
        sender.open(.init(file: take, name: "Talk", length: 12, others: 0, received: false))
        sender.add("maya@example.com")
        await sender.settled()
        XCTAssertEqual(renders, 2)
        XCTAssertEqual(stub.shared.count, 1)
    }

    // MARK: 5. Read once for a change of its files

    private func large() {
        var doc = RoomEditDocument()
        for i in 0..<500 {
            doc.changes.append(.init(kind: .remove, spans: [.init(start: Double(i) * 14, end: Double(i) * 14 + 1)]))
        }
        for _ in 0..<60 { doc.history.append(.init(changes: doc.changes, ignoresOld: false)) }
        XCTAssertTrue(RoomEditStore.save(doc, for: take))
    }

    /// What the Send card asks at each drawing.
    private func look() -> Double {
        let start = DispatchTime.now().uptimeNanoseconds
        XCTAssertNil(RoomEditRender.refusal(for: take))
        XCTAssertTrue(RoomEditRender.hasEdit(take: take))
        return Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
    }

    func testALargeEditThatHasNotChangedIsNotReadAgain() throws {
        large()
        let first = look(), second = look()
        print("500 changes: first look \(first) ms, second \(second) ms")
        XCTAssertLessThan(second, 5)
    }

    func testAChangeMadeToTheFileFromOutsideIsSeen() throws {
        let url = RoomEditStore.url(for: take)
        try Data(#"{"version":1,"changes":[],"ignoresOld":true,"history":[]}"#.utf8).write(to: url)
        XCTAssertNil(RoomEditRender.refusal(for: take))
        // The same length and the same date: only the content and the file's own change time differ.
        let date = try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date)
        try Data(#"{"version":9,"changes":[],"ignoresOld":true,"history":[]}"#.utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        XCTAssertNotNil(RoomEditRender.refusal(for: take))
    }

    // MARK: 5. A read that failed once

    /// No file descriptor free: the file is as it was, and only the reading of it fails.
    private func whileNothingCanBeOpened(_ body: () -> Void) {
        var was = rlimit()
        getrlimit(RLIMIT_NOFILE, &was)
        var none = was
        none.rlim_cur = 0
        setrlimit(RLIMIT_NOFILE, &none)
        defer { setrlimit(RLIMIT_NOFILE, &was) }
        body()
    }

    func testAFailedReadIsTriedAgainAtTheNextLook() throws {
        _ = cut(take)
        hideInOldEditor()
        try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: RoomEditStore.url(for: take).path)
        try FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: TakeFiles.url(.edit, for: take).path)
        whileNothingCanBeOpened {
            XCTAssertEqual(RoomEditStore.read(for: take), .unreadable)
            XCTAssertNotNil(RoomOldEdit.read(take).problem)
        }
        XCTAssertNotEqual(RoomEditStore.read(for: take), .unreadable)
        XCTAssertNil(RoomOldEdit.read(take).problem)
        XCTAssertNil(RoomEditRender.refusal(for: take))
    }

    func testStartingAgainDoesNothingToAnEditThatCanBeReadAfterAll() throws {
        _ = cut(take)
        hideInOldEditor()
        let before = try Data(contentsOf: RoomEditStore.url(for: take))
        XCTAssertTrue(RoomOldEdit.startAgain(take))
        XCTAssertEqual(try Data(contentsOf: RoomEditStore.url(for: take)), before)
        XCTAssertEqual(RoomOldEdit.setAside(of: take), [])
    }

    // MARK: 6. An old file dated ahead of this Mac's clock

    private func dated(_ url: URL, _ age: TimeInterval) throws {
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: url.path)
    }

    func testAnOldFileFromTheFutureMakesTheVideoOnce() async throws {
        hideInOldEditor()
        try dated(TakeFiles.url(.edit, for: take), -86_400)
        let stub = RoomSendStandIn()
        stub.edited = true
        var writes = 0
        stub.duringRender = { writes += 1 }
        let sender = RoomSender { stub }
        sender.settle = 0
        let subject = RoomSender.Subject(file: take, name: "Talk", length: 12, others: 0, received: false)
        sender.prepare(subject, after: 0)
        for _ in 0..<200 where writes < 3 { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertEqual(writes, 1)
        await sender.settled()
        XCTAssertFalse(RoomShareEditedOnly.isOutdated(take))
        XCTAssertEqual(shared, ["talk edited.mp4"])
        // Changed there since: by what it says, whatever its date.
        var removals = TimelineEdits()
        removals.hiddenChatIDs = ["secret-message", "another"]
        XCTAssertTrue(TakeFolder.saveRemovals(removals, for: take))
        try dated(TakeFiles.url(.edit, for: take), 86_400)
        XCTAssertTrue(RoomShareEditedOnly.isOutdated(take))
        XCTAssertEqual(shared, [])
    }

    // MARK: 7. Taken back before what was taken was noted

    private let blur = TakeEditDocument.Annotation(id: UUID(), kind: "blur", rect: NormRect(x: 0, y: 0, width: 0.5, height: 0.5),
                                                   start: 3, end: 4, text: "", color: "")

    /// A rooms edit as an earlier build left it: taken back, with no note of what.
    private func takenBackBefore(then: (inout RoomEditDocument) -> Void = { _ in }) throws -> TakeEditDocument {
        var old = TakeEditDocument()
        old.cuts = [.init(id: UUID(), start: 1, end: 2)]
        XCTAssertTrue(TakeFolder.saveEdit(old, for: take))
        try dated(TakeFiles.url(.edit, for: take), 300)
        var doc = RoomEditDocument()
        doc.apply { $0.ignoresOld = true }
        then(&doc)
        XCTAssertTrue(RoomEditStore.save(doc, for: take))
        try dated(RoomEditStore.url(for: take), 200)
        return old
    }

    private func current() -> RoomEditDocument {
        guard case .readable(let doc) = RoomEditStore.read(for: take) else { XCTFail(); return RoomEditDocument() }
        return doc
    }

    private var blurs: Int { made(current()).annotations.filter { $0.kind == "blur" }.count }

    private var oldRowShows: Bool {
        RoomEditDrawn.rows([], files: RoomEditRender.files(takeDuration: 12, old: nil, changes: []),
                           old: RoomEditRender.old(for: take, rooms: current()), names: { $0 })
            .contains { $0.id == RoomEditState.oldRow }
    }

    func testABlurAddedSinceIsUsed() throws {
        var old = try takenBackBefore()
        XCTAssertNil(RoomEditRender.old(for: take, rooms: current()), "untouched since: taken back as it was")
        try editedVideo(age: 100)
        XCTAssertFalse(RoomShareEditedOnly.isOutdated(take))
        old.annotations = [blur]
        XCTAssertTrue(TakeFolder.saveEdit(old, for: take))
        XCTAssertEqual(blurs, 1)
        XCTAssertTrue(oldRowShows)
        XCTAssertTrue(RoomShareEditedOnly.isOutdated(take), "the earlier video shows it")
        XCTAssertEqual(shared, [])
    }

    func testWhatCannotBeToldApartIsHidden() throws {
        _ = try takenBackBefore { $0.apply { $0.changes.append(.init(kind: .remove, spans: [.init(start: 5, end: 6)])) } }
        // Saved again after the take back: nothing says when the old file was last part of it.
        XCTAssertEqual(made(current()).cuts.count, 2)
        XCTAssertTrue(oldRowShows)
        var doc = current()
        doc.takeBack(row: RoomEditState.oldRow, of: RoomOldEdit.read(take).document, joins: [])
        XCTAssertTrue(RoomEditStore.save(doc, for: take))
        XCTAssertEqual(made(current()).cuts.count, 1, "taken back again, and noted")
        XCTAssertFalse(oldRowShows)
    }

    func testWhatWasTakenBackStaysSoThroughTheNextChange() throws {
        _ = try takenBackBefore()
        var doc = current()
        doc.apply { $0.changes.append(.init(kind: .remove, spans: [.init(start: 5, end: 6)])) }
        XCTAssertTrue(RoomEditStore.save(doc, for: take))
        XCTAssertEqual(made(current()).cuts.count, 1)
        doc = current()
        doc.undo()
        XCTAssertTrue(RoomEditStore.save(doc, for: take))
        XCTAssertNil(RoomEditRender.old(for: take, rooms: current()))
    }
}
