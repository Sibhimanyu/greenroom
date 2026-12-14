import XCTest

// Spec: editor-layers "One document" E4; edit-audit P7 / step 4. A take has ONE re-openable edit document, `<take>.edit.json`:
// it round-trips, the three older stores are read into it and removed at the next save, Save never edits an edit.
final class TakeEditDocumentTests: XCTestCase {

    private func tempTake() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("editdoc-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("T.mp4")
        try Data("x".utf8).write(to: url)
        return url
    }
    private func exists(_ u: URL) -> Bool { FileManager.default.fileExists(atPath: u.path) }

    /// A document with something in every part.
    private func full() -> TakeEditDocument {
        var d = TakeEditDocument()
        d.trimStart = 2.5
        d.trimEnd = 48
        d.cuts = [.init(id: UUID(), start: 10, end: 14)]
        d.splits = [20, 30.5]
        d.speed = [.init(id: UUID(), start: 5, end: 9, factor: 2)]
        d.crop = NormRect(x: 0.1, y: 0.05, width: 0.8, height: 0.9)
        d.joins = [.init(id: UUID(), path: "/s/Other.mp4", trimStart: 1, trimEnd: 7)]
        d.annotations = [.init(id: UUID(), kind: "text", rect: NormRect(x: 0.2, y: 0.2, width: 0.3, height: 0.1), start: 3, end: 6, text: "Hi", color: "yellow")]
        d.music = .init(path: "/s/m.mp3", volume: 0.5, start: 1, duration: 30, clipStart: 0, clipEnd: 30, loops: true, fades: false)
        d.effects = .init(clickRipples: true, keystrokes: false, autoZoom: true)
        var mix = VoiceMixSettings(); mix.setMute(true, for: "a.m4a"); d.voices = mix
        d.arrangement.look = "Blur"
        d.arrangement.edits.add(.hideCamera(start: 4, end: 6))
        d.arrangement.edits.add(.placement(NormRect(x: 0.1, y: 0.1, width: 0.2, height: 0.2), start: 0, end: 60))
        var removals = TimelineEdits(); removals.hide(entryID: "chat-a"); d.removals = removals
        return d
    }

    // MARK: Round trip

    func testTheDocumentRoundTripsEveryPart() throws {
        let d = full()
        XCTAssertFalse(d.isEmpty)
        let back = try XCTUnwrap(TakeEditStore.decode(try XCTUnwrap(TakeEditStore.encode(d))))
        XCTAssertEqual(back, d)
    }

    func testAnEmptyDocumentIsNoFileAndAnotherVersionOrNonsenseIsIgnored() throws {
        XCTAssertTrue(TakeEditDocument().isEmpty)
        let take = try tempTake()
        XCTAssertEqual(TakeEditStore.url(for: take).lastPathComponent, "T.edit.json")
        XCTAssertTrue(TakeEditStore.save(full(), for: take))
        XCTAssertTrue(exists(TakeEditStore.url(for: take)))
        XCTAssertTrue(TakeEditStore.save(TakeEditDocument(), for: take))
        XCTAssertFalse(exists(TakeEditStore.url(for: take)))
        XCTAssertNil(TakeEditStore.decode(Data(#"{"version":99}"#.utf8)))
        XCTAssertNil(TakeEditStore.decode(Data("nonsense".utf8)))
        XCTAssertNotNil(TakeEditStore.decode(Data(#"{"version":1}"#.utf8)), "every part may be missing: a later version adds some")
    }

    func testEditingPartsReplaceEachOtherButTheTimelineRemovalsStay() {
        var onDisk = TakeEditDocument()
        var removals = TimelineEdits(); removals.hide(entryID: "chat-x"); removals.hide(entryID: "reaction-y")
        onDisk.removals = removals
        onDisk.crop = NormRect(x: 0, y: 0, width: 0.5, height: 0.5)
        var editor = full(); editor.removals = TimelineEdits()
        onDisk.setEditing(from: editor)
        XCTAssertEqual(onDisk.removals, removals, "the editor does not own the removals")
        XCTAssertEqual(onDisk.trimStart, 2.5)
        onDisk.setEditing(from: TakeEditDocument())
        XCTAssertEqual(onDisk.removals, removals)
        XCTAssertTrue(onDisk.editingIsEmpty)
        XCTAssertFalse(onDisk.isEmpty)
    }

    // MARK: Reopening restores exactly the edits

    func testSavingThenReadingGivesTheSameDocument() throws {
        let take = try tempTake()
        let d = full()
        XCTAssertTrue(TakeFolder.saveEdit(d, for: take))
        XCTAssertEqual(TakeFolder.readEdit(of: take), d)
        XCTAssertEqual(TakeFolder.read(take).edit, d)
        XCTAssertTrue(TakeFolder.hasArrangement(take))
    }

    // MARK: Migration from each older store

    func testTheOldArrangementFileIsReadIntoTheDocument() throws {
        let take = try tempTake()
        var a = TakeArrangement(); a.look = "Image"; a.edits.add(.hideCamera(start: 1, end: 2))
        XCTAssertTrue(TakeArrangementStore.save(a, for: take))
        let d = TakeFolder.readEdit(of: take)
        XCTAssertEqual(d.arrangement, a)
        XCTAssertTrue(TakeFolder.hasArrangement(take))
        XCTAssertTrue(exists(TakeArrangementStore.url(for: take)), "reading leaves the older file where it is")
        XCTAssertFalse(exists(TakeEditStore.url(for: take)))
    }

    func testTheOldTimelineRemovalsFileIsReadIntoTheDocument() throws {
        let take = try tempTake()
        var removals = TimelineEdits(); removals.hide(entryID: "chat-a"); removals.hide(entryID: "reaction-b")
        TimelineEditsStore.save(removals, for: take)
        XCTAssertEqual(TakeFolder.readEdit(of: take).removals, removals)
        XCTAssertEqual(TakeFolder.removals(of: take), removals)
        XCTAssertEqual(TakeFolder.read(take).removals, removals)
    }

    func testTheOldVoiceMixFileIsReadIntoTheDocument() throws {
        let take = try tempTake()
        let folder = VoiceStore.folder(for: take)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var mix = VoiceMixSettings(); mix.setVolume(1.5, for: "b.m4a"); mix.setSolo(true, for: "a.m4a")
        XCTAssertTrue(VoiceMixStore.save(mix, in: folder))
        XCTAssertEqual(TakeFolder.readEdit(of: take).voices, mix)
        // A mix that says nothing is no mix.
        XCTAssertTrue(VoiceMixStore.save(VoiceMixSettings(), in: folder))
        XCTAssertNil(TakeFolder.readEdit(of: take).voices)
    }

    func testTheNextSaveWritesTheDocumentAndRemovesEveryOlderFile() throws {
        let take = try tempTake()
        let folder = VoiceStore.folder(for: take)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var a = TakeArrangement(); a.look = "Blur"
        TakeArrangementStore.save(a, for: take)
        var removals = TimelineEdits(); removals.hide(entryID: "chat-a")
        TimelineEditsStore.save(removals, for: take)
        var mix = VoiceMixSettings(); mix.setMute(true, for: "a.m4a")
        VoiceMixStore.save(mix, in: folder)

        var d = TakeFolder.readEdit(of: take)
        d.crop = NormRect(x: 0, y: 0, width: 0.5, height: 0.5)
        XCTAssertTrue(TakeFolder.saveEdit(d, for: take))

        XCTAssertTrue(exists(TakeEditStore.url(for: take)))
        for old in TakeFolder.olderEditFiles(of: take) { XCTAssertFalse(exists(old), old.lastPathComponent) }
        let back = TakeFolder.readEdit(of: take)
        XCTAssertEqual(back.arrangement, a)
        XCTAssertEqual(back.removals, removals)
        XCTAssertEqual(back.voices, mix)
        XCTAssertEqual(back.crop, d.crop)
        XCTAssertEqual(TakeFolder.existingOwnedFiles(of: take).map(\.lastPathComponent).filter { !$0.hasSuffix(" voices") }, ["T.edit.json"],
                       "the voices folder is the take's own; no other edit file is left")
    }

    func testOnceTheDocumentExistsTheOlderFilesAreNotReadAgain() throws {
        let take = try tempTake()
        var d = TakeEditDocument(); d.crop = NormRect(x: 0, y: 0, width: 1, height: 0.5)
        TakeFolder.saveEdit(d, for: take)
        var stale = TakeArrangement(); stale.look = "Blur"
        TakeArrangementStore.save(stale, for: take)
        XCTAssertTrue(TakeFolder.readEdit(of: take).arrangement.isEmpty)
    }

    // MARK: Who writes what

    func testTheTimelinePanelAndTheArrangementEachChangeOnlyTheirPartOfTheOneDocument() throws {
        let take = try tempTake()
        var d = TakeEditDocument(); d.trimStart = 3; d.speed = [.init(id: UUID(), start: 1, end: 2, factor: 4)]
        TakeFolder.saveEdit(d, for: take)
        var removals = TimelineEdits(); removals.hide(entryID: "chat-z")
        TakeFolder.saveRemovals(removals, for: take)
        var a = TakeArrangement(); a.look = "Blur"
        TakeFolder.saveArrangement(a, for: take)
        let back = TakeFolder.readEdit(of: take)
        XCTAssertEqual(back.removals, removals)
        XCTAssertEqual(back.arrangement, a)
        XCTAssertEqual(back.trimStart, 3)
        XCTAssertEqual(back.speed, d.speed)
    }

    func testRemovingTheLayersDropsTheArrangementFromTheDocumentButKeepsTheRestOfTheEdit() throws {
        let take = try tempTake()
        try FileManager.default.createDirectory(at: LayerStore.folder(for: take), withIntermediateDirectories: true)
        var d = full()
        d.arrangement.look = "Blur"
        TakeFolder.saveEdit(d, for: take)
        TakeFolder.removeLayers(of: take)
        let back = TakeFolder.readEdit(of: take)
        XCTAssertTrue(back.arrangement.isEmpty)
        XCTAssertEqual(back.trimStart, 2.5)
        XCTAssertEqual(back.removals, d.removals)
    }

    // MARK: The chain case: no edit of an edit

    func testASavedVideoOpensItsOriginalAndAChainOfSavesNeverGrows() {
        let original = URL(fileURLWithPath: "/r/Class/T.mp4")
        let first = URL(fileURLWithPath: "/r/Class \u{2013} Edited/T (edited).mp4")
        let second = URL(fileURLWithPath: "/r/Class \u{2013} Edited \u{2013} Edited/T (edited).mp4")
        let third = URL(fileURLWithPath: "/r/Class \u{2013} Edited \u{2013} Edited \u{2013} Edited/T (edited).mp4")
        // Old chain on disk: every save was made from the one before.
        let links = [third: second, second: first, first: original]
        let resolved = EditOrigin.original(of: third, source: { links[$0] }, exists: { _ in true })
        XCTAssertEqual(resolved, original, "Save renders from the original, with the document, every time")
        XCTAssertEqual(EditOrigin.original(of: first, source: { links[$0] }, exists: { _ in true }), original)
        XCTAssertEqual(EditOrigin.original(of: original, source: { links[$0] }, exists: { _ in true }), original, "an original stays")
    }

    func testAnOriginalThatIsGoneIsNotFollowedAndALoopStops() {
        let a = URL(fileURLWithPath: "/r/a.mp4"), b = URL(fileURLWithPath: "/r/b.mp4")
        XCTAssertEqual(EditOrigin.original(of: b, source: { $0 == b ? a : nil }, exists: { _ in false }), b)
        let loop = [a: b, b: a]
        let end = EditOrigin.original(of: a, source: { loop[$0] }, exists: { _ in true })
        XCTAssertTrue(end == a || end == b)
    }

    func testSavingWritesTheDocumentBesideTheOriginalNotBesideTheCopy() throws {
        // The document of an edit belongs to the original take; the saved video has none of its own.
        let original = try tempTake()
        let d = full()
        TakeFolder.saveEdit(d, for: original)
        let copy = original.deletingLastPathComponent().appendingPathComponent("T (edited).mp4")
        XCTAssertFalse(TakeEditStore.exists(for: copy))
        XCTAssertTrue(TakeFolder.readEdit(of: copy).editingIsEmpty)
        XCTAssertEqual(TakeFolder.readEdit(of: original), d)
    }
}
