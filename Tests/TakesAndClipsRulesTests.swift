import XCTest

/// The Watch page's one "Takes and clips" list (docs/specs/editor-redesign.md R7 to R13).
final class TakesAndClipsRulesTests: XCTestCase {
    private func at(_ minute: Int) -> Date { Date(timeIntervalSince1970: 1_700_000_000 + Double(minute) * 60) }
    private func url(_ name: String) -> URL { URL(fileURLWithPath: "/s/\(name)") }

    private func take(_ name: String, _ minute: Int, custom: String? = nil, editedFrom: String? = nil) -> TakeClipItem {
        TakeClipItem(id: url(name), kind: .take, date: at(minute), length: 600, stamp: "t\(minute)",
                     customName: custom, clipOf: nil, editedFrom: editedFrom)
    }
    private func clip(_ name: String, _ minute: Int, of take: String?, custom: String? = nil) -> TakeClipItem {
        TakeClipItem(id: url(name), kind: .clip, date: at(minute), length: 60, stamp: "c\(minute)",
                     customName: custom, clipOf: take, editedFrom: nil)
    }
    private func names(_ rows: [TakeClipRow]) -> [String] { rows.map(\.name) }

    // Spec: editor-redesign R8
    func testTakesAreInTimeOrderWhateverTheInputOrder() {
        let rows = TakesAndClips.rows([take("b.mp4", 30), take("a.mp4", 0)])
        XCTAssertEqual(rows.map(\.item.fileName), ["a.mp4", "b.mp4"])
        XCTAssertEqual(names(rows), ["Take 1", "Take 2"])
    }

    // Spec: editor-redesign R8
    func testClipsNestUnderTheirTakeInTimeOrder() {
        let rows = TakesAndClips.rows([
            clip("c2.mp4", 20, of: "a.mp4"), take("b.mp4", 30), take("a.mp4", 0), clip("c1.mp4", 10, of: "a.mp4"),
            clip("c3.mp4", 40, of: "b.mp4")])
        XCTAssertEqual(rows.map(\.item.fileName), ["a.mp4", "c1.mp4", "c2.mp4", "b.mp4", "c3.mp4"])
        XCTAssertEqual(rows.map(\.depth), [0, 1, 1, 0, 1])
    }

    // Spec: editor-redesign R8
    func testAnEditedVersionComesAfterItsTakeAndItsClips() {
        let rows = TakesAndClips.rows([
            take("b.mp4", 60), take("a-edit.mp4", 50, editedFrom: "a.mp4"), take("a.mp4", 0), clip("c.mp4", 10, of: "a.mp4")])
        XCTAssertEqual(rows.map(\.item.fileName), ["a.mp4", "c.mp4", "a-edit.mp4", "b.mp4"])
        XCTAssertEqual(rows[2].name, "Take 1, edited")
        XCTAssertEqual(rows[2].depth, 0)
        XCTAssertEqual(rows[3].name, "Take 2", "an edited version is not a take number")
    }

    // Spec: editor-redesign R8, R11
    func testAnEditedVersionFollowsItsSourceNewName() {
        let rows = TakesAndClips.rows([take("a.mp4", 0, custom: "Poem"), take("e.mp4", 5, editedFrom: "a.mp4")])
        XCTAssertEqual(names(rows), ["Poem", "Poem, edited"])
    }

    // Spec: editor-redesign R8
    func testALooseClipStandsAmongTheTakesByTime() {
        let rows = TakesAndClips.rows([take("a.mp4", 0), take("b.mp4", 60), clip("buffer.mp4", 30, of: nil)])
        XCTAssertEqual(rows.map(\.item.fileName), ["a.mp4", "buffer.mp4", "b.mp4"])
        XCTAssertEqual(rows.map(\.depth), [0, 0, 0])
    }

    // Spec: editor-redesign R8
    func testAClipWhoseTakeIsGoneIsLooseNotLost() {
        let rows = TakesAndClips.rows([clip("c.mp4", 5, of: "gone.mp4")])
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows[0].depth, 0)
    }

    // Spec: editor-redesign R8
    func testAnEditWithNoSourceStillShows() {
        let rows = TakesAndClips.rows([take("e.mp4", 5, editedFrom: "gone.mp4")])
        XCTAssertEqual(names(rows), ["Edited recording"])
    }

    // Spec: editor-redesign R9
    func testAClipBelongsToTheFirstTakeThatExportsToIt() {
        let takes = [(take: "a.mp4", clipFiles: ["Clip 1 (2 min).mp4"]),
                     (take: "b.mp4", clipFiles: ["Clip 1 (2 min).mp4", "Clip 2 (1 min).mp4"])]
        XCTAssertEqual(TakesAndClips.owner(ofClipFile: "Clip 1 (2 min).mp4", takes: takes), "a.mp4")
        XCTAssertEqual(TakesAndClips.owner(ofClipFile: "Clip 2 (1 min).mp4", takes: takes), "b.mp4")
        XCTAssertNil(TakesAndClips.owner(ofClipFile: "Clip 9.mp4", takes: takes))
    }

    // Spec: editor-redesign R11
    func testDefaultNames() {
        let rows = TakesAndClips.rows([take("a.mp4", 0), clip("c.mp4", 1, of: "a.mp4")])
        XCTAssertEqual(rows[0].name, "Take 1")
        XCTAssertEqual(rows[1].name, "Clip \u{00B7} c1")
        XCTAssertFalse(rows[0].isCustomName)
    }

    // Spec: editor-redesign R11
    func testATypedNameWinsAndMarksTheRowCustom() {
        let rows = TakesAndClips.rows([take("a.mp4", 0, custom: "Morning"), clip("c.mp4", 1, of: "a.mp4", custom: "Priya's answer")])
        XCTAssertEqual(names(rows), ["Morning", "Priya's answer"])
        XCTAssertTrue(rows.allSatisfy(\.isCustomName))
    }

    // Spec: editor-redesign R11
    func testCleanedNameTrimsAndEmptyMeansDefault() {
        XCTAssertEqual(TakesAndClips.cleanedName("  Reading the poem \n"), "Reading the poem")
        XCTAssertEqual(TakesAndClips.cleanedName("one\ntwo"), "one two")
        XCTAssertNil(TakesAndClips.cleanedName(""))
        XCTAssertNil(TakesAndClips.cleanedName("   \n  "))
    }

    // Spec: editor-redesign R11
    func testCleanedNameIsCutAt80AndSharedNamesAreAllowed() {
        let long = String(repeating: "a", count: 200)
        XCTAssertEqual(TakesAndClips.cleanedName(long)?.count, TakesAndClips.longestName)
        let rows = TakesAndClips.rows([take("a.mp4", 0, custom: "Same"), take("b.mp4", 5, custom: "Same")])
        XCTAssertEqual(names(rows), ["Same", "Same"])
    }

    // Spec: editor-redesign R10
    func testArrowKeysStopAtTheEnds() {
        let rows = TakesAndClips.rows([take("a.mp4", 0), take("b.mp4", 5), take("c.mp4", 9)])
        XCTAssertEqual(TakesAndClips.moved(in: rows, from: url("a.mp4"), by: 1), url("b.mp4"))
        XCTAssertEqual(TakesAndClips.moved(in: rows, from: url("c.mp4"), by: 1), url("c.mp4"))
        XCTAssertEqual(TakesAndClips.moved(in: rows, from: url("a.mp4"), by: -1), url("a.mp4"))
        XCTAssertEqual(TakesAndClips.moved(in: rows, from: nil, by: 1), url("a.mp4"))
        XCTAssertEqual(TakesAndClips.moved(in: rows, from: nil, by: -1), url("c.mp4"))
        XCTAssertNil(TakesAndClips.moved(in: [], from: nil, by: 1))
    }

    // Spec: editor-redesign R12
    func testNamesTableSetsClearsAndForgets() {
        var table = TakeNames.setting("  Poem ", for: "a.mp4", in: nil)
        XCTAssertEqual(table, ["a.mp4": "Poem"])
        table = TakeNames.setting("Other", for: "b.mp4", in: table)
        XCTAssertEqual(table?.count, 2)
        table = TakeNames.setting("   ", for: "a.mp4", in: table)
        XCTAssertEqual(table, ["b.mp4": "Other"], "an empty name goes back to the default")
        XCTAssertNil(TakeNames.removing("b.mp4", from: table), "no names left, no table")
        XCTAssertNil(TakeNames.setting("", for: "a.mp4", in: nil))
    }

    // Spec: editor-redesign R11
    func testCommitWritesOnlyWhatChanged() {
        XCTAssertEqual(TakeRename.commit(draft: "Poem", current: "Poem"), .unchanged)
        XCTAssertEqual(TakeRename.commit(draft: " Poem\n", current: "Poem"), .unchanged)
        XCTAssertEqual(TakeRename.commit(draft: "Poem 2", current: "Poem"), .set("Poem 2"))
        XCTAssertEqual(TakeRename.commit(draft: "", current: "Poem"), .set(nil))
        XCTAssertEqual(TakeRename.commit(draft: "  ", current: nil), .unchanged, "still the default")
        XCTAssertEqual(TakeRename.commit(draft: "Take 1", current: nil), .set("Take 1"))
    }

    // Spec: editor-redesign R10, R11
    func testListKeys() {
        XCTAssertEqual(TakeRename.listKey(keyCode: 126, renaming: false), .previous)
        XCTAssertEqual(TakeRename.listKey(keyCode: 125, renaming: false), .next)
        XCTAssertEqual(TakeRename.listKey(keyCode: 36, renaming: false), .rename)
        XCTAssertNil(TakeRename.listKey(keyCode: 36, renaming: true), "Return belongs to the field while typing")
        XCTAssertNil(TakeRename.listKey(keyCode: 125, renaming: true))
        XCTAssertNil(TakeRename.listKey(keyCode: 0, renaming: false))
    }

    // Spec: editor-redesign R11
    func testClipStampReadsTheFileName() {
        XCTAssertEqual(TakesAndClips.clipStamp(fromFileName: "Clip 12-34-56 (5 min).mp4"), "12:34:56 (5 min)")
        XCTAssertEqual(TakesAndClips.clipStamp(fromFileName: "Clip 09-01-02.mp4"), "09:01:02")
        XCTAssertEqual(TakesAndClips.clipStamp(fromFileName: "Clip odd.mp4"), "odd")
    }

    // MARK: R88 the link from an edited save back to its take

    // Spec: editor-redesign R88
    func testAnEditKnowsItsSourceTakeOnlyInsideASessionFolder() {
        let root = URL(fileURLWithPath: "/r/Greenroom")
        XCTAssertEqual(EditSource.of(take: root.appendingPathComponent("Tue class/a.mp4"), recordingsRoot: root),
                       EditSource(folder: "Tue class", file: "a.mp4"))
        XCTAssertNil(EditSource.of(take: root.appendingPathComponent("loose.mp4"), recordingsRoot: root))
        XCTAssertNil(EditSource.of(take: URL(fileURLWithPath: "/elsewhere/x/a.mp4"), recordingsRoot: root))
    }

    // Spec: editor-redesign R88
    func testTheLinkRoundTripsThroughJSON() throws {
        let link = EditSource(folder: "Tue class", file: "a.mp4")
        let data = try JSONEncoder().encode(link)
        XCTAssertEqual(try JSONDecoder().decode(EditSource.self, from: data), link)
    }

    // Spec: editor-redesign R88
    func testAnEditedSaveFromAnotherFolderListsRightAfterItsTake() {
        let edits = [
            EditedVersions.Candidate(url: URL(fileURLWithPath: "/r/Tue class \u{2013} Edited/a (edited).mp4"), date: at(50),
                                     length: 2407, customName: nil, source: EditSource(folder: "Tue class", file: "a.mp4")),
            EditedVersions.Candidate(url: URL(fileURLWithPath: "/r/Wed \u{2013} Edited/w.mp4"), date: at(55),
                                     length: 10, customName: nil, source: EditSource(folder: "Wed", file: "w.mp4"))]
        let extra = EditedVersions.items(forFolder: "Tue class", among: edits, stamp: { _ in "11:20 AM" })
        XCTAssertEqual(extra.count, 1, "only this session's edits")
        let rows = TakesAndClips.rows([take("a.mp4", 0), clip("c.mp4", 10, of: "a.mp4"), take("b.mp4", 60)] + extra)
        XCTAssertEqual(rows.map(\.item.fileName), ["a.mp4", "c.mp4", "a (edited).mp4", "b.mp4"])
        XCTAssertEqual(rows[2].name, "Take 1, edited")
        XCTAssertEqual(rows[2].subtitle, "Saved 11:20 AM")
    }

    // Spec: editor-redesign R88
    func testAnEditWhoseTakeIsGoneStandsOnItsOwn() {
        let edits = [EditedVersions.Candidate(url: URL(fileURLWithPath: "/r/e/x.mp4"), date: at(30), length: nil,
                                              customName: "Short version", source: EditSource(folder: "Tue", file: "gone.mp4"))]
        let rows = TakesAndClips.rows([take("a.mp4", 0)] + EditedVersions.items(forFolder: "Tue", among: edits, stamp: { _ in "" }))
        XCTAssertEqual(rows.map(\.name), ["Take 1", "Short version"])
    }
}
