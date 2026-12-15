import CoreGraphics
import XCTest

/// docs/specs/stage-mode.md S10: which surface a take shows, where the console opens, and what the tiles say.
final class StageConsoleRulesTests: XCTestCase {
    private typealias R = StageConsoleRules

    // MARK: Surface

    func testStageTakeShowsConsole() {
        XCTAssertEqual(R.surface(recording: true, recordOnly: true, isStage: true, dismissed: false), .console)
    }

    func testRecordTakeKeepsPill() {
        XCTAssertEqual(R.surface(recording: true, recordOnly: true, isStage: false, dismissed: false), .pill)
        XCTAssertEqual(R.surface(recording: true, recordOnly: true, isStage: false, dismissed: true), .pill)
    }

    func testClosedConsoleBringsPill() {
        XCTAssertEqual(R.surface(recording: true, recordOnly: true, isStage: true, dismissed: true), .pill)
    }

    func testStageSessionShowsConsoleWithNoTake() {
        // Spec S14.3: up and not recording is still the console.
        XCTAssertEqual(R.surface(recording: false, recordOnly: true, isStage: true, dismissed: false), .console)
    }

    func testNothingWithoutASession() {
        XCTAssertEqual(R.surface(recording: true, recordOnly: false, isStage: true, dismissed: false), .none)
        XCTAssertEqual(R.surface(recording: false, recordOnly: false, isStage: true, dismissed: false), .none)
        XCTAssertEqual(R.surface(recording: false, recordOnly: false, isStage: false, dismissed: false), .none)
    }

    func testRecordModeIsUnchangedBetweenTakes() {
        // Record shows its pill while a take rolls and nothing between takes, console never.
        XCTAssertEqual(R.surface(recording: false, recordOnly: true, isStage: false, dismissed: false), .none)
        XCTAssertEqual(R.surface(recording: false, recordOnly: true, isStage: false, dismissed: true), .none)
    }

    func testClosedConsoleWithNoTakeShowsNothingSoHomeComesBack() {
        // Spec S14.5: no pill without a take; the main window's live row is the way back.
        XCTAssertEqual(R.surface(recording: false, recordOnly: true, isStage: true, dismissed: true), .none)
    }

    func testOnlyStageOffersConsoleOnThePill() {
        XCTAssertTrue(R.pillOffersConsole(isStage: true))
        XCTAssertFalse(R.pillOffersConsole(isStage: false))
    }

    func testDismissedIsForgottenWhenTheSessionEnds() {
        XCTAssertTrue(R.dismissedAfter(sessionUp: true, dismissed: true))
        XCTAssertFalse(R.dismissedAfter(sessionUp: false, dismissed: true))
        XCTAssertFalse(R.dismissedAfter(sessionUp: true, dismissed: false))
    }

    // MARK: Window

    private let main = CGRect(x: 0, y: 25, width: 1728, height: 1050)

    func testDefaultFrameIsCentredOnMain() {
        let f = R.frame(saved: nil, main: main, displays: [main])
        XCTAssertEqual(f.size, R.defaultSize)
        XCTAssertEqual(f.midX, main.midX, accuracy: 1)
        XCTAssertEqual(f.midY, main.midY, accuracy: 1)
    }

    func testDefaultFrameShrinksOnASmallDisplay() {
        let small = CGRect(x: 0, y: 0, width: 1100, height: 700)
        let f = R.frame(saved: nil, main: small, displays: [small])
        XCTAssertEqual(f.width, 1020)
        XCTAssertEqual(f.height, 640)
        XCTAssertTrue(small.contains(f))
    }

    func testDefaultFrameNeverUnderMinimumOnABigEnoughDisplay() {
        let tight = CGRect(x: 0, y: 0, width: 1040, height: 660)
        let f = R.frame(saved: nil, main: tight, displays: [tight])
        XCTAssertGreaterThanOrEqual(f.width, R.minSize.width)
        XCTAssertGreaterThanOrEqual(f.height, R.minSize.height)
    }

    func testSavedFrameIsKept() {
        let saved = CGRect(x: 200, y: 150, width: 1100, height: 700)
        XCTAssertEqual(R.frame(saved: saved, main: main, displays: [main]), saved)
    }

    func testSavedFrameOnAnotherDisplayIsKept() {
        let other = CGRect(x: 1728, y: 0, width: 1920, height: 1080)
        let saved = CGRect(x: 1800, y: 100, width: 1200, height: 760)
        XCTAssertEqual(R.frame(saved: saved, main: main, displays: [main, other]), saved)
    }

    func testSavedFrameOnAGoneDisplayFallsBackToMain() {
        let saved = CGRect(x: 4000, y: 100, width: 1200, height: 760)
        let f = R.frame(saved: saved, main: main, displays: [main])
        XCTAssertEqual(f.size, R.defaultSize)
        XCTAssertTrue(main.contains(f))
    }

    func testSavedFrameUnderMinimumIsDropped() {
        let saved = CGRect(x: 100, y: 100, width: 600, height: 400)
        XCTAssertEqual(R.frame(saved: saved, main: main, displays: [main]).size, R.defaultSize)
    }

    func testSavedFrameHangingOffTheEdgeIsPulledBack() {
        let saved = CGRect(x: 1000, y: 100, width: 1100, height: 700)
        let f = R.frame(saved: saved, main: main, displays: [main])
        XCTAssertTrue(main.contains(f))
        XCTAssertEqual(f.size, saved.size)
    }

    // MARK: Layout

    func testDensityFollowsWidth() {
        XCTAssertEqual(R.density(width: 1000), .compact)
        XCTAssertEqual(R.density(width: 1179), .compact)
        XCTAssertEqual(R.density(width: 1180), .roomy)
        XCTAssertEqual(R.density(width: 1600), .roomy)
    }

    func testSideColumnStaysBetweenBounds() {
        XCTAssertEqual(R.sideColumnWidth(for: 1000), 300)
        XCTAssertEqual(R.sideColumnWidth(for: 1280), 384)
        XCTAssertEqual(R.sideColumnWidth(for: 2400), 400)
    }

    func testStripTallerWithRoom() {
        XCTAssertEqual(R.stripHeight(for: 640), 128)
        XCTAssertEqual(R.stripHeight(for: 800), 150)
    }

    // MARK: Top bar and sources

    func testPresenterWords() {
        XCTAssertEqual(R.presenter(.waiting), .init(text: "Waiting for the presenter", tone: .quiet))
        XCTAssertEqual(R.presenter(.slides(current: 3, count: 12)).tone, .live)
        XCTAssertEqual(R.presenter(.streaming).tone, .live)
        XCTAssertEqual(R.presenter(.stopped), .init(text: "Presenter stopped", tone: .quiet))
        XCTAssertEqual(R.presenter(.disconnected), .init(text: "Presenter disconnected", tone: .quiet))
    }

    func testPresentationTileForADeck() {
        let first = R.presentationTile(.slides(current: 1, count: 12), isSource: true)
        XCTAssertEqual(first.detail, "Slide 1 of 12")
        XCTAssertTrue(first.stepping)
        XCTAssertFalse(first.canPrevious)
        XCTAssertTrue(first.canNext)
        let last = R.presentationTile(.slides(current: 12, count: 12), isSource: true)
        XCTAssertTrue(last.canPrevious)
        XCTAssertFalse(last.canNext)
    }

    func testPresentationTileHasNoStepsOffADeck() {
        for phase in [PresentationRules.Phase.waiting, .streaming, .stopped, .disconnected] {
            let t = R.presentationTile(phase, isSource: false)
            XCTAssertFalse(t.stepping)
            XCTAssertFalse(t.canNext)
            XCTAssertFalse(t.canPrevious)
            XCTAssertFalse(t.isSource)
        }
    }

    func testOneSlideDeckDoesNotStep() {
        XCTAssertFalse(R.presentationTile(.slides(current: 1, count: 1), isSource: true).stepping)
    }

    func testSlideTargetIsZeroBasedAndBounded() {
        XCTAssertEqual(R.slideTarget(.slides(current: 3, count: 12), delta: 1), 3)
        XCTAssertEqual(R.slideTarget(.slides(current: 3, count: 12), delta: -1), 1)
        XCTAssertNil(R.slideTarget(.slides(current: 1, count: 12), delta: -1))
        XCTAssertNil(R.slideTarget(.slides(current: 12, count: 12), delta: 1))
        XCTAssertNil(R.slideTarget(.streaming, delta: 1))
    }

    func testCameraTilesLightTheSelectedOnes() {
        let tiles = R.cameraTiles(sources: [("a", "FaceTime", "laptopcomputer"), ("b", "Phone", "iphone")], selected: ["b"])
        XCTAssertEqual(tiles.map(\.on), [false, true])
        XCTAssertEqual(tiles.map(\.name), ["FaceTime", "Phone"])
    }

    // MARK: Sound

    func testSoundRows() {
        XCTAssertEqual(R.soundRows(recordsMacSound: false).map(\.id), ["microphone"])
        XCTAssertEqual(R.soundRows(recordsMacSound: true).map(\.title), ["Microphone", "Mac sound"])
    }

    func testMeterRisesFastAndFallsSlowly() {
        XCTAssertEqual(R.smoothed(previous: 0, target: 1), 0.6, accuracy: 1e-9)
        XCTAssertEqual(R.smoothed(previous: 1, target: 0), 0.8, accuracy: 1e-9)
        XCTAssertEqual(R.smoothed(previous: 0.004, target: 0), 0)
        XCTAssertEqual(R.smoothed(previous: 0.5, target: 5), 1)
    }

    func testWordsNeverSayClass() {
        let words = [R.consoleTitle, R.onTheScreenTitle, R.nothingShownText, R.joinCardTitle, R.joinCardHelp, R.clearHelp,
                     R.presenter(.waiting).text, R.presenter(.slides(current: 1, count: 2)).text,
                     R.presenter(.streaming).text, R.presenter(.stopped).text, R.presenter(.disconnected).text]
        for w in words { XCTAssertFalse(w.lowercased().contains("class"), w) }
    }

    func testTheConsoleShowsTheOldestKnockFirst() {
        var list: [Knock] = []
        list = StageKnockRules.applying(.knock(id: "a", label: "Maya"), to: list)
        list = StageKnockRules.applying(.knock(id: "b", label: "Lee"), to: list)
        XCTAssertEqual(list.first.map { StageKnockRules.wantsToPresent($0.label) }, "Maya wants to present")
        list = StageKnockRules.removing("a", from: list)
        XCTAssertEqual(list.first?.label, "Lee")
    }
}
