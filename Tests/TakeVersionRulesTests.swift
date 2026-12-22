import XCTest

// Spec: editor-redesign R137 to R150
final class TakeVersionRulesTests: XCTestCase {
    func testUpgradeNoteOnlyAfterFirstSuccessfulSave() {
        XCTAssertTrue(VersionRules.showSaveUpgradeNote(alreadyDismissed: false, saveSucceeded: true))
        XCTAssertFalse(VersionRules.showSaveUpgradeNote(alreadyDismissed: true, saveSucceeded: true))
        XCTAssertFalse(VersionRules.showSaveUpgradeNote(alreadyDismissed: false, saveSucceeded: false))
    }

    private var tmp: URL!
    private var take: URL!

    override func setUp() {
        tmp = FileManager.default.temporaryDirectory.appendingPathComponent("versions-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        take = tmp.appendingPathComponent("Take 1.mp4")
    }

    override func tearDown() { try? FileManager.default.removeItem(at: tmp) }

    private func edit(cuts: Int = 1) -> TakeEditDocument {
        var d = TakeEditDocument()
        for i in 0..<cuts { d.cuts.append(.init(id: UUID(), start: Double(i), end: Double(i) + 1)) }
        return d
    }

    private func date(_ s: String) -> Date { VersionTime.date(from: s)! }

    @discardableResult
    private func save(_ d: TakeEditDocument? = nil, at time: String, random: UInt32, author: String = "A") throws -> TakeVersion {
        try TakeVersionStore.save(edit: d ?? edit(), lengthSeconds: 100, take: take, parent: nil, author: author, now: date(time), random: random)
    }

    private func write(_ name: String, _ text: String) throws {
        let dir = TakeVersionStore.folder(for: take)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: dir.appendingPathComponent(name))
    }

    // MARK: ids and names

    func testIdsAreSafeAndSortByTime() {
        let a = VersionID.make(created: date("2026-12-18T10:15:00Z"), random: 0xA1B2C3D4)
        XCTAssertEqual(a, "20261218T101500Z-a1b2c3d4")
        XCTAssertTrue(VersionID.isValid(a))
        XCTAssertEqual(VersionID.date(of: a), date("2026-12-18T10:15:00Z"))
        XCTAssertFalse(VersionID.isValid("20261218T101500Z-A1B2C3D4"))
        XCTAssertFalse(VersionID.isValid("v1"))
        XCTAssertEqual(VersionID.prefix(of: a + " (1).version.json"), a)
        XCTAssertEqual(VersionRules.exportFileName(take: "Maths: Year 9 / ch 3", number: 3, ext: "mp4"), "Maths-Year-9-ch-3-V3.mp4")
        XCTAssertEqual(VersionRules.safeName("\u{4F60}\u{597D}", limit: 40), "Recording")
    }

    // MARK: saving

    func testSavingKeepsAnImmutableFileAndNumbersAreDerived() throws {
        let one = try save(at: "2026-12-18T10:00:00Z", random: 1)
        let two = try save(edit(cuts: 2), at: "2026-12-18T11:00:00Z", random: 2)
        let entries = TakeVersionStore.scan(take: take)
        XCTAssertEqual(entries.map(\.id), [one.id, two.id])
        XCTAssertEqual(entries.map(\.number), [1, 2])
        XCTAssertEqual(VersionRules.latest(entries)?.id, two.id)
        XCTAssertEqual(entries[1].version?.edit.cuts.count, 2)
        XCTAssertEqual(entries[0].summary.line, "1 min 40 s \u{B7} 1 cut")
        let names = try FileManager.default.contentsOfDirectory(atPath: TakeVersionStore.folder(for: take).path)
        XCTAssertEqual(names.sorted(), [VersionID.versionFile(one.id), VersionID.versionFile(two.id)].sorted())
    }

    /// docs/specs/time-maps.md TM6: a version keeps its time map; an older version file reads without one.
    func testAVersionKeepsItsTimeMapAndAnOldOneHasNone() throws {
        let map = TimeMapRules.identity(length: 90)
        let v = try TakeVersionStore.save(edit: edit(), lengthSeconds: 90, take: take, parent: nil, timeMap: map,
                                          author: "A", now: date("2026-12-20T10:00:00Z"), random: 7)
        XCTAssertEqual(TakeVersionStore.scan(take: take).first?.version?.timeMap, map)
        XCTAssertEqual(v.timeMap, map)
        let old = try save(at: "2026-12-20T11:00:00Z", random: 8)
        XCTAssertNil(old.timeMap)
        XCTAssertNil(TakeVersionStore.scan(take: take).last?.version?.timeMap)
    }

    func testTwoWritersAtTheSameMomentNeverCollide() throws {
        let when = date("2026-12-18T10:00:00Z")
        let folder = TakeVersionStore.folder(for: take)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let take = self.take!
        DispatchQueue.concurrentPerform(iterations: 8) { i in
            _ = try? TakeVersionStore.save(edit: self.edit(cuts: i + 1), lengthSeconds: nil, take: take, parent: nil, author: "Mac \(i)", now: when)
        }
        let entries = TakeVersionStore.scan(take: take)
        XCTAssertEqual(entries.count, 8)
        XCTAssertEqual(Set(entries.map(\.id)).count, 8)
        XCTAssertTrue(entries.allSatisfy(\.isReadable))
        XCTAssertEqual(entries.compactMap(\.number), Array(1...8))
    }

    func testASaveNeverReplacesAnExistingFile() throws {
        let first = try save(at: "2026-12-18T10:00:00Z", random: 7, author: "A")
        XCTAssertThrowsError(try save(edit(cuts: 3), at: "2026-12-18T10:00:00Z", random: 7, author: "B"))
        XCTAssertEqual(TakeVersionStore.scan(take: take).first?.version?.author, first.author)
    }

    // MARK: conflict copies, damage, newer formats

    func testAConflictCopyOfTheSameVersionIsIgnored() throws {
        let v = try save(at: "2026-12-18T10:00:00Z", random: 1)
        let dir = TakeVersionStore.folder(for: take)
        let data = try Data(contentsOf: dir.appendingPathComponent(VersionID.versionFile(v.id)))
        for name in ["\(v.id).version (1).json", "\(v.id) 2.version.json", "\(v.id).version.json (conflicted copy)"] {
            try data.write(to: dir.appendingPathComponent(name))
        }
        let entries = TakeVersionStore.scan(take: take)
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].fileName, VersionID.versionFile(v.id))
    }

    func testAConflictCopyHoldingAVersionWeLackIsStillAVersion() throws {
        let other = try save(at: "2026-12-18T10:00:00Z", random: 1)
        let dir = TakeVersionStore.folder(for: take)
        let data = try Data(contentsOf: dir.appendingPathComponent(VersionID.versionFile(other.id)))
        try FileManager.default.removeItem(at: dir.appendingPathComponent(VersionID.versionFile(other.id)))
        try data.write(to: dir.appendingPathComponent("\(other.id).version (1).json"))
        let entries = TakeVersionStore.scan(take: take)
        XCTAssertEqual(entries.map(\.id), [other.id])
        XCTAssertTrue(entries[0].isReadable)
    }

    func testATruncatedFileIsListedAsCannotOpenAndTheOthersStay() throws {
        let good = try save(at: "2026-12-18T10:00:00Z", random: 1)
        let bad = "20261218T110000Z-deadbeef"
        let full = try Data(contentsOf: TakeVersionStore.folder(for: take).appendingPathComponent(VersionID.versionFile(good.id)))
        try write(VersionID.versionFile(bad), String(decoding: full.prefix(full.count / 2), as: UTF8.self))
        let entries = TakeVersionStore.scan(take: take)
        XCTAssertEqual(entries.count, 2)
        XCTAssertEqual(entries[1].id, bad)
        XCTAssertNil(entries[1].version)
        XCTAssertEqual(entries[1].cannotOpen, .damaged)
        XCTAssertEqual(entries[1].number, 2, "the time in its name still places it")
        XCTAssertEqual(VersionRules.latest(entries)?.id, good.id, "a version that cannot be opened is never the latest")
    }

    func testANewerFormatIsSkippedWithAReason() throws {
        let id = "20261218T120000Z-0badf00d"
        try write(VersionID.versionFile(id), #"{"format":9,"id":"\#(id)","created":"2026-12-18T12:00:00Z","author":"Z","edit":{"wow":1},"future":true}"#)
        let entries = TakeVersionStore.scan(take: take)
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries[0].cannotOpen, .newerFormat)
        XCTAssertEqual(entries[0].author, "")
        XCTAssertEqual(VersionRules.cannotOpenLine, "This version can't be opened")
    }

    func testUnknownFieldsAreIgnored() throws {
        let v = try save(at: "2026-12-18T10:00:00Z", random: 1)
        let url = TakeVersionStore.folder(for: take).appendingPathComponent(VersionID.versionFile(v.id))
        var json = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
        json["somethingNew"] = ["a": 1]
        try JSONSerialization.data(withJSONObject: json).write(to: url)
        XCTAssertEqual(TakeVersionStore.scan(take: take).first?.isReadable, true)
    }

    func testJunkAndTempFilesAreIgnored() throws {
        try write(".DS_Store", "x")
        try write(".tmp-123", "x")
        try write("notes.txt", "x")
        XCTAssertEqual(TakeVersionStore.scan(take: take), [])
    }

    // MARK: no index: names, deletes, rebuilds

    func testNamesAndDeletesLiveInTheirOwnFilesAndSurviveARescan() throws {
        let one = try save(at: "2026-12-18T10:00:00Z", random: 1)
        let two = try save(at: "2026-12-18T11:00:00Z", random: 2)
        TakeVersionStore.setMeta(id: one.id, name: "Final for YouTube", note: "Checked", take: take, now: date("2026-12-18T12:00:00Z"))
        TakeVersionStore.delete(id: two.id, take: take, now: date("2026-12-18T12:05:00Z"))
        var entries = TakeVersionStore.scan(take: take)
        XCTAssertEqual(entries[0].name, "Final for YouTube")
        XCTAssertEqual(entries[0].note, "Checked")
        XCTAssertTrue(entries[1].isDeleted)
        XCTAssertEqual(VersionRules.latest(entries)?.id, one.id)
        XCTAssertEqual(entries[1].number, 2, "a number does not move when a version is hidden")
        // The version files were never touched.
        XCTAssertTrue(FileManager.default.fileExists(atPath: TakeVersionStore.folder(for: take).appendingPathComponent(VersionID.versionFile(two.id)).path))
        TakeVersionStore.undelete(id: two.id, take: take)
        entries = TakeVersionStore.scan(take: take)
        XCTAssertFalse(entries[1].isDeleted)
        XCTAssertEqual(VersionRules.latest(entries)?.id, two.id)
    }

    func testTheNewestOfTwoRenamesWins() throws {
        let one = try save(at: "2026-12-18T10:00:00Z", random: 1)
        TakeVersionStore.setMeta(id: one.id, name: "Old", note: nil, take: take, now: date("2026-12-18T12:00:00Z"))
        let dir = TakeVersionStore.folder(for: take)
        let newer = try JSONEncoder().encode(VersionMeta(name: "Newer", note: nil, updated: "2026-12-18T13:00:00Z"))
        try newer.write(to: dir.appendingPathComponent("\(one.id).meta (1).json"))
        XCTAssertEqual(TakeVersionStore.scan(take: take).first?.name, "Newer")
    }

    func testPurgeOnlyAfterTheRetention() {
        let deleted = date("2026-12-01T00:00:00Z")
        XCTAssertFalse(VersionRules.isPurgeable(deletedAt: deleted, now: date("2026-12-20T00:00:00Z")))
        XCTAssertTrue(VersionRules.isPurgeable(deletedAt: deleted, now: date("2027-01-05T00:00:00Z")))
        XCTAssertFalse(VersionRules.isPurgeable(deletedAt: nil, now: Date()))
    }

    // MARK: choices

    func testWatchShowsTheLatestByDefaultAndFallsBack() throws {
        let one = try save(at: "2026-12-18T10:00:00Z", random: 1)
        let two = try save(at: "2026-12-18T11:00:00Z", random: 2)
        let entries = TakeVersionStore.scan(take: take)
        XCTAssertEqual(VersionRules.resolve(.latest, in: entries).versionID, two.id)
        XCTAssertEqual(VersionRules.resolve(.version(one.id), in: entries).versionID, one.id)
        XCTAssertEqual(VersionRules.resolve(.original, in: entries), .original)
        XCTAssertEqual(VersionRules.resolve(.version("nope"), in: entries).versionID, two.id)
        XCTAssertEqual(VersionRules.resolve(.latest, in: []), .original)
        XCTAssertEqual(VersionRules.pickerLabel(VersionRules.resolve(.latest, in: entries), in: entries), "Version 2 \u{B7} Latest")
        XCTAssertEqual(VersionRules.pickerLabel(VersionRules.resolve(.version(one.id), in: entries), in: entries), "Version 1")
        XCTAssertEqual(VersionRules.pickerLabel(.original, in: entries), "Original recording")
    }

    func testUnsavedChanges() {
        XCTAssertFalse(VersionRules.hasUnsavedChanges(draft: TakeEditDocument(), latest: nil))
        XCTAssertTrue(VersionRules.hasUnsavedChanges(draft: edit(), latest: nil))
        let d = edit()
        XCTAssertFalse(VersionRules.hasUnsavedChanges(draft: d, latest: d))
        var changed = d
        changed.trimStart = 3
        XCTAssertTrue(VersionRules.hasUnsavedChanges(draft: changed, latest: d))
        XCTAssertTrue(VersionRules.hasUnsavedChanges(draft: TakeEditDocument(), latest: d), "going back to the original is a change")
    }

    func testDeleteRules() throws {
        let one = try save(at: "2026-12-18T10:00:00Z", random: 1)
        let entries = TakeVersionStore.scan(take: take)
        XCTAssertTrue(VersionRules.canDelete(entries[0]))
        XCTAssertTrue(VersionRules.deleteMessage(entries[0], remaining: 1).contains("original recording"))
        XCTAssertFalse(VersionRules.deleteMessage(entries[0], remaining: 2).contains("original recording"))
        XCTAssertEqual(VersionRules.deleteTitle(entries[0]), "Delete Version 1?")
        _ = one
        XCTAssertTrue(VersionRules.restoreNeedsAsk(hasUnsavedChanges: true))
        XCTAssertFalse(VersionRules.restoreNeedsAsk(hasUnsavedChanges: false))
    }

    // MARK: paths

    func testRelativePaths() {
        let session = URL(fileURLWithPath: "/Recs/Class 1", isDirectory: true)
        XCTAssertEqual(VersionPaths.relative("/Recs/Class 1/Take 2.mp4", from: session), "Take 2.mp4")
        XCTAssertEqual(VersionPaths.relative("/Recs/Class 1/sub/a.m4a", from: session), "sub/a.m4a")
        XCTAssertEqual(VersionPaths.relative("/Recs/Class 2/Take.mp4", from: session), "../Class 2/Take.mp4")
        XCTAssertNil(VersionPaths.relative("/Users/me/Music/song.mp3", from: session))
        XCTAssertEqual(VersionPaths.absolute("../Class 2/Take.mp4", from: session), "/Recs/Class 2/Take.mp4")
        XCTAssertEqual(VersionPaths.absolute("Take 2.mp4", from: session), "/Recs/Class 1/Take 2.mp4")
        XCTAssertNil(VersionPaths.absolute("/etc/passwd", from: session))
        XCTAssertNil(VersionPaths.absolute("../../etc/passwd", from: session))
        XCTAssertNil(VersionPaths.absolute("a/../../b", from: session))
    }

    func testAVersionFindsItsFilesWhenTheFolderMoved() {
        let old = URL(fileURLWithPath: "/Recs/Class 1", isDirectory: true)
        var d = TakeEditDocument()
        d.joins = [.init(id: UUID(), path: "/Recs/Class 1/Take 2.mp4", trimStart: 0, trimEnd: 5),
                   .init(id: UUID(), path: "/Elsewhere/x.mp4", trimStart: 0, trimEnd: 5)]
        d.music = .init(path: "/Recs/Class 1/m.m4a", volume: 1, start: 0, duration: 5, clipStart: 0, clipEnd: 5, loops: false, fades: false)
        let frozen = VersionPaths.snapshot(d, sessionFolder: old)
        XCTAssertEqual(frozen.joins[0].relativePath, "Take 2.mp4")
        XCTAssertNil(frozen.joins[1].relativePath)
        XCTAssertEqual(VersionPaths.absoluteOnly(frozen), ["/Elsewhere/x.mp4"])

        let moved = URL(fileURLWithPath: "/Synced/Class 1", isDirectory: true)
        let back = VersionPaths.resolved(frozen, sessionFolder: moved, exists: { $0.hasPrefix("/Synced") })
        XCTAssertEqual(back.joins[0].path, "/Synced/Class 1/Take 2.mp4")
        XCTAssertEqual(back.joins[1].path, "/Elsewhere/x.mp4")
        XCTAssertEqual(back.music?.path, "/Synced/Class 1/m.m4a")
        // Where the relative file is missing, the absolute path is the fallback.
        let same = VersionPaths.resolved(frozen, sessionFolder: moved, exists: { _ in false })
        XCTAssertEqual(same.joins[0].path, "/Recs/Class 1/Take 2.mp4")
        // A resolved document equals the draft it came from.
        XCTAssertEqual(VersionPaths.resolved(frozen, sessionFolder: old, exists: { _ in true }), d)
    }

    func testTheEditSurvivesTheRoundTrip() throws {
        var d = edit(cuts: 2)
        d.trimStart = 4
        d.trimEnd = 90
        d.crop = NormRect(x: 0.1, y: 0.1, width: 0.5, height: 0.5)
        d.effects.autoZoom = true
        d.annotations = [.init(id: UUID(), kind: "text", rect: NormRect(x: 0, y: 0, width: 0.2, height: 0.1), start: 1, end: 2, text: "Hi", color: "yellow")]
        let v = try save(d, at: "2026-12-18T10:00:00Z", random: 1)
        let read = TakeVersionStore.scan(take: take)[0]
        XCTAssertEqual(VersionPaths.resolved(read.version!.edit, sessionFolder: tmp), d)
        XCTAssertEqual(read.version?.id, v.id)
    }
}
