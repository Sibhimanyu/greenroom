import XCTest

// Spec: studio-recording R115
// One answer per question about the recording (owner, 2026-12-15: "why are there so many architectural issues like
// this"): what it starts on and whether it starts by itself, Meeting or Record, where it is up to, how my camera is drawn.
// Each question has one owner; these tests feed the surfaces' own wording and rules the same state and check they agree.
final class OneAnswerRecordingTests: XCTestCase {
    private let lib = ShotLibrary()
    private typealias R = RecordingStartRules

    // MARK: 5. Does it start by itself, and on what?

    // Spec: studio-recording R115.1
    func testItStartsByItselfWhenTheSwitchIsOnInAMeetingOnly() {
        XCTAssertTrue(R.startsWithMeeting(autoRecord: true, session: .meeting))
        XCTAssertFalse(R.startsWithMeeting(autoRecord: false, session: .meeting))
        XCTAssertFalse(R.startsWithMeeting(autoRecord: true, session: .record), "a Record take starts on the Record press")
    }

    // Spec: studio-recording R115.1 (audit 5: Scenes off + "Start recording with the meeting" on)
    func testScenesOffWithAutoRecordOnTheTileThePlanAndTheIslandAllSayItStarts() {
        let starts = R.startsWithMeeting(autoRecord: true, session: .meeting)   // the Scenes switch is not an input
        // The tile
        XCTAssertEqual(RecordLiteRules.dockValue(startsWithMeeting: starts), "Auto-start")
        XCTAssertNotEqual(RecordLiteRules.dockValue(startsWithMeeting: starts), "Recording off")
        XCTAssertEqual(RecordLiteRules.tileSpoken(startsWithMeeting: starts), "Starts with the meeting")
        XCTAssertEqual(RecordLiteRules.tileHelp(autoRecord: starts), "Recording starts by itself with the meeting.")
        // The panel's line, with Scenes off, still says it starts with the meeting
        XCTAssertTrue(RecordLiteRules.summary(autoRecord: starts, scene: "Share + camera", scenesOn: false)
            .hasPrefix("Recording starts with the meeting."))
        // The start plan Start runs, and so the island's "Recording" step
        let plan = MeetingStartRules.plan(mode: .create, isGuestJoin: false, arranges: false, autoRecord: starts)
        XCTAssertTrue(plan.steps.contains(.autoRecord))
        let off = MeetingStartRules.plan(mode: .create, isGuestJoin: false, arranges: false,
                                         autoRecord: R.startsWithMeeting(autoRecord: false, session: .meeting))
        XCTAssertFalse(off.steps.contains(.autoRecord))
        XCTAssertEqual(RecordLiteRules.dockValue(startsWithMeeting: false), "Manual")
    }

    // Spec: studio-recording R115.2
    func testTheStartIsTheStartingSceneUntilMyShareOrScenesOrRecordTakeItOver() {
        let me = R.start(session: .meeting, scenesOn: true, startingSceneID: ShotBuiltIns.myStageID, followsMyShare: false, library: lib)
        XCTAssertEqual(me, R.Start(id: ShotBuiltIns.myStageID, name: "Me"))
        let everyone = R.start(session: .meeting, scenesOn: true, startingSceneID: ShotBuiltIns.everyoneID, followsMyShare: false, library: lib)
        XCTAssertEqual(everyone.id, ShotBuiltIns.everyoneID)
        // R80, R110: my screen is on, the director starts on Share + camera
        let sharing = R.start(session: .meeting, scenesOn: true, startingSceneID: ShotBuiltIns.myStageID, followsMyShare: true, library: lib)
        XCTAssertEqual(sharing, R.Start(id: ShotBuiltIns.shareCameraID, name: "Share + camera"))
        // R41.2: Scenes off, whatever scene is saved
        let off = R.start(session: .meeting, scenesOn: false, startingSceneID: ShotBuiltIns.everyoneID, followsMyShare: false, library: lib)
        XCTAssertEqual(off.id, ShotBuiltIns.shareCameraID)
        // R61: Record mode's start is its arrangement, never the saved scene
        let record = R.start(session: .record, scenesOn: true, startingSceneID: ShotBuiltIns.everyoneID, followsMyShare: false, library: lib)
        XCTAssertEqual(record.id, RecordArrangementRules.designID)
        XCTAssertEqual(record.name, R.recordArrangementName)
    }

    // Spec: studio-recording R115.2
    func testASceneThatIsGoneStartsOnMe() {
        let gone = R.start(session: .meeting, scenesOn: true, startingSceneID: "deleted", followsMyShare: false, library: lib)
        XCTAssertEqual(gone.id, ShotBuiltIns.myStageID)
    }

    // Spec: studio-recording R115.2 (audit 5: the arranger copied the rule; the panel header named the saved scene)
    func testTheArrangerThePanelHeaderAndThePreviewsWordsNameTheSameStart() {
        for (scenesOn, follows) in [(true, false), (true, true), (false, false)] {
            let start = R.start(session: .meeting, scenesOn: scenesOn, startingSceneID: ShotBuiltIns.myStageID,
                                followsMyShare: follows, library: lib)
            // the arranger edits the design the start names (with no program up)
            let arranged = MeetingArrangeRules.editedScene(session: .meeting, liveShot: nil, startsOnID: start.id, library: lib)
            XCTAssertEqual(arranged?.id, start.id)
            // the panel header and the preview's words say its name
            XCTAssertEqual(RecordLiteRules.headerValue(scene: start.name), start.name)
            XCTAssertEqual(PreviewModeRules.summary(.recording, .init(camera: .live, sharing: false, screenReady: true),
                                                    startingSceneName: start.name), "The recording starts on \(start.name).")
        }
        // Scenes off: the panel does not name the saved scene, it says the recording follows sharing
        XCTAssertTrue(RecordLiteRules.summary(autoRecord: false, scene: "Share + camera", scenesOn: false)
            .contains(StudioSwitchRules.offCaption))
    }

    // MARK: 6. Meeting or Record?

    // Spec: studio-recording R115.5
    func testTheTabHoldsStillWhileASessionIsUp() {
        for tab in HomeTab.allCases {
            XCTAssertTrue(HomeTab.isPickable(tab, current: .meeting, sessionUp: false))
        }
        XCTAssertTrue(HomeTab.isPickable(.meeting, current: .meeting, sessionUp: true), "the current tab stays")
        XCTAssertFalse(HomeTab.isPickable(.record, current: .meeting, sessionUp: true), "a meeting cannot flip to Record")
        XCTAssertFalse(HomeTab.isPickable(.stage, current: .record, sessionUp: true))
        XCTAssertTrue(HomeTab.isPickable(.record, current: .record, sessionUp: true))
    }

    // Spec: studio-recording R115.5
    func testAStageOrRecordSessionIsAlreadyASessionForTheLock() {
        var p = SessionPhase()
        XCTAssertFalse(p.isSessionUp)
        p.apply(.recordStartRequested)
        XCTAssertTrue(p.isSessionUp, "a Record start locks the tab")
    }

    // MARK: 7. Where is the recording up to?

    private let phases: [RecordingPhase] = [.idle, .countdown, .recording, .paused, .saving]

    // Spec: studio-recording R115.3
    func testTheFlagsMakeOnePhase() {
        func p(_ r: Bool, _ pa: Bool, _ s: Bool, _ c: Bool) -> RecordingPhase { RecordingPhase(recording: r, paused: pa, saving: s, countdown: c) }
        XCTAssertEqual(p(false, false, false, false), .idle)
        XCTAssertEqual(p(true, false, false, false), .recording)
        XCTAssertEqual(p(true, true, false, false), .paused)
        XCTAssertEqual(p(false, false, false, true), .countdown)
        XCTAssertEqual(p(true, false, true, false), .saving, "saving wins while the take still reads as recording")
    }

    // Spec: studio-recording R115.3 (audit 7: during the 3-2-1 the menu bar offered "Start Recording")
    func testDuringTheCountdownNoSurfaceOffersToStartOrSaysNotRecording() {
        let phase = RecordingPhase.countdown
        let bar = MeetingBarModel.recordMenu(phase, ShortcutBindings(), .init()).filter { $0.kind != .separator }.map(\.title)
        var state = MenuBarState(); state.isLive = true; state.recording = phase
        let bindings = ShortcutBindings()
        let items = MenuBarModel.items(state: state, problems: [], lastSession: nil, shortcuts: bindings)
        let menuBar = items.filter { $0.action == .toggleRecording }.map(\.title)
        XCTAssertEqual(bar, ["Cancel Countdown"])
        XCTAssertEqual(menuBar, ["Cancel Countdown"], "the menu bar and the Bar's menu say the same")
        XCTAssertEqual(phase.toolbarCaption(clock: "0:00"), "Starting\u{2026}")
        XCTAssertEqual(phase.toolbarHelp, "Cancel the countdown")
        XCTAssertEqual(phase.primaryRow.title, "Cancel Countdown")
        XCTAssertEqual(MeetingBarModel.recordPill(phase, classSeconds: 0, recordingSeconds: 0).label, "Starting\u{2026}")
        XCTAssertNotEqual(phase.monitorStatus, "Not recording")
        XCTAssertNotEqual(phase.monitorHeader, "RECORDING NOW")
        XCTAssertNotEqual(phase.onAirRowText, "On air")
    }

    // Spec: studio-recording R115.3 (audit 7: while the file saved the panel said RECORDING NOW, Saving and Starts here)
    func testWhileTheFileSavesNothingSaysRecordingNowOrStartsHere() {
        let phase = RecordingPhase.saving
        XCTAssertEqual(phase.monitorHeader, "SAVING THE RECORDING")
        XCTAssertEqual(phase.monitorStatus, "Saving\u{2026}")
        XCTAssertEqual(phase.onAirRowText, "Ended here")
        XCTAssertEqual(phase.onAirSpoken, "the recording ended here")
        XCTAssertEqual(phase.toolbarCaption(clock: "1:00"), "Saving\u{2026}")
        XCTAssertEqual(phase.menuBarStatus(clock: "1:00"), "Saving recording\u{2026}")
        XCTAssertEqual(MeetingBarModel.recordPill(phase, classSeconds: 0, recordingSeconds: 0).label, "Saving\u{2026}")
        XCTAssertEqual(phase.menuChoices, [.saving])
        XCTAssertFalse(RecordingPhase.RecordMenuChoice.saving.isEnabled)
        XCTAssertFalse(phase.offersPause)
    }

    // Spec: studio-recording R115.3
    func testEveryPhaseHasWordsAndTheBarMenuFollowsTheRows() {
        for phase in phases {
            XCTAssertFalse(phase.monitorHeader.isEmpty)
            XCTAssertFalse(phase.onAirRowText.isEmpty)
            XCTAssertFalse(phase.monitorSpoken(clock: "1:02").isEmpty)
            let bar = MeetingBarModel.recordMenu(phase, ShortcutBindings(), .init()).filter { $0.kind != .separator }.map(\.title)
            XCTAssertEqual(bar, phase.menuChoices.map(\.title), "the Bar's menu offers exactly the phase's rows (\(phase))")
        }
        XCTAssertEqual(RecordingPhase.recording.onAirRowText, "On air")
        XCTAssertEqual(RecordingPhase.paused.onAirRowText, "Paused")
        XCTAssertEqual(RecordingPhase.idle.onAirRowText, "Starts here")
        XCTAssertEqual(RecordingPhase.idle.monitorHeader, "RECORDING STARTS ON")
        XCTAssertEqual(RecordingPhase.recording.monitorSpoken(clock: "1:02"), "Recording, 1:02")
        XCTAssertEqual(RecordingPhase.recording.menuBarStatus(clock: "1:02"), "\u{25CF} Recording 1:02")
        XCTAssertEqual(RecordingPhase.paused.menuBarStatus(clock: "1:02"), "\u{25CF} Recording 1:02 \u{00B7} Paused")
        XCTAssertNil(RecordingPhase.idle.menuBarStatus(clock: nil))
    }

    // Spec: studio-recording R115.3
    func testTheMenuBarAndTheBarAgreeInEveryPhase() {
        for phase in phases {
            var state = MenuBarState(); state.isLive = true; state.recording = phase
            let items = MenuBarModel.items(state: state, problems: [], lastSession: nil, shortcuts: ShortcutBindings())
            let barTitles = MeetingBarModel.recordMenu(phase, ShortcutBindings(), .init()).filter { $0.kind != .separator && $0.enabled }.map(\.title)
            let menuTitles = items.filter { $0.action == .toggleRecording || $0.action == .togglePause }.map(\.title)
            XCTAssertEqual(Set(menuTitles), Set(barTitles), "phase \(phase)")
        }
    }

    // MARK: 8. How is my camera drawn?

    private func box(_ role: ShotRole, _ r: UnitRect) -> ShotBox { ShotBox(role: role, rect: r) }
    private let full = UnitRect(x: 0, y: 0, w: 1, h: 1)
    private let corner = UnitRect(x: 0.7, y: 0.7, w: 0.25, h: 0.25)

    // Spec: studio-recording R115.6 (audit 8: Record's layout cards drew a plain camera while the recording drew the shape)
    func testARecordCameraOverTheScreenWearsTheShapeOnTheCardAsInTheRecording() {
        let design = ShotDesign(name: "Record", boxes: [box(.share, full), box(.mainCamera, corner)])
        XCTAssertEqual(ShotOutlineRules.cardShape(boxAt: 1, in: design, chosen: .circle), .circle)
        XCTAssertEqual(ShotOutlineRules.cardShape(boxAt: 1, in: design, chosen: .cutout), .cutout)
        XCTAssertEqual(ShotOutlineRules.cardShape(boxAt: 0, in: design, chosen: .circle), .rounded, "the screen stays plain")
        XCTAssertTrue(ShotOutlineRules.hasShapedCamera(in: design))
        // not over the screen (side by side): plain, and the shape row has nothing to say
        let side = ShotDesign(name: "Side", boxes: [box(.share, UnitRect(x: 0, y: 0, w: 0.5, h: 1)),
                                                    box(.mainCamera, UnitRect(x: 0.5, y: 0, w: 0.5, h: 1))])
        XCTAssertEqual(ShotOutlineRules.cardShape(boxAt: 1, in: side, chosen: .circle), .rounded)
        XCTAssertFalse(ShotOutlineRules.hasShapedCamera(in: side))
    }

    // Spec: studio-recording R115.6 (audit 8: Settings' Share + camera card drew a plain camera)
    func testShareAndCameraCardWearsTheShape() {
        let design = ShotBuiltIns.design(ShotBuiltIns.shareCameraID)!
        let at = design.boxes.firstIndex { $0.role == .sharer }!
        XCTAssertEqual(ShotOutlineRules.cardShape(boxAt: at, in: design, chosen: .circle), .circle)
        // a my-camera box over another still does (it always did)
        let mine = ShotDesign(name: "M", boxes: [box(.myScreen, full), box(.myCamera, corner)])
        XCTAssertEqual(ShotOutlineRules.cardShape(boxAt: 1, in: mine, chosen: .cutout), .cutout)
        // a scene with no camera over anything has no shape to wear
        XCTAssertFalse(ShotOutlineRules.hasShapedCamera(in: ShotBuiltIns.design(ShotBuiltIns.everyoneID)!))
    }

    // Spec: studio-recording R115.6
    func testChatAndReactionsBoxesDoNotCountAsBehind() {
        let design = ShotDesign(name: "C", boxes: [box(.chat, full), box(.myCamera, corner)])
        XCTAssertEqual(ShotOutlineRules.cardShape(boxAt: 1, in: design, chosen: .circle), .rounded)
    }

    // MARK: 8. Chat and reactions in Record mode

    // Spec: studio-recording R115.4
    func testRecordModeCountsNoChatOrReactionsForTheTiles() {
        var saved = OverlaySettings()
        saved.savedChatOn = true
        saved.reactionsChosen = true
        let record = RecordModeRules.overlays(saved, mode: .record)
        XCTAssertNil(record.effective(regions: OverlayRegions(chat: .zero)).chatLook)
        XCTAssertFalse(record.reactionsOn)
        let meeting = RecordModeRules.overlays(saved, mode: .meeting)
        XCTAssertNotNil(meeting.effective(regions: OverlayRegions(chat: .zero)).chatLook)
    }
}
