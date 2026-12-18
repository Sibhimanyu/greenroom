import XCTest

// Spec: editor-redesign R91 to R95
final class EditorSaveRulesTests: XCTestCase {
    private let a = URL(fileURLWithPath: "/t/a.mp4"), b = URL(fileURLWithPath: "/t/b.mp4")

    func testBackNeverWaitsForASave() {
        XCTAssertEqual(EditorSaveRules.back(hasVideo: true, hasUnsavedEdits: true, savedCardUp: false, savingThisTake: true), .closeVideo)
        XCTAssertEqual(EditorSaveRules.back(hasVideo: false, hasUnsavedEdits: false, savedCardUp: false, savingThisTake: false), .leavePage)
    }

    func testBackStillAsksAboutEditsNobodyIsSaving() {
        XCTAssertEqual(EditorSaveRules.back(hasVideo: true, hasUnsavedEdits: true, savedCardUp: false, savingThisTake: false), .askAboutEdits)
        XCTAssertEqual(EditorSaveRules.back(hasVideo: true, hasUnsavedEdits: false, savedCardUp: false, savingThisTake: false), .closeVideo)
        XCTAssertEqual(EditorSaveRules.back(hasVideo: true, hasUnsavedEdits: true, savedCardUp: true, savingThisTake: false), .ignore)
    }

    func testOnlyASecondSaveIsRefused() {
        XCTAssertTrue(EditorSaveRules.canStart(saveRunning: false))
        XCTAssertFalse(EditorSaveRules.canStart(saveRunning: true))
    }

    func testFinishNeverClosesADifferentVideo() {
        XCTAssertEqual(EditorSaveRules.finish(openSource: a, savedFrom: a), .closeAndShowCard)
        XCTAssertEqual(EditorSaveRules.finish(openSource: nil, savedFrom: a), .showCard)
        XCTAssertEqual(EditorSaveRules.finish(openSource: b, savedFrom: a), .toastOnly)
    }

    func testBannerOnlyWhenNobodyWatches() {
        XCTAssertFalse(EditorSaveRules.shouldNotify(viewerOnThisTake: true, appActive: true))
        XCTAssertTrue(EditorSaveRules.shouldNotify(viewerOnThisTake: false, appActive: true))
        XCTAssertTrue(EditorSaveRules.shouldNotify(viewerOnThisTake: true, appActive: false))
    }

    func testWhereProgressShows() {
        XCTAssertTrue(EditorSaveRules.showsProgressHere(saving: true, savingSource: a, openSource: a))
        XCTAssertFalse(EditorSaveRules.showsProgressHere(saving: true, savingSource: a, openSource: b))
        XCTAssertFalse(EditorSaveRules.showsProgressHere(saving: true, savingSource: a, openSource: nil))
        XCTAssertFalse(EditorSaveRules.showsProgressHere(saving: false, savingSource: a, openSource: a))
        XCTAssertTrue(EditorSaveRules.showsIndicator(saving: true, progressShownHere: false))
        XCTAssertFalse(EditorSaveRules.showsIndicator(saving: true, progressShownHere: true))
        XCTAssertFalse(EditorSaveRules.showsIndicator(saving: false, progressShownHere: false))
    }

    func testWords() {
        XCTAssertEqual(EditorSaveRules.indicatorText(name: "Take 2", fraction: 0.376), "Saving Take 2\u{2026} 37%")
        XCTAssertEqual(EditorSaveRules.percent(1.4), 100)
        XCTAssertEqual(EditorSaveRules.percent(-1), 0)
        for text in [EditorSaveRules.alreadyRunning, EditorSaveRules.quitMessage, EditorSaveRules.savedBody,
                     EditorSaveRules.indicatorText(name: "x", fraction: 0)] {
            XCTAssertFalse(text.contains("\u{2014}"))
        }
    }

    func testSaveHoldsTheMacAwakeUntilItEnds() {
        XCTAssertEqual(StayAwakeRules.step(holding: false, editorSaving: true), .begin)
        XCTAssertEqual(StayAwakeRules.step(holding: true, editorSaving: true), .nothing)
        XCTAssertEqual(StayAwakeRules.step(holding: true, editorSaving: false), .end)
        XCTAssertEqual(StayAwakeRules.step(holding: false, editorSaving: false), .nothing)
    }

    @MainActor func testOwnerHoldsOncePerSave() {
        var begun = 0, ended = 0
        let owner = StayAwake(hold: .init(begin: { begun += 1; return NSObject() }, end: { _ in ended += 1 }), log: { _ in })
        owner.update(editorSaving: true)
        owner.update(editorSaving: true)
        owner.update(editorSaving: false)
        owner.update(editorSaving: false)
        XCTAssertEqual(begun, 1)
        XCTAssertEqual(ended, 1)
    }
}
