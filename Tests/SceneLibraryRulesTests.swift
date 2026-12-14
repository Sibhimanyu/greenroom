import XCTest

// Spec: studio-recording R75, the scene library owns its saving, import and undo.
final class SceneLibraryRulesTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let name = "SceneLibraryRulesTests-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: name)!
        d.removePersistentDomain(forName: name)
        return d
    }

    private func library(_ names: [String] = [], order: [String] = []) -> ShotLibrary {
        ShotLibrary(saved: names.map { ShotDesign(id: "custom-\($0)", name: $0) }, order: order)
    }

    private let t0 = Date(timeIntervalSince1970: 1_000)

    // MARK: Saving

    // Spec: studio-recording R75.1
    func testSavedLibraryLoadsBackWithItsOrder() {
        let d = defaults()
        let lib = library(["A", "B"], order: ["custom-B", "custom-A"])
        SceneLibraryStore.save(lib, replacing: ShotLibrary(), to: d)
        let back = SceneLibraryStore.load(from: d)
        XCTAssertEqual(back.order, ["custom-B", "custom-A"])
        XCTAssertEqual(back.saved.map(\.id), ["custom-A", "custom-B"])
    }

    // Spec: studio-recording R75.1
    func testOnlyWhatChangedIsWritten() {
        let d = defaults()
        let old = library(["A"], order: ["custom-A"])
        SceneLibraryStore.save(old, replacing: ShotLibrary(), to: d)
        var next = old
        next.order = []
        SceneLibraryStore.save(next, replacing: old, to: d)
        let back = SceneLibraryStore.load(from: d)
        XCTAssertEqual(back.order, [])
        XCTAssertEqual(back.saved.map(\.id), ["custom-A"])
    }

    // MARK: Import

    // Spec: studio-recording R75.2
    func testImportingKeepsThisMacsSceneOrder() {
        let mine = library(["A", "B"], order: ["custom-B", "custom-A"])
        let imported = SceneLibraryImport.imported(saved: [ShotDesign(id: "custom-A", name: "A"), ShotDesign(id: "custom-B", name: "B")], keeping: mine)
        XCTAssertEqual(imported.order, ["custom-B", "custom-A"])
        XCTAssertEqual(imported.all.map(\.id).prefix(2), ["custom-B", "custom-A"])
    }

    // Spec: studio-recording R75.2
    func testImportedSceneThatThisMacDoesNotOrderFollowsTheOthers() {
        let mine = library(["A"], order: ["custom-A"])
        let imported = SceneLibraryImport.imported(saved: [ShotDesign(id: "custom-A", name: "A"), ShotDesign(id: "custom-N", name: "N")], keeping: mine)
        let ids = imported.all.map(\.id)
        XCTAssertEqual(ids.first, "custom-A")
        XCTAssertEqual(ids.last, "custom-N")
    }

    // MARK: Undo

    // Spec: studio-recording R75.3
    func testUndoAndRedoWalkTheEditsAcrossSurfaces() {
        let a = library(), b = library(["A"]), c = library(["A", "B"])
        var h = SceneLibraryHistory()
        // A Settings edit, then (a second later) one from Home's arranger: different names, so two steps.
        XCTAssertTrue(h.record(name: "New Scene", before: a, after: b, at: t0))
        XCTAssertTrue(h.record(name: "Move in Meeting", before: b, after: c, at: t0.addingTimeInterval(5)))
        XCTAssertEqual(h.undoName, "Move in Meeting")
        XCTAssertEqual(h.undo(current: c)?.library, b, "Settings can undo what Home's arranger did")
        XCTAssertEqual(h.undo(current: b)?.library, a)
        XCTAssertNil(h.undo(current: a))
        XCTAssertEqual(h.redo(current: a)?.library, b)
        XCTAssertEqual(h.redo(current: b)?.library, c)
        XCTAssertNil(h.redo(current: c))
    }

    // Spec: studio-recording R75.3
    func testADragIsOneUndoStep() {
        var h = SceneLibraryHistory()
        var current = library(["A"])
        let start = current
        for i in 1...20 {
            var next = current
            next.saved[0].name = "A\(i)"
            h.record(name: "Move in Meeting", before: current, after: next, at: t0.addingTimeInterval(Double(i) * 0.05))
            current = next
        }
        XCTAssertEqual(h.undoSteps.count, 1)
        XCTAssertEqual(h.undo(current: current)?.library, start, "one undo goes back to before the drag")
        XCTAssertNil(h.undo(current: start))
    }

    // Spec: studio-recording R75.3
    func testEditsOfTheSameKindFarApartAreSeparateSteps() {
        var h = SceneLibraryHistory()
        h.record(name: "Move in Meeting", before: library(), after: library(["A"]), at: t0)
        h.record(name: "Move in Meeting", before: library(["A"]), after: library(["A", "B"]), at: t0.addingTimeInterval(3))
        XCTAssertEqual(h.undoSteps.count, 2)
    }

    // Spec: studio-recording R75.3
    func testANewEditClearsTheRedo() {
        var h = SceneLibraryHistory()
        h.record(name: "One", before: library(), after: library(["A"]), at: t0)
        _ = h.undo(current: library(["A"]))
        XCTAssertNotNil(h.redoName)
        h.record(name: "Two", before: library(), after: library(["B"]), at: t0.addingTimeInterval(9))
        XCTAssertNil(h.redoName)
    }

    // Spec: studio-recording R75.3
    func testAnEditThatChangesNothingMakesNoStep() {
        var h = SceneLibraryHistory()
        XCTAssertFalse(h.record(name: "Rename Scene", before: library(["A"]), after: library(["A"]), at: t0))
        XCTAssertNil(h.undoName)
    }

    // Spec: studio-recording R75.3
    func testTheHistoryIsBounded() {
        var h = SceneLibraryHistory()
        var current = library()
        for i in 0..<(SceneLibraryHistory.limit + 20) {
            let next = library(["n\(i)"])
            h.record(name: "Edit \(i)", before: current, after: next, at: t0.addingTimeInterval(Double(i) * 10))
            current = next
        }
        XCTAssertEqual(h.undoSteps.count, SceneLibraryHistory.limit)
    }
}
