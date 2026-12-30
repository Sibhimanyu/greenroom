import AVFoundation
import XCTest

/// The editor made certain (night 2, round 11): the faults found, one test each. Made-up recordings in a temporary
/// folder; no window.
@MainActor final class RoomEditCertainTests: XCTestCase {
    private var folder: URL!
    private var models: [RoomEditModel] = []

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("RoomEditCertainTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        for model in models {
            model.close()
            try await RoomEditFixtures.settle(model)
        }
        models = []
        try? FileManager.default.removeItem(at: folder)
    }

    /// Ten seconds: nobody speaks for the first five, unless said otherwise.
    private func take(_ name: String = "one", on: [ClosedRange<Double>] = [5...10], seconds: Double = 10) async throws -> URL {
        let clip = folder.appendingPathComponent("\(name)-source.mp4")
        try await RoomEditFixtures.clip(clip, seconds: seconds, on: on)
        return try RoomEditFixtures.take(from: clip, in: folder.appendingPathComponent(name))
    }

    private func open(_ take: URL, sendPart: @escaping (URL, ClosedRange<Double>, String) -> Void = { url, _, _ in
        try? FileManager.default.removeItem(at: url)
    }) async throws -> RoomEditModel {
        let model = RoomEditModel(take: take, name: "Made up", done: {}, sendPart: sendPart)
        models.append(model)
        try await RoomEditFixtures.settle(model)
        return model
    }

    private func wholeChanges(_ model: RoomEditModel, _ note: String = "", line: UInt = #line) {
        for change in model.document.changes where [.remove, .faster, .hide, .text, .picture].contains(change.kind) {
            XCTAssertFalse(change.spans.isEmpty, "\(change.kind) with nothing in it \(note)", line: line)
        }
    }

    func testHidingAtTheVeryEndHidesSomething() async throws {
        let model = try await open(try await take())
        model.actions.seek(10)
        model.actions.hideSomething()
        wholeChanges(model)
        XCTAssertEqual(model.state.changes.count, 1)
        let span = try XCTUnwrap(model.document.changes.first?.spans.first)
        XCTAssertGreaterThan(span.length, 1)
        XCTAssertEqual(model.state.marks.count, 1, "and it can be seen and placed")
    }

    func testAPickNeverOutlivesWhatItPicked() async throws {
        let take = try await take()
        let other = folder.appendingPathComponent("other.mp4")
        try await RoomEditFixtures.clip(other, seconds: 3, on: [0...3])
        RoomEditWordsFile(words: [], verbatim: true).save(for: other)
        let model = try await open(take)
        model.chooseFile = { _, _ in other }
        model.actions.addRecording()
        try await RoomEditFixtures.settle(model)
        model.actions.pick(11...12)
        model.actions.takeBack(try XCTUnwrap(model.state.changes.first?.id))
        XCTAssertLessThanOrEqual(model.state.picked?.upperBound ?? 0, model.state.duration + 0.001)
        model.actions.faster()
        wholeChanges(model)
    }

    func testAPressBeforeTheRecordingIsReadLosesNothing() async throws {
        let take = try await take()
        var doc = RoomEditDocument()
        doc.apply { $0.changes.append(RoomEditChange(kind: .remove, spans: [RoomEditSpan(start: 1, end: 2)])) }
        XCTAssertTrue(RoomEditStore.save(doc, for: take))
        let model = RoomEditModel(take: take, name: "Made up", done: {}, sendPart: { _, _, _ in })
        models.append(model)
        model.actions.hideSomething()
        model.actions.trim(3, nil)
        try await RoomEditFixtures.settle(model)
        XCTAssertEqual(RoomEditStore.read(for: take), .readable(doc))
        XCTAssertEqual(model.document, doc)
    }

    func testUndoneToTheStartCanStillBeRedoneWhenOpenedAgain() async throws {
        let take = try await take()
        let first = try await open(take)
        first.actions.pick(1...2)
        first.actions.remove()
        let made = first.document.changes
        first.actions.undo()
        XCTAssertTrue(first.state.canRedo)
        first.close()
        let again = try await open(take)
        XCTAssertTrue(again.state.canRedo)
        again.actions.redo()
        XCTAssertEqual(again.document.changes, made)
    }

    func testAChangeThatWouldLeaveNothingIsNotMadeAndIsSaid() async throws {
        let model = try await open(try await take())
        model.actions.pick(0...10)
        model.actions.remove()
        XCTAssertTrue(model.document.changes.isEmpty)
        XCTAssertNotNil(model.state.problem)
        model.actions.trim(6, nil)
        model.actions.trim(nil, 4)   // the end handle dragged past the start one
        XCTAssertGreaterThan(model.state.kept, 0.04)
        XCTAssertEqual(model.document.changes.count, 1)
    }

    func testTidyUpSaysTheLengthItMakes() async throws {
        let model = try await open(try await take(on: [0...1, 7...8]))
        model.actions.pick(2...6)
        model.actions.faster()
        model.actions.openTidy()
        guard case .tidy(let tidy) = model.state.card else { return XCTFail("no card") }
        XCTAssertFalse(tidy.found.isEmpty)
        model.actions.applyTidy()
        XCTAssertEqual(model.state.kept, tidy.after, accuracy: 0.05)
    }

    func testTidyUpLooksAgainAfterAChangeMadeUnderIt() async throws {
        let model = try await open(try await take(on: [0...1, 7...8]))
        model.actions.openTidy()
        model.actions.trim(nil, 4)   // on the strip, with the card up
        guard case .tidy(let tidy) = model.state.card else { return XCTFail("no card") }
        for range in tidy.found.flatMap(\.ranges) {
            XCTAssertFalse(RoomRanges.covers(range.lowerBound, range.upperBound, in: model.state.removed), "\(range) is gone already")
        }
        model.actions.applyTidy()
        XCTAssertEqual(model.state.kept, tidy.after, accuracy: 0.05)
    }

    func testTheStartHandleStillWorksAfterTidyUp() async throws {
        let model = try await open(try await take())
        model.actions.trim(1, nil)
        model.actions.openTidy()
        model.actions.applyTidy()
        XCTAssertGreaterThan(model.state.startsAt, 3)
        model.actions.trim(2, nil)
        XCTAssertEqual(model.state.startsAt, 2, accuracy: 0.05)
    }

    func testTheOldEditorsChangesTakenBackLeaveNoEmptyRows() async throws {
        let take = try await take()
        let other = folder.appendingPathComponent("other.mp4")
        try await RoomEditFixtures.clip(other, seconds: 3, on: [0...3])
        RoomEditWordsFile(words: [], verbatim: true).save(for: other)
        var old = TakeEditDocument()
        old.joins = [.init(id: UUID(), path: other.path, trimStart: 0, trimEnd: 3, duration: 3)]
        XCTAssertTrue(TakeFolder.saveEdit(old, for: take))
        let model = try await open(take)
        model.actions.pick(11...12)
        model.actions.remove()
        model.actions.takeBack(try XCTUnwrap(model.state.changes.first?.id))   // "Changes made in the old editor"
        XCTAssertEqual(model.state.changes, [])
        model.actions.undo()
        XCTAssertEqual(model.state.changes.count, 2, "and both come back together")
    }

    func testAChosenBoxThatLeavesTheScreenLetsTheArrowsGo() async throws {
        let model = try await open(try await take())
        model.actions.pick(1...3)
        model.actions.hideSomething()
        XCTAssertNotNil(model.state.chosenBox)
        model.actions.seek(8)
        XCTAssertNil(model.state.chosenBox, "the arrows move along the recording again")
    }

    func testTheEndHandleAfterAJoinBringsNothingBack() async throws {
        let take = try await take()
        let other = folder.appendingPathComponent("other.mp4")
        try await RoomEditFixtures.clip(other, seconds: 3, on: [0...3])
        RoomEditWordsFile(words: [], verbatim: true).save(for: other)
        let model = try await open(take)
        model.actions.trim(nil, 8)
        model.chooseFile = { _, _ in other }
        model.actions.addRecording()
        try await RoomEditFixtures.settle(model)
        model.actions.trim(nil, 12)
        XCTAssertTrue(RoomRanges.contains(9, in: model.state.removed), "removed before the join: it stays removed")
        XCTAssertEqual(model.state.endsAt, 12, accuracy: 0.05)
    }

    func testARecordingThatIsGoneTakesNoChangeAndSaysSo() async throws {
        let take = try await take()
        let model = try await open(take)
        try FileManager.default.removeItem(at: take)
        model.actions.pick(1...2)
        model.actions.remove()
        XCTAssertNotNil(model.state.problem)
        XCTAssertEqual(RoomEditStore.read(for: take), .missing)
        let never = try await open(folder.appendingPathComponent("never/Take.mp4"))
        XCTAssertNotNil(never.state.problem)
        never.actions.hideSomething()
        XCTAssertTrue(never.document.changes.isEmpty)
    }

    func testAFileThatCannotBeAddedIsSaid() async throws {
        let model = try await open(try await take())
        let bad = folder.appendingPathComponent("notes.wav")
        try Data("no sound".utf8).write(to: bad)
        model.chooseFile = { _, _ in bad }
        model.actions.addMusic()
        try await RoomEditFixtures.settle(model)
        XCTAssertNotNil(model.state.problem, "music")
        XCTAssertTrue(model.document.changes.isEmpty)
    }

    func testTheLineAboutAnEarlierEditStays() async throws {
        let take = try await take()
        try Data(#"{"version":999}"#.utf8).write(to: TakeFiles.url(.edit, for: take))
        let model = try await open(take)
        let line = try XCTUnwrap(model.state.problem)
        model.actions.pick(1...2)
        model.actions.remove()
        XCTAssertEqual(model.state.problem, line)
    }

    // MARK: What the walks left open (night 2, round 14)

    private func spoilOld(_ take: URL) throws {
        try Data(#"{"version":999}"#.utf8).write(to: TakeFiles.url(.edit, for: take))
    }

    private func refused(_ note: String, line: UInt = #line, _ work: () async throws -> Void) async {
        do { try await work(); XCTFail("made \(note)", line: line) } catch {}
    }

    func testAnOldEditThatCannotBeReadGivesNothingOutAndCanStillBeWatched() async throws {
        let was = RoomShareEditedOnly.roomsOn
        RoomShareEditedOnly.roomsOn = true
        defer { RoomShareEditedOnly.roomsOn = was }
        let take = try await take()
        try spoilOld(take)
        let out = folder.appendingPathComponent("out.mp4")
        await refused("a copy") { try await RoomEditRender.writeCopy(of: take, to: out) }
        await refused("an export") { try await RoomEditRender.export(take: take, to: out) }
        await refused("a part") { _ = try await RoomEditRender.partRecipe(take: take, range: 1...2, words: [], tall: false) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.path))
        XCTAssertEqual(RoomShareEditedOnly.hold(in: take.deletingLastPathComponent()), RoomShareEditedOnly.unreadableLine,
                       "nothing of the folder is sent")
        let model = try await open(take)
        XCTAssertEqual(model.state.problem, RoomEditStore.Unreadable().errorDescription)
        XCTAssertFalse(model.state.canSendPart)
        model.actions.pick(6...8)
        model.actions.openSendPart()
        XCTAssertNil(model.state.sendPart)
        _ = try await RoomEditRender.playerItem(take: take)
        model.actions.remove()
        XCTAssertEqual(model.document.changes.count, 1, "editing what is watched here stays")
        _ = try await RoomEditRender.playerItem(take: take)
        await refused("a copy with a change of ours") { try await RoomEditRender.writeCopy(of: take, to: out) }
    }

    func testAHandleThatCannotGoBackIsNotThere() async throws {
        let model = try await open(try await take())
        model.actions.trim(1, nil)
        model.actions.trim(nil, 9)
        XCTAssertTrue(model.state.startMoves && model.state.endMoves, "its own removals")
        model.actions.takeBackEverything()
        model.actions.pick(0...3)
        model.actions.remove()
        XCTAssertFalse(model.state.startMoves, "removed by hand: only Undo and Take back bring it back")
        XCTAssertTrue(model.state.endMoves)
        model.actions.trim(5, nil)
        XCTAssertTrue(model.state.startMoves, "trimmed further by the handle, it can come back to the hand removal")
        model.actions.trim(1, nil)
        XCTAssertEqual(model.state.startsAt, 3, accuracy: 0.05)
        XCTAssertFalse(model.state.startMoves)
        model.actions.takeBackEverything()
        model.actions.pick(7...10)
        model.actions.remove()
        XCTAssertFalse(model.state.endMoves)
        XCTAssertTrue(model.state.startMoves)
        model.actions.undo()
        XCTAssertTrue(model.state.endMoves)
    }

    func testAPressWhileTidyUpPlaysItsPartsGoesToThatMoment() async throws {
        let model = try await open(try await take())
        model.player.isMuted = true
        model.actions.trim(1, nil)
        try await RoomEditFixtures.settle(model)
        model.actions.openTidy()
        guard case .tidy(let tidy) = model.state.card, let found = tidy.found.first else { return XCTFail("no card") }
        model.actions.hearTidy(found.kind)
        try await Task.sleep(nanoseconds: 200_000_000)
        model.actions.seek(8)
        XCTAssertFalse(model.state.playing, "the press ends the hearing")
        try await RoomEditFixtures.settle(model)
        XCTAssertEqual(model.state.playhead, 8, accuracy: 0.05)
        XCTAssertFalse(model.state.playing)
        // The player gets there once the picture is made.
        for _ in 0..<200 where abs(model.player.currentTime().seconds - 7) > 0.1 { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertEqual(model.player.currentTime().seconds, 7, accuracy: 0.1, "8 s of the recording is 7 s of the edit")
    }
}
