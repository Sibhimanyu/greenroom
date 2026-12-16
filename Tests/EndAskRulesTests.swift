import XCTest

// Every Stop and End asks (owner, 2026-12-15). The surface table, the per-intent decisions and a source guard so a new
// surface cannot end a recording or session around the one entry point.
final class EndAskRulesTests: XCTestCase {

    // MARK: The surface table

    func testEveryTriggerHasADecisionAndTheExemptOnesSayWhy() {
        let exempt = EndTrigger.allCases.filter { !$0.asks }
        XCTAssertEqual(Set(exempt), [.systemShutdown, .recorderEndedItself, .zoomEndedMeeting, .cancelStart, .debugTour])
        for trigger in exempt {
            if case .exempt(let why) = EndTrigger.rule(for: trigger) { XCTAssertFalse(why.isEmpty, "\(trigger)") }
        }
    }

    func testEverySurfaceAsks() {
        let surfaces: [EndTrigger] = [.stageConsole, .menuBar, .shortcut, .controlBar, .meetingToolbar, .home,
                                      .recordBar, .windowClose, .appQuit]
        for s in surfaces { XCTAssertTrue(s.asks, "\(s)") }
        XCTAssertEqual(EndTrigger.allCases.filter(\.asks).count, surfaces.count)
    }

    // MARK: Decisions

    private func facts(_ edit: (inout EndAskRules.Facts) -> Void) -> EndAskRules.Facts {
        var f = EndAskRules.Facts(); edit(&f); return f
    }

    private func askKind(_ r: EndAskRules.Resolution) -> ExitAsk? { if case .ask(let a, _) = r { return a }; return nil }

    func testMeetingEndAsksWithHostOrLeaveWords() {
        let host = EndAskRules.resolve(.endSession, facts { $0.inMeeting = true })
        XCTAssertEqual(askKind(host), .end)
        if case .ask(_, let w) = host { XCTAssertEqual(w, EndConfirm.words(.endForAll)) }
        let guest = EndAskRules.resolve(.endSession, facts { $0.inMeeting = true; $0.meetingKind = .participant })
        if case .ask(_, let w) = guest { XCTAssertEqual(w, EndConfirm.words(.leave)) }
        XCTAssertEqual(EndAskRules.resolve(.endSession, facts { _ in }), .ignore)
    }

    func testMeetingStopAsksOnlyWhileATakeRolls() {
        XCTAssertEqual(askKind(EndAskRules.resolve(.stopRecording, facts { $0.inMeeting = true; $0.rolling = true })), .stopRecording)
        XCTAssertEqual(EndAskRules.resolve(.stopRecording, facts { $0.inMeeting = true }), .ignore)
        XCTAssertEqual(EndAskRules.resolve(.stopRecording, facts { $0.inMeeting = true; $0.rolling = true; $0.saving = true }), .ignore)
    }

    func testRecordModeStopAsksWhileRolling() {
        let rolling = facts { $0.recordMode = true; $0.recordOnlyActive = true; $0.rolling = true }
        XCTAssertEqual(askKind(EndAskRules.resolve(.stopRecording, rolling)), .stopTake)
        XCTAssertEqual(askKind(EndAskRules.resolve(.endSession, rolling)), .stopTake)
        // Nothing rolls and nothing is lost: the picture is put away without a question.
        XCTAssertEqual(EndAskRules.resolve(.endSession, facts { $0.recordMode = true; $0.recordOnlyActive = true }), .endNow)
        XCTAssertEqual(EndAskRules.resolve(.endSession, facts { $0.recordMode = true }), .endNow)
        XCTAssertEqual(EndAskRules.resolve(.endSession, facts { $0.recordMode = true; $0.recordOnlyActive = true; $0.rolling = true; $0.takeBusy = true }), .ignore)
    }

    func testStageEndAsksWithOrWithoutATakeAndStopKeepsTheSession() {
        let up = facts { $0.recordMode = true; $0.session = .stage; $0.recordOnlyActive = true }
        XCTAssertEqual(askKind(EndAskRules.resolve(.endSession, up)), .stopTake)
        var rolling = up; rolling.rolling = true
        XCTAssertEqual(askKind(EndAskRules.resolve(.stopRecording, rolling)), .stopStageTake)
        XCTAssertEqual(EndAskRules.resolve(.stopRecording, up), .ignore)
        if case .ask(_, let w) = EndAskRules.resolve(.endSession, rolling) { XCTAssertEqual(w, StageSessionRules.endSessionWords(recording: true)) }
    }

    func testQuitAsksOnlyWhileSomethingIsLive() {
        XCTAssertEqual(EndAskRules.resolve(.quit, facts { _ in }), .endNow)
        let live = EndAskRules.resolve(.quit, facts { $0.liveSession = true; $0.rolling = true })
        XCTAssertEqual(askKind(live), .quit)
        if case .ask(_, let w) = live {
            XCTAssertEqual(w.title, "Quit Greenroom and end the meeting?")
            XCTAssertEqual(w.confirm, LiveExitChoice.endMeetingAndQuit.title)
        }
        let record = EndAskRules.resolve(.quit, facts { $0.liveSession = true; $0.recordMode = true; $0.rolling = true })
        if case .ask(_, let w) = record { XCTAssertEqual(w.confirm, LiveExitChoice.stopRecordingAndQuit.title) }
    }

    // MARK: Where it is drawn

    func testPlacement() {
        XCTAssertEqual(EndAskRules.placement(ask: .quit, trigger: .appQuit, surfaceVisible: true), .floating)
        XCTAssertEqual(EndAskRules.placement(ask: .end, trigger: .controlBar, surfaceVisible: false), .inPlace)
        XCTAssertEqual(EndAskRules.placement(ask: .end, trigger: .shortcut, surfaceVisible: true), .inPlace)
        XCTAssertEqual(EndAskRules.placement(ask: .end, trigger: .shortcut, surfaceVisible: false), .floating)
        XCTAssertEqual(EndAskRules.placement(ask: .stopStageTake, trigger: .stageConsole, surfaceVisible: false), .floating)
    }

    func testCloseWindowIsOneCardWithShrink() {
        let f = facts { $0.inMeeting = true; $0.canShrink = true }
        XCTAssertEqual(askKind(EndAskRules.resolve(.closeWindow, f)), .closeWindow)
        XCTAssertEqual(EndAskRules.alternative(.closeWindow, f), "Shrink to bar")
        XCTAssertNil(EndAskRules.alternative(.closeWindow, facts { $0.inMeeting = true }))
        XCTAssertNil(EndAskRules.alternative(.endSession, f))
        XCTAssertEqual(EndAskRules.placement(ask: .closeWindow, trigger: .windowClose, surfaceVisible: true), .floating)
        XCTAssertEqual(EndAskRules.resolve(.closeWindow, facts { _ in }), .ignore)
    }

    func testConsoleCountsAsVisibleOnlyWhenItsWindowIsOnScreen() {
        let shown = EndAskRules.WindowFacts(isVisible: true, isMiniaturized: false, appHidden: false)
        XCTAssertTrue(EndAskRules.consoleVisible(onConsolePage: true, window: shown))
        XCTAssertFalse(EndAskRules.consoleVisible(onConsolePage: false, window: shown))
        XCTAssertFalse(EndAskRules.consoleVisible(onConsolePage: true, window: nil))
        XCTAssertFalse(EndAskRules.consoleVisible(onConsolePage: true, window: .init(isVisible: false, isMiniaturized: false, appHidden: false)))
        XCTAssertFalse(EndAskRules.consoleVisible(onConsolePage: true, window: .init(isVisible: true, isMiniaturized: true, appHidden: false)))
        XCTAssertFalse(EndAskRules.consoleVisible(onConsolePage: true, window: .init(isVisible: true, isMiniaturized: false, appHidden: true)))
    }

    // MARK: No path around the entry point

    /// The old per-surface entry points are gone, and the calls that actually end a session or a take appear only in the
    /// files that own the teardown: a surface that ends something by calling them directly fails here.
    func testNoSurfaceEndsAroundRequestEnd() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("App")
        let files = FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        try XCTSkipIf(files.isEmpty, "App sources are not next to the tests")
        let owners: Set<String> = ["CoordinatorController.swift", "RecordSession.swift", "MeetingStart.swift", "DebugTour.swift"]
        let guarded = ["stopRecordingSession()", "recordSession.endTake()", "recordSession.stopSession()", ".stopTake(.meetingButton)",
                       "confirmAndStop(", "confirmStopTake(", "confirmStopRecording(", "confirmStopStageRecording("]
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for call in guarded where text.contains(call) && !text.split(separator: "\n").allSatisfy({ !$0.contains(call) || $0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }) {
                XCTAssertTrue(owners.contains(file.lastPathComponent) && !call.hasPrefix("confirm"),
                              "\(file.lastPathComponent) calls \(call) around CoordinatorController.requestEnd")
            }
        }
    }

    // MARK: One confirm view

    /// Every end / stop / quit / close ask is drawn by EndConfirmStrip.swift (the draining countdown fill). No other UI file may build its own keep / confirm button or draw the fill.
    func testEveryAskIsDrawnByTheOneCountdownView() throws {
        let ui = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("App/UI")
        let files = FileManager.default.enumerator(at: ui, includingPropertiesForKeys: nil)?
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" && $0.lastPathComponent != "EndConfirmStrip.swift" } ?? []
        try XCTSkipIf(files.isEmpty, "App sources are not next to the tests")
        let ownButtons = ["Button(ask.confirm", "Button(ask.keep", "Button(confirm", "Button(keep", "Button(coordinator.exitAskConfirm",
                          "Button(coordinator.exitAskKeep", "Button(state.endConfirmLabel", "Button(state.endKeepLabel"]
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            let code = text.split(separator: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
            XCTAssertFalse(code.contains("EndCountdownFill("), "\(file.lastPathComponent) draws the fill itself; use EndConfirmStrip / EndConfirmButtons")
            for b in ownButtons { XCTAssertFalse(code.contains(b), "\(file.lastPathComponent) builds its own ask button (\(b)); use EndConfirmStrip") }
        }
    }
}
