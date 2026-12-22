import XCTest

// Spec: editor-redesign R151 to R162 ("edits are never lost", ES1 to ES10).
final class EditSafetyTests: XCTestCase {
    private var dir: URL!
    private var take: URL!
    private let fm = FileManager.default

    override func setUpWithError() throws {
        dir = fm.temporaryDirectory.appendingPathComponent("editsafe-\(UUID().uuidString)/Session", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        take = dir.appendingPathComponent("T.mp4")
        try Data("x".utf8).write(to: take)
    }

    override func tearDown() {
        try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
        try? fm.removeItem(at: dir.deletingLastPathComponent())
    }

    private var draft: URL { TakeEditStore.url(for: take) }
    private func text(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }
    private func readOnly() throws { try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: dir.path) }
    private func edit() -> TakeEditDocument {
        var d = TakeEditDocument()
        d.cuts = [.init(id: UUID(), start: 1, end: 2)]
        return d
    }

    // MARK: ES4 reading has three answers

    func testMissingReadableAndUnreadable() throws {
        XCTAssertEqual(TakeEditStore.read(for: take), .missing)
        let d = edit()
        XCTAssertTrue(TakeEditStore.save(d, for: take))
        XCTAssertEqual(TakeEditStore.read(for: take), .readable(d))
        try Data("{\"version\":1,\"cuts\":".utf8).write(to: draft)
        XCTAssertEqual(TakeEditStore.read(for: take), .unreadable(.damaged))
        try Data("{\"version\":2,\"shapes\":[1]}".utf8).write(to: draft)
        XCTAssertEqual(TakeEditStore.read(for: take), .unreadable(.newerFormat))
        XCTAssertEqual(TakeFolder.readState(of: take).problem, .newerFormat)
    }

    func testAnUnreadableDraftIsMovedAsideBeforeTheFirstWrite() throws {
        for (words, problem) in [("nonsense", DraftProblem.damaged), ("{\"version\":9}", .newerFormat)] {
            try Data(words.utf8).write(to: draft)
            XCTAssertEqual(TakeFolder.readState(of: take), .init(document: TakeEditDocument(), problem: problem))
            XCTAssertEqual(text(draft), words, "reading moves nothing")
            let before = Set(DraftAside.copies(of: take))
            XCTAssertTrue(TakeFolder.updateEdit(for: take) { $0.cuts = self.edit().cuts })
            let copy = try XCTUnwrap(Set(DraftAside.copies(of: take)).subtracting(before).first)
            XCTAssertTrue(copy.lastPathComponent.hasPrefix("T.edit.unreadable-"))
            XCTAssertEqual(text(copy), words)
            XCTAssertNotNil(TakeEditStore.load(for: take))
        }
        XCTAssertEqual(DraftAside.copies(of: take).count, 2, "a second copy never replaces the first")
        XCTAssertEqual(Set(TakeFolder.existingOwnedFiles(of: take).map(\.lastPathComponent)).filter { $0.contains("unreadable") }.count, 2,
                       "they go to the Trash with their take")
    }

    func testAnEmptyDocumentOverAnUnreadableDraftKeepsIt() throws {
        try Data("nonsense".utf8).write(to: draft)
        XCTAssertTrue(TakeFolder.saveEdit(TakeEditDocument(), for: take))
        XCTAssertFalse(fm.fileExists(atPath: draft.path))
        XCTAssertEqual(DraftAside.copies(of: take).count, 1)
    }

    func testAnOlderFileThatCannotBeReadIsMovedAsideNotRemoved() throws {
        let old = TakeFiles.url(.removals, for: take)
        try Data("broken".utf8).write(to: old)
        XCTAssertEqual(TakeFolder.readState(of: take).problem, .damaged)
        XCTAssertTrue(TakeFolder.saveEdit(edit(), for: take))
        XCTAssertFalse(fm.fileExists(atPath: old.path))
        let copy = try XCTUnwrap(DraftAside.copies(of: take).first)
        XCTAssertTrue(copy.lastPathComponent.hasPrefix("T.timeline-edits.unreadable-"))
        XCTAssertEqual(text(copy), "broken")
    }

    // MARK: ES5 writes report failure

    func testAWriteIntoAReadOnlyFolderFails() throws {
        try readOnly()
        XCTAssertFalse(TakeFolder.saveEdit(edit(), for: take))
        XCTAssertFalse(TakeFolder.updateEdit(for: take) { $0.cuts = [] ; $0.splits = [1] })
    }

    func testAnEmptyDocumentWhoseFileCannotBeRemovedIsAFailure() throws {
        XCTAssertTrue(TakeFolder.saveEdit(edit(), for: take))
        try readOnly()
        XCTAssertFalse(TakeFolder.saveEdit(TakeEditDocument(), for: take))
        XCTAssertNotNil(TakeEditStore.load(for: take))
    }

    func testAnUnreadableDraftThatCannotBeMovedIsNotOverwritten() throws {
        try Data("nonsense".utf8).write(to: draft)
        try readOnly()
        XCTAssertFalse(TakeFolder.saveEdit(edit(), for: take))
        XCTAssertEqual(text(draft), "nonsense")
    }

    func testAWriteNeverMakesTheSessionFolderAgain() throws {
        try fm.removeItem(at: dir)
        XCTAssertFalse(TakeFolder.saveEdit(edit(), for: take))
        XCTAssertFalse(TakeFolder.saveEdit(TakeEditDocument(), for: take))
        XCTAssertThrowsError(try TakeVersionStore.save(edit: edit(), lengthSeconds: 1, take: take, parent: nil))
        TakeVersionStore.setMeta(id: "20261222T101500Z-a1b2c3d4", name: "n", note: nil, take: take)
        XCTAssertFalse(fm.fileExists(atPath: dir.path))
    }

    // MARK: ES10

    func testATrashedTakeIsGoneAndAMissingDriveIsNot() {
        let take = URL(fileURLWithPath: "/Volumes/Drive/Recordings/Session/T.mp4")
        let root = "/Volumes/Drive/Recordings"
        XCTAssertFalse(TakeGone.isGone(take) { _ in true })
        XCTAssertTrue(TakeGone.isGone(take) { $0 == root }, "the session folder was trashed")
        XCTAssertTrue(TakeGone.isGone(take) { $0 == root || $0 == root + "/Session" }, "the take was trashed")
        XCTAssertFalse(TakeGone.isGone(take) { _ in false }, "the drive is not there")
    }

    // MARK: ES3 what cannot be shown is kept

    func testUnknownLayerEditsAreWrittenBackUnchanged() throws {
        let known = LayerEdit.hideCamera(start: 1, end: 2)
        let future = "{\"id\":\"\(UUID().uuidString)\",\"kind\":\"hologram\",\"start\":3,\"end\":4.5,\"depth\":{\"layers\":[1,true,null,\"a\"]}}"
        let knownJSON = String(decoding: try JSONEncoder().encode(known), as: UTF8.self)
        let file = "{\"version\":1,\"arrangement\":{\"version\":1,\"edits\":{\"version\":1,\"edits\":[\(knownJSON),\(future)]}}}"
        try Data(file.utf8).write(to: draft)
        var d = try XCTUnwrap(TakeEditStore.load(for: take))
        XCTAssertEqual(d.arrangement.edits.edits, [known])
        XCTAssertEqual(d.arrangement.edits.unknown.count, 1)
        d.splits = [1]
        XCTAssertTrue(TakeFolder.saveEdit(d, for: take))
        let back = try XCTUnwrap(TakeEditStore.load(for: take))
        XCTAssertEqual(back, d)
        let written = try XCTUnwrap(text(draft))
        XCTAssertTrue(written.contains("hologram") && written.contains("layers"))
        d.arrangement.edits.remove(id: known.id)
        XCTAssertFalse(d.arrangement.isEmpty, "an unknown edit alone still keeps the arrangement")
    }

    private func unshownDocument() -> TakeEditDocument {
        var d = TakeEditDocument()
        d.annotations = [
            .init(id: UUID(), kind: "hologram", rect: NormRect(x: 0, y: 0, width: 1, height: 1), start: 0, end: 1, text: "", color: "yellow"),
            .init(id: UUID(), kind: "text", rect: NormRect(x: 0, y: 0, width: 1, height: 1), start: 0, end: 1, text: "hi", color: "yellow"),
        ]
        d.music = .init(path: "/gone/song.mp3", volume: 0.4, start: 2, duration: 9, clipStart: 0, clipEnd: 9, loops: false, fades: true)
        var mix = VoiceMixSettings()
        mix.setMute(true, for: "gone.m4a")
        mix.setVolume(0.5, for: "here.m4a")
        mix.mainFile = "gone.m4a"
        d.voices = mix
        return d
    }

    func testWhatCannotBeShownComesBackIntoTheDocument() {
        let d = unshownDocument()
        let kept = UnshownEdits.of(d, knownMarks: ["text"], musicExists: false, presentVoices: ["here.m4a"])
        var shown = d
        shown.annotations.removeFirst()
        shown.music = nil
        var mix = VoiceMixSettings()
        mix.setVolume(0.5, for: "here.m4a")
        shown.voices = mix
        XCTAssertEqual(kept.merged(into: shown), d, "so it is not an unsaved change, and a version carries it")
    }

    func testNoVoiceAtAllKeepsTheWholeMix() {
        var d = TakeEditDocument()
        var mix = VoiceMixSettings()
        mix.useSeparate = false
        mix.setMute(true, for: "a.m4a")
        d.voices = mix
        let kept = UnshownEdits.of(d, knownMarks: [], musicExists: true, presentVoices: [])
        XCTAssertEqual(kept.merged(into: TakeEditDocument()), d)
    }

    func testMusicThePersonAddsWinsOverTheKeptOne() {
        let kept = UnshownEdits.of(unshownDocument(), knownMarks: ["text"], musicExists: false, presentVoices: ["here.m4a"])
        var shown = TakeEditDocument()
        shown.music = .init(path: "/new.mp3", volume: 1, start: 0, duration: 1, clipStart: 0, clipEnd: 1, loops: false, fades: true)
        XCTAssertEqual(kept.merged(into: shown).music?.path, "/new.mp3")
    }

    func testTheLineSaysWhatIsMissingByName() {
        XCTAssertNil(UnshownEdits.line([], unknown: 0))
        XCTAssertEqual(UnshownEdits.line([.missingMusic("song.mp3"), .missingVoice("meera.m4a")], unknown: 1),
                       "The music file song.mp3 is missing. The voice file meera.m4a is missing. 1 edit needs a newer Greenroom. Your edit keeps them.")
    }

    /// The draft carries the kept music, so Export refuses by name instead of leaving it out (EX5).
    func testAnExportOfADraftWithKeptMusicRefusesByName() {
        let kept = UnshownEdits.of(unshownDocument(), knownMarks: ["text"], musicExists: false, presentVoices: ["here.m4a"])
        let draft = kept.merged(into: TakeEditDocument())
        var files = RecipeFiles(take: RecipeClip(url: take, duration: 10, size: CGSize(width: 1920, height: 1080), events: nil))
        files.musicExists = false
        XCTAssertThrowsError(try ExportRecipeBuilder.build(edit: draft, files: files)) {
            XCTAssertEqual($0 as? ExportProblem, .missingMusic("song.mp3"))
        }
    }

    // MARK: ES3 a missing joined take

    /// Original 100 s, joins of 50 s and 30 s. The first join is missing.
    private func joinedDocument() -> TakeEditDocument {
        var d = TakeEditDocument()
        d.joins = [.init(id: UUID(), path: "/a.mp4", trimStart: 10, trimEnd: 40, duration: 50),
                   .init(id: UUID(), path: "/b.mp4", trimStart: 0, trimEnd: 30, duration: 30)]
        return d
    }

    private func take(out d: TakeEditDocument) -> TakeEditDocument {
        JoinRemoval.removing(0, from: d, originalDuration: 100, durations: [50, 30])
    }

    func testRemovingAJoinMovesWhatIsAfterItBack() {
        var d = joinedDocument()
        let box = NormRect(x: 0, y: 0, width: 1, height: 1)
        d.cuts = [.init(id: UUID(), start: 5, end: 8), .init(id: UUID(), start: 110, end: 120),
                  .init(id: UUID(), start: 95, end: 105), .init(id: UUID(), start: 140, end: 160), .init(id: UUID(), start: 155, end: 158)]
        d.speed = [.init(id: UUID(), start: 160, end: 170, factor: 2), .init(id: UUID(), start: 100, end: 150, factor: 4)]
        d.splits = [50, 100, 125, 150, 170]
        d.annotations = [.init(id: UUID(), kind: "text", rect: box, start: 151, end: 155, text: "after", color: "yellow"),
                         .init(id: UUID(), kind: "text", rect: box, start: 101, end: 149, text: "inside", color: "yellow")]
        let out = take(out: d)
        XCTAssertEqual(out.joins.map(\.path), ["/b.mp4"])
        XCTAssertEqual(out.cuts.map { [$0.start, $0.end] }, [[5, 8], [95, 100], [100, 110], [105, 108]])
        XCTAssertEqual(out.speed.map { [$0.start, $0.end] }, [[110, 120]])
        XCTAssertEqual(out.splits, [50, 100, 100, 120])
        XCTAssertEqual(out.annotations.map(\.text), ["after"])
        XCTAssertEqual([out.annotations[0].start, out.annotations[0].end], [101, 105])
    }

    func testRemovingAJoinMovesMusicByTheKeptLength() {
        var d = joinedDocument()
        // Edited time: original 0 to 100, join A 100 to 130 (30 s kept), join B from 130.
        d.music = .init(path: "/m.mp3", volume: 1, start: 140, duration: 10, clipStart: 0, clipEnd: 10, loops: false, fades: true)
        XCTAssertEqual(take(out: d).music?.start, 110)
        d.cuts = [.init(id: UUID(), start: 110, end: 115)]   // 25 s kept
        XCTAssertEqual(take(out: d).music?.start, 115)
        d.cuts = []
        d.music?.start = 40
        XCTAssertEqual(take(out: d).music?.start, 40, "music before the join stays")
        d.music?.start = 105
        XCTAssertNil(take(out: d).music, "wholly inside the join: it goes")
        d.music?.start = 125
        XCTAssertEqual(take(out: d).music?.start, 100, "reaching past it: it starts where the join did")
    }

    func testAnOlderDraftKnowsOnlyTheTrimEndAndALocatedFileMustHoldIt() {
        let join = TakeEditDocument.Join(id: UUID(), path: "/a.mp4", trimStart: 0, trimEnd: 40)
        XCTAssertEqual(JoinRemoval.length(join), 40)
        XCTAssertTrue(JoinRemoval.fits(join, duration: 40))
        XCTAssertFalse(JoinRemoval.fits(join, duration: 39))
    }

    // MARK: ES6 the version a draft started from

    private func entry(_ id: String, author: String, number: Int) -> VersionEntry {
        VersionEntry(id: id, number: number, created: nil, author: author, name: nil, note: nil, summary: VersionSummary(),
                     isDeleted: false, deletedAt: nil, version: nil, cannotOpen: nil, fileName: id)
    }

    func testAskOnlyAboutSomeoneElsesVersionTheDraftDidNotStartFrom() {
        let meera = entry("b", author: "Meera", number: 3)
        XCTAssertEqual(VersionRules.askBeforeSave(base: "a", latest: meera, me: "Me"),
                       "Meera saved Version 3 after you started this edit. Your new version will not include those changes.")
        XCTAssertNotNil(VersionRules.askBeforeSave(base: "", latest: meera, me: "Me"), "started before there was any version")
        XCTAssertNil(VersionRules.askBeforeSave(base: "b", latest: meera, me: "Me"))
        XCTAssertNil(VersionRules.askBeforeSave(base: "a", latest: entry("b", author: "Me", number: 3), me: "Me"))
        XCTAssertNil(VersionRules.askBeforeSave(base: nil, latest: meera, me: "Me"), "a draft from before")
        XCTAssertNil(VersionRules.askBeforeSave(base: "a", latest: nil, me: "Me"))
        XCTAssertEqual(VersionRules.parent(base: "a", latest: meera), "a")
        XCTAssertNil(VersionRules.parent(base: "", latest: meera))
        XCTAssertEqual(VersionRules.parent(base: nil, latest: meera), "b")
    }

    func testTheBaseIsOptionalAndIsNotAnEdit() throws {
        XCTAssertNil(try XCTUnwrap(TakeEditStore.decode(Data("{\"version\":1,\"splits\":[1]}".utf8))).baseVersion)
        var d = edit()
        d.joins = [.init(id: UUID(), path: "/a.mp4", trimStart: 0, trimEnd: 1)]
        var started = d
        started.baseVersion = "a"
        started.joins[0].duration = 4
        XCTAssertFalse(VersionRules.hasUnsavedChanges(draft: started, latest: d))
        XCTAssertFalse(VersionRules.hasUnsavedChanges(draft: { var e = TakeEditDocument(); e.baseVersion = "a"; return e }(), latest: nil))
        XCTAssertEqual(TakeEditStore.decode(try XCTUnwrap(TakeEditStore.encode(started))), started)
        XCTAssertNil(VersionPaths.snapshot(started, sessionFolder: dir).baseVersion)
        XCTAssertEqual(VersionRules.baseOnOpen(TakeEditDocument(), latest: entry("b", author: "M", number: 1)), "b")
        XCTAssertEqual(VersionRules.baseOnOpen(TakeEditDocument(), latest: nil), "")
        XCTAssertNil(VersionRules.baseOnOpen(edit(), latest: entry("b", author: "M", number: 1)))
    }

    // MARK: ES1, ES2 load ordering

    /// A read that waits until it is let go, so two loads can be finished in either order.
    @MainActor private final class Door {
        private var waiting: CheckedContinuation<Void, Never>?
        func wait() async { await withCheckedContinuation { waiting = $0 } }
        func open() { waiting?.resume(); waiting = nil }
    }

    @MainActor func testOnlyTheNewestLoadApplies() async {
        let gate = LoadGate()
        let first = Door(), second = Door()
        var applied: [String] = []
        let a = Task { await gate.run(read: { await first.wait(); return "A" }) { applied.append($0); return true } }
        await Task.yield()
        let b = Task { await gate.run(read: { await second.wait(); return "B" }) { applied.append($0); return true } }
        await Task.yield()
        second.open()
        let bOutcome = await b.value
        first.open()
        let aOutcome = await a.value
        XCTAssertEqual(bOutcome, .applied)
        XCTAssertEqual(aOutcome, .stale)
        XCTAssertEqual(applied, ["B"])
    }

    @MainActor func testAFailedOrClosedLoadAppliesNothing() async {
        struct Nope: LocalizedError { var errorDescription: String? { "no picture" } }
        let gate = LoadGate()
        var applied = 0
        let failed = await gate.run(read: { () async throws -> Int in throw Nope() }) { _ in applied += 1; return true }
        XCTAssertEqual(failed, .failed("no picture"))
        let door = Door()
        let pending = Task { await gate.run(read: { await door.wait(); return 1 }) { _ in applied += 1; return true } }
        await Task.yield()
        gate.cancel()
        door.open()
        let outcome = await pending.value
        XCTAssertEqual(outcome, .stale)
        XCTAssertEqual(applied, 0)
        let refused = await gate.run(read: { 1 }) { _ in false }
        XCTAssertEqual(refused, .refused)
    }

    @MainActor func testAResultForTheTakeBeforeIsDropped() {
        let gate = LoadGate()
        let serial = gate.openSerial
        XCTAssertTrue(gate.isSameTake(serial))
        gate.takeChanged()
        XCTAssertFalse(gate.isSameTake(serial))
    }

    func testADamagedEditKeptAsideIsNotShared() {
        XCTAssertEqual(ShareIncludeRules.TakeFilesNames.unreadable, DraftAside.mark)
        XCTAssertNotEqual(ShareIncludeRules.decide("T.edit.unreadable-20261222T101500.json", options: ShareOptions()), .include)
        XCTAssertEqual(ShareIncludeRules.decide("T.edit.json", options: ShareOptions()), .include)
    }
}
