import CoreGraphics
import XCTest

/// docs/specs/stage-mode.md S10: which surface a take shows, the console page's sizes, and what the rows say.
final class StageConsoleRulesTests: XCTestCase {
    private typealias R = StageConsoleRules

    // MARK: Surface

    func testStageSessionsSurfaceIsThePageSoNothingFloatsOnIt() {
        // S10.7: on the console page there is no pill, rolling or not.
        XCTAssertEqual(R.surface(recording: true, recordOnly: true, session: .stage, onConsolePage: true), .none)
        XCTAssertEqual(R.surface(recording: false, recordOnly: true, session: .stage, onConsolePage: true), .none)
    }

    func testPillStandsInWhileATakeRollsAndAnotherPageIsUp() {
        XCTAssertEqual(R.surface(recording: true, recordOnly: true, session: .stage, onConsolePage: false), .pill)
    }

    func testNoPillBetweenTakesWhenAwayFromThePage() {
        // S14.5: no take, no pill; Home's live row (Open console) is the way back.
        XCTAssertEqual(R.surface(recording: false, recordOnly: true, session: .stage, onConsolePage: false), .none)
    }

    func testRecordModeKeepsItsPillWhateverThePage() {
        XCTAssertEqual(R.surface(recording: true, recordOnly: true, session: .record, onConsolePage: false), .pill)
        XCTAssertEqual(R.surface(recording: true, recordOnly: true, session: .record, onConsolePage: true), .pill)
        XCTAssertEqual(R.surface(recording: false, recordOnly: true, session: .record, onConsolePage: false), .none)
    }

    func testNothingWithoutASession() {
        XCTAssertEqual(R.surface(recording: true, recordOnly: false, session: .stage, onConsolePage: false), .none)
        XCTAssertEqual(R.surface(recording: false, recordOnly: false, session: .record, onConsolePage: false), .none)
    }

    func testOnlyStageOffersConsoleOnThePill() {
        XCTAssertTrue(R.pillOffersConsole(session: .stage))
        XCTAssertFalse(R.pillOffersConsole(session: .record))
    }

    // MARK: The page

    func testProgramIsExactlySixteenByNineInAWideRoom() {
        // Height is the limit: the picture is as tall as the room and centred, the rest is plain background.
        let f = R.programFrame(in: CGSize(width: 1400, height: 500))
        XCTAssertEqual(f.height, 500)
        XCTAssertEqual(f.width, 889, accuracy: 1)
        XCTAssertEqual(f.midX, 700, accuracy: 1)
        XCTAssertEqual(f.width / f.height, 16.0 / 9.0, accuracy: 0.01)
    }

    func testProgramIsExactlySixteenByNineInATallRoom() {
        // Width is the limit.
        let f = R.programFrame(in: CGSize(width: 800, height: 900))
        XCTAssertEqual(f.width, 800)
        XCTAssertEqual(f.height, 450)
        XCTAssertEqual(f.width / f.height, 16.0 / 9.0, accuracy: 0.01)
    }

    func testNoRoomGivesNoPicture() {
        XCTAssertEqual(R.programFrame(in: .zero), .zero)
        XCTAssertEqual(R.programFrame(in: CGSize(width: 400, height: 0)), .zero)
    }

    func testRightColumnStaysBetweenBounds() {
        XCTAssertEqual(R.rightColumnWidth(for: 1000), 300)
        XCTAssertEqual(R.rightColumnWidth(for: 1512 - 300), 300)
        XCTAssertEqual(R.rightColumnWidth(for: 1512), 363 > 360 ? 360 : 363)
        XCTAssertEqual(R.rightColumnWidth(for: 2400), 360)
    }

    func testSidebarWidthRangeHoldsItsIdeal() {
        XCTAssertTrue(R.sidebarWidth.contains(R.sidebarIdeal))
    }

    func testSubtitleNamesTheSessionAndTheQuestions() {
        XCTAssertEqual(R.subtitle(sessionName: "Design Elements", questionsOpen: true),
                       "Design Elements \u{00B7} Stage session \u{00B7} questions open")
        XCTAssertEqual(R.subtitle(sessionName: "  ", questionsOpen: false), "Stage session \u{00B7} questions not open yet")
    }

    func testNotesPromptSaysWhereTheNoteLands() {
        XCTAssertEqual(NotesRules.prompt(clock: "12:48"), "Type a note. It is saved with the recording at 12:48.")
    }

    func testCameraDetail() {
        XCTAssertEqual(R.cameraDetail(on: true), "In the picture")
        XCTAssertEqual(R.cameraDetail(on: false), "Off")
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

    func testSwitchesOffAreUnavailableWhileTwoCamerasAreOn() {
        let src = ["a", "b", "c"].map { CameraSource(id: $0, name: $0, kind: .builtIn) }
        let two = R.cameraTiles(sources: src, selected: ["a", "b"])
        XCTAssertNil(two[0].unavailableReason); XCTAssertNil(two[1].unavailableReason)
        XCTAssertEqual(two[2].unavailableReason, RecordCameraRules.twoCamerasReason)
        XCTAssertNil(R.cameraTiles(sources: src, selected: ["a"])[2].unavailableReason)
    }

    func testCameraTilesLightTheSelectedOnes() {
        let tiles = R.cameraTiles(sources: [CameraSource(id: "a", name: "FaceTime", kind: .builtIn), CameraSource(id: "b", name: "Phone", kind: .builtIn)], selected: ["b"])
        XCTAssertEqual(tiles.map(\.on), [false, true])
        XCTAssertEqual(tiles.map(\.name), ["FaceTime", "Phone"])
    }

    func testRemoveShowsWheneverAPresenterIsConnected() {
        XCTAssertTrue(R.presenterConnected(.streaming, link: .connected))
        XCTAssertTrue(R.presenterConnected(.slides(current: 1, count: 3), link: .connected))
        XCTAssertTrue(R.presenterConnected(.stopped, link: .connected))
        XCTAssertTrue(R.presenterConnected(.waiting, link: .connected), "connected but not sharing yet")
        XCTAssertFalse(R.presenterConnected(.waiting, link: .waiting))
        XCTAssertFalse(R.presenterConnected(.disconnected, link: .waiting))
        XCTAssertEqual(R.removePresenterAsk, "Remove the presenter?")
    }

    func testAPhoneCameraTileSaysWhereItIs() {
        let idle = CameraSource(id: "i", name: "iPhone \u{00B7} Wi-Fi", kind: .phoneOverWiFi, detail: "Connected")
        let live = CameraSource(id: "l", name: "iPhone \u{00B7} Wi-Fi", kind: .phoneOverWiFi, detail: "Connected")
        let tiles = R.cameraTiles(sources: [idle, live], selected: ["l"])
        XCTAssertEqual(tiles.map(\.detail), ["Connected", "In the picture"])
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

    // MARK: Projector button

    func testProjectorButtonOpensOnlyWithAnExtendedDisplay() {
        let ok = R.projectorButton(open: false, displays: 2, mirrored: false)
        XCTAssertTrue(ok.enabled); XCTAssertFalse(ok.lit); XCTAssertEqual(ok.help, R.projectorOpenHelp)
        let none = R.projectorButton(open: false, displays: 1, mirrored: false)
        XCTAssertFalse(none.enabled)
        XCTAssertTrue(none.help.hasPrefix(RoomDisplayNote.connect.text))
        let mirrored = R.projectorButton(open: false, displays: 1, mirrored: true)
        XCTAssertFalse(mirrored.enabled)
        XCTAssertTrue(mirrored.help.hasPrefix(RoomDisplayNote.mirrored.text))
    }

    func testProjectorButtonIsLitAndAlwaysCanCloseWhileOpen() {
        let open = R.projectorButton(open: true, displays: 1, mirrored: false)   // the display went away
        XCTAssertTrue(open.lit); XCTAssertTrue(open.enabled); XCTAssertEqual(open.help, R.projectorCloseHelp)
    }

    func testProjectorWordsForEveryState() {
        XCTAssertEqual(R.projectorButton(open: false, displays: 2, mirrored: false, displayName: "DELL U2720Q").title, "Projector: off")
        XCTAssertEqual(R.projectorButton(open: true, displays: 2, mirrored: false).title, "Projector: on")
        let named = R.projectorButton(open: true, displays: 2, mirrored: false, displayName: "DELL U2720Q")
        XCTAssertEqual(named.title, "Projector: on \u{00B7} DELL U2720Q")
        XCTAssertEqual(named.compactTitle, "Projector: on")
        XCTAssertEqual(R.projectorButton(open: true, displays: 2, mirrored: false, displayName: "  ").title, "Projector: on")
        XCTAssertEqual(R.projectorButton(open: false, displays: 1, mirrored: false).title, "Projector: no second screen")
        XCTAssertEqual(R.projectorButton(open: false, displays: 1, mirrored: true).title, "Projector: screen is mirrored")
    }

    // MARK: Bottom bar

    func testElapsedClockFormats() {
        XCTAssertEqual(R.elapsedClock(0), "00:00")
        XCTAssertEqual(R.elapsedClock(247), "04:07")
        XCTAssertEqual(R.elapsedClock(3599), "59:59")
        XCTAssertEqual(R.elapsedClock(3729), "1:02:09")
        XCTAssertEqual(R.elapsedClock(-5), "00:00")
    }

    func testRecordGroupWordsIdleRecordingPaused() {
        let idle = R.recordGroup(recording: false, paused: false, elapsed: nil)
        XCTAssertFalse(idle.showsClock); XCTAssertEqual(idle.recordTitle, "Record")
        let rolling = R.recordGroup(recording: true, paused: false, elapsed: 65)
        XCTAssertTrue(rolling.showsClock)
        XCTAssertEqual(rolling.clock, "01:05"); XCTAssertEqual(rolling.pauseTitle, "Pause"); XCTAssertEqual(rolling.stopTitle, "Stop")
        let paused = R.recordGroup(recording: true, paused: true, elapsed: 65)
        XCTAssertEqual(paused.clock, "Paused 01:05"); XCTAssertEqual(paused.pauseTitle, "Resume"); XCTAssertEqual(paused.stopTitle, "Stop")
    }


    func testPresenterQualityLine() {
        let good = StageConsoleRules.videoQuality(width: 1920, height: 1080, fps: 30, kbps: 4200, limit: "none")
        XCTAssertEqual(good.subtitle, "1920\u{00D7}1080 \u{00B7} 30 fps \u{00B7} 4.2 Mbps"); XCTAssertNil(good.warning)
        XCTAssertEqual(StageConsoleRules.videoQuality(width: 1920, height: 1080, fps: 30, kbps: 4200, limit: "bandwidth").warning, "Their internet is limiting the picture. Ask them to try a stronger connection.")
        XCTAssertEqual(StageConsoleRules.videoQuality(width: 1920, height: 1080, fps: 30, kbps: 4200, limit: "cpu").warning, "Their computer is limiting the picture. Ask them to close other apps.")
        XCTAssertEqual(StageConsoleRules.videoQuality(width: 1920, height: 1080, fps: 8, kbps: 400, limit: nil).warning, "The picture may look soft. Ask them to share a bigger window or the whole screen.")
        XCTAssertEqual(StageConsoleRules.videoQuality(width: 960, height: 540, fps: 30, kbps: 900, limit: "none").warning, "The picture may look soft. Ask them to share a bigger window or the whole screen.")
    }

    func testTheSidebarStartsJustBelowTheTrafficLightsOnceNotTwice() {
        let r = StageConsoleRules.self
        // Windowed: the title bar's own inset (63) already clears the lights (55); only the last 4 pt of the 12 pt gap is added.
        XCTAssertEqual(r.sidebarTopInset(safeTop: 63, fullScreen: false), 4)
        XCTAssertEqual(r.sidebarTopInset(safeTop: 70, fullScreen: false), 0)
        // A smaller inset gets only what is missing.
        XCTAssertEqual(r.sidebarTopInset(safeTop: 40, fullScreen: false), 27)
        XCTAssertEqual(r.sidebarTopInset(safeTop: 0, fullScreen: false), 67)
        // Full screen has no traffic lights: a plain margin, whatever the inset.
        XCTAssertEqual(r.sidebarTopInset(safeTop: 52, fullScreen: true), r.sidebarMargin)
        XCTAssertEqual(r.sidebarTopInset(safeTop: 0, fullScreen: true), r.sidebarMargin)
    }

    func testASmallWholeScreenIsNotCalledASmallWindow() {
        let q = StageConsoleRules.videoQuality(width: 640, height: 412, fps: 19, kbps: 300, limit: "none", path: .data, small: true, surface: "monitor")
        XCTAssertEqual(q.warning, "The picture is arriving small. Ask the presenter to share again.")
        XCTAssertFalse(q.warning?.contains("window") ?? true)
        let w = StageConsoleRules.videoQuality(width: 640, height: 413, fps: 19, kbps: 300, limit: "none", path: .data, small: true, surface: "window")
        XCTAssertEqual(w.warning, StageConsoleRules.smallCaptureLine)
    }

    func testAddMarkerWords() {
        XCTAssertEqual(StageConsoleRules.markMomentTitle, "Add marker")
        XCTAssertEqual(StageConsoleRules.markMomentHelp(recording: true),
                       "Drops a marker at this moment in the recording, so you can find it later in the editor.")
        XCTAssertEqual(StageConsoleRules.markMomentHelp(recording: false), "Start recording to add notes.")
    }
}
