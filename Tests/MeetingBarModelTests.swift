import XCTest
import Carbon.HIToolbox
import AppKit

final class MeetingBarModelTests: XCTestCase {
    private typealias M = MeetingBarModel
    private let none = ShortcutBindings()

    private func titles(_ e: [MenuEntry]) -> [String] { e.flatMap { $0.kind == .separator ? [] : [$0.title] } }

    // The REC pill: one timer

    // Owner, 2026-11-29: the number beside REC must match the file. It showed the meeting's time,
    // which runs ahead of the recording by however late Record was pressed (and, with auto-record,
    // by the join and the countdown). The meeting time moves to the hover help.
    func testRecordingPillShowsTheRecordingLengthAndHoversTheMeetingTime() {
        let p = M.recordPill(.recording, classSeconds: 98, recordingSeconds: 89)
        XCTAssertEqual(p.label, "REC")
        XCTAssertEqual(p.time, "1:29")
        XCTAssertEqual(p.help, "Recording 1:29 \u{00B7} meeting 1:38")
        XCTAssertTrue(p.showsDot && p.dotIsLive && p.hasMenu)
    }

    func testPausedPillStopsPulsingAndHoldsTheRecordingLength() {
        let p = M.recordPill(.paused, classSeconds: 98, recordingSeconds: 89)
        XCTAssertEqual(p.label, "Paused")
        XCTAssertEqual(p.time, "1:29")
        XCTAssertTrue(p.showsDot)
        XCTAssertFalse(p.dotIsLive)
        XCTAssertTrue(p.help.contains("1:29") && p.help.contains("1:38"))
    }

    func testIdlePillIsAOneClickRecordButton() {
        let p = M.recordPill(.idle, classSeconds: 98, recordingSeconds: 0)
        XCTAssertEqual(p.label, "Record")
        XCTAssertEqual(p.spoken, "Start recording")
        XCTAssertNil(p.time)
        XCTAssertTrue(p.isButton)
        XCTAssertTrue(p.showsDot)
        XCTAssertFalse(p.dotIsLive)
        XCTAssertFalse(p.hasMenu)
        XCTAssertFalse(p.label.contains("Not recording"))
        for phase in [RecordingPhase.recording, .paused, .countdown, .saving] {
            XCTAssertFalse(M.recordPill(phase, classSeconds: 1, recordingSeconds: 1).isButton)
        }
    }

    func testSavingPillHasNoMenu() {
        XCTAssertFalse(M.recordPill(.saving, classSeconds: 5, recordingSeconds: 5).hasMenu)
    }

    func testClockText() {
        XCTAssertEqual(M.clock(0), "0:00")
        XCTAssertEqual(M.clock(89), "1:29")
        XCTAssertEqual(M.clock(3599), "59:59")
        XCTAssertEqual(M.clock(3661), "1:01:01")
        XCTAssertEqual(M.clock(-5), "0:00")
    }

    func testPhaseFromFlags() {
        func p(_ r: Bool, _ pa: Bool, _ s: Bool, _ c: Bool) -> RecordingPhase {
            RecordingPhase(recording: r, paused: pa, saving: s, countdown: c)
        }
        XCTAssertEqual(p(false, false, false, false), .idle)
        XCTAssertEqual(p(true, false, false, false), .recording)
        XCTAssertEqual(p(true, true, false, false), .paused)
        XCTAssertEqual(p(false, false, false, true), .countdown)
        XCTAssertEqual(p(true, false, true, false), .saving)
    }

    // The REC menu, per state

    func testRecordMenuPerState() {
        XCTAssertEqual(titles(M.recordMenu(.idle, none, .init())), ["Start Recording"])
        XCTAssertEqual(titles(M.recordMenu(.recording, none, .init())), ["Pause Recording", "Stop Recording"])
        XCTAssertEqual(titles(M.recordMenu(.paused, none, .init())), ["Resume Recording", "Stop Recording"])
        XCTAssertEqual(titles(M.recordMenu(.countdown, none, .init())), ["Cancel Countdown"])
        let saving = M.recordMenu(.saving, none, .init())
        XCTAssertEqual(titles(saving), ["Saving\u{2026}"])
        XCTAssertFalse(saving[0].enabled)
    }

    func testRecordMenuItemsRunTheirActions() {
        var log: [String] = []
        var a = M.RecordActions()
        a.start = { log.append("start") }
        a.stop = { log.append("stop") }
        a.togglePause = { log.append("pause") }
        M.recordMenu(.recording, none, a).forEach { $0.action?() }
        M.recordMenu(.idle, none, a).forEach { $0.action?() }
        XCTAssertEqual(log, ["pause", "stop", "start"])
    }

    func testRecordMenuCarriesTheCustomisedShortcut() {
        var b = ShortcutBindings()
        let combo = KeyCombo(keyCode: UInt32(kVK_ANSI_K), modifiers: KeyCombo.control | KeyCombo.shift)
        b.set(combo, for: .action(.toggleRecording))
        let menu = M.recordMenu(.recording, b, .init())
        XCTAssertEqual(menu.entry(titled: "Stop Recording")?.shortcut, combo)
        XCTAssertEqual(menu.entry(titled: "Pause Recording")?.shortcut,
                       ShortcutAction.togglePause.defaultCombo)
    }

    // Notes, Views and Collapse: icons where the ellipsis menu was

    func testNotesIconIsLitWhileTheNotesBarIsOpen() {
        let closed = M.notesCell(open: false, none), open = M.notesCell(open: true, none)
        XCTAssertEqual(closed.symbol, "note.text")
        XCTAssertFalse(closed.on)
        XCTAssertTrue(closed.help.hasPrefix("Show your feedback bar"))
        XCTAssertTrue(open.on)
        XCTAssertEqual(open.help, "Hide your feedback bar")
        XCTAssertEqual(open.spoken, "Hide feedback")
    }

    func testIconCellsHelpNameTheBoundKey() {
        var b = ShortcutBindings()
        b.set(KeyCombo.controlOptionCommand(kVK_ANSI_M), for: .action(.toggleMeetingBar))
        XCTAssertEqual(M.collapseCell(b).help, "Collapse the bar to a small round button (\u{2303}\u{2325}\u{2318}M)")
        XCTAssertEqual(M.collapseCell(none).spoken, "Collapse to the small button")
        XCTAssertNotEqual(M.collapseCell(none).symbol, "arrow.up.left.and.arrow.down.right")
        XCTAssertTrue(M.viewsCell(none).help.hasPrefix("Meeting views"))
    }

    func testTheCameraCellNamesTheState() {
        for state in CameraState.allCases {
            let cell = M.cameraStateCell(state)
            XCTAssertTrue(cell.spoken.contains(state.name))
            XCTAssertTrue(cell.help.contains(state.name))
            // Never the eye: that is "Show on my share".
            XCTAssertFalse(cell.symbol.hasPrefix("eye"))
        }
    }

    // R6, R17 (owner, 2026-11-25): one camera button. A click toggles Everyone and me <-> Off and
    // brings back the last "on" state; the arrow opens the four states. Meeting only, never the saved default.
    func testTheCameraButtonClickTogglesOnAndOffAndKeepsTheLastOnState() {
        XCTAssertEqual(M.cameraClickTarget(current: .everyoneAndMe, lastOn: .everyoneAndMe, noCameraAllowed: true), .off)
        XCTAssertEqual(M.cameraClickTarget(current: .off, lastOn: .everyoneAndMe, noCameraAllowed: true), .everyoneAndMe)
        XCTAssertEqual(M.cameraClickTarget(current: .off, lastOn: .onlyEveryone, noCameraAllowed: true), .onlyEveryone,
                       "Only everyone comes back as Only everyone")
        XCTAssertEqual(M.cameraClickTarget(current: .onlyMe, lastOn: .onlyMe, noCameraAllowed: true), .off)
        // Nothing shared: Off would leave an empty picture, so a click does not turn it off.
        XCTAssertEqual(M.cameraClickTarget(current: .everyoneAndMe, lastOn: .everyoneAndMe, noCameraAllowed: false), .everyoneAndMe)
    }

    func testTheCameraButtonShowsTheStateWithItsNameInTheTooltipAndSpokenLabel() {
        for state in CameraState.allCases {
            let cell = M.cameraStateCell(state)
            XCTAssertEqual(cell.symbol, VisibilitySymbol.camera(state).name)
            XCTAssertEqual(cell.symbolBadge, VisibilitySymbol.camera(state).badge)
            XCTAssertTrue(cell.help.contains(state.name), cell.help)
            XCTAssertTrue(cell.spoken.contains(state.name), cell.spoken)
            XCTAssertTrue(cell.help.contains("Click"), "the click's job is said: \(cell.help)")
        }
        XCTAssertEqual(M.cameraStateCell(.off).symbol, "video.slash")
        XCTAssertEqual(M.cameraStateCell(.everyoneAndMe).symbol, "video.fill")
    }

    func testSelfViewStartsHiddenAlone() {
        typealias V = SelfViewVisibility
        XCTAssertFalse(V.joinsTogetherHide(.selfView))
        XCTAssertTrue(V.joinsTogetherHide(.activeSpeaker))
        XCTAssertTrue(V.hidden(startsHidden: true, hiddenTogether: false))
        XCTAssertFalse(V.hidden(startsHidden: false, hiddenTogether: false))
        XCTAssertTrue(V.hidden(startsHidden: false, hiddenTogether: true))   // all hidden together
    }

    func testViewsSlotFollowsTheMeetingButton() {
        typealias L = MeetingBarLayout
        XCTAssertEqual(L.cells(videoButtons: true).count - L.cells(videoButtons: false).count, 2)
    }

    // Hover help uses the person's shortcuts

    func testHelpNamesTheBoundKeyNeverAHardcodedOne() {
        XCTAssertEqual(M.help("Mute", .toggleMic, none), "Mute")  // unbound by default
        var b = ShortcutBindings()
        b.set(KeyCombo.controlOptionCommand(kVK_ANSI_M), for: .action(.toggleMic))
        XCTAssertEqual(M.help("Mute", .toggleMic, b), "Mute (\u{2303}\u{2325}\u{2318}M)")
        b.set(KeyCombo(keyCode: UInt32(kVK_ANSI_J), modifiers: KeyCombo.command | KeyCombo.shift), for: .action(.toggleMic))
        XCTAssertEqual(M.help("Mute", .toggleMic, b), "Mute (\u{21E7}\u{2318}J)")
        XCTAssertEqual(M.help("End", .endSession, none), "End (\u{2303}\u{2325}\u{2318}E)")
        XCTAssertEqual(M.help("People", nil, none), "People")
    }

    // Width

    func testWidthIsTheSumOfTheCells() {
        typealias L = MeetingBarLayout
        for video in [true, false] {
            let cells = L.cells(videoButtons: video)
            XCTAssertEqual(L.width(videoButtons: video),
                           L.leadingPad + L.trailingPad + cells.reduce(0, +) + L.spacing * CGFloat(cells.count - 1))
        }
        XCTAssertEqual(L.width(videoButtons: true) - L.width(videoButtons: false),
                       L.meeting + L.icon + 2 * L.spacing)  // Meeting, and the Views icon beside it
        // One camera button (mic + camera + a small arrow) brought the bar back under 720: it was 739 with two cells.
        // Studio recording R14.6: the recording panel adds nothing to the bar (its item is in the Share menu).
        XCTAssertLessThan(L.width(videoButtons: true), 720)
    }

    // Spec: studio-recording R92.1
    func testWithoutDrawTheBarIsOneCellNarrowerEverywhere() {
        typealias L = MeetingBarLayout
        for video in [true, false] {
            XCTAssertEqual(L.cells(videoButtons: video, showsDraw: false).count, L.cells(videoButtons: video).count - 1)
            XCTAssertEqual(L.width(videoButtons: video) - L.width(videoButtons: video, showsDraw: false),
                           L.draw + L.spacing)
            let cells = L.cells(videoButtons: video, showsDraw: false)
            let i = cells.firstIndex(of: L.recCell)! + 2
            XCTAssertEqual(cells[i], L.present)
            XCTAssertEqual(cells[i + 1], L.icon, "Notes follows Share directly")
            XCTAssertEqual(L.width(videoButtons: video, showsDraw: false),
                           L.leadingPad + L.trailingPad + cells.reduce(0, +) + L.spacing * CGFloat(cells.count - 1))
        }
        XCTAssertEqual(L.cells(videoButtons: true, showsDraw: true), L.cells(videoButtons: true))
    }

    // Spec: studio-recording R92.1
    func testRecordOnlyBarShrinksWithoutDrawAndKeepsRoomForTheArmedStrip() {
        typealias L = MeetingBarLayout
        XCTAssertEqual(L.recordOnlyWidth(showsDraw: true), L.recordOnlyWidth)
        XCTAssertEqual(L.recordOnlyWidth(showsDraw: true) - L.recordOnlyWidth(showsDraw: false), L.draw + L.spacing)
        // Stage's pill carries the Console button (stage-mode S10.7): one more cell, only there.
        XCTAssertEqual(L.recordOnlyWidth(showsDraw: true, showsConsole: true) - L.recordOnlyWidth(showsDraw: true), L.console + L.spacing)
        XCTAssertEqual(L.recordOnlyWidth(showsDraw: false, armed: true), L.recordOnlyWidth(showsDraw: true),
                       "the armed question keeps the full width")
        // Plain Record's Me cell: one more cell, only with a camera on; armed keeps its room too.
        XCTAssertEqual(L.recordOnlyWidth(showsDraw: true) - L.recordOnlyWidth(showsDraw: true, showsMe: false), L.me + L.spacing)
        XCTAssertEqual(L.recordOnlyWidth(showsDraw: false, armed: true, showsMe: false), L.recordOnlyWidth)
    }

    func testTheBarHasOneCameraCellAfterTheMic() {
        typealias L = MeetingBarLayout
        let cells = L.cells(videoButtons: false)
        XCTAssertEqual(cells.filter { $0 == L.camera }.count, 1)
        let i = cells.firstIndex(of: L.camera)!
        XCTAssertEqual(cells[i - 1], L.icon, "the mic is just before it")
        XCTAssertEqual(cells[i + 1], L.divider, "no second camera cell after it")
    }

    func testShareCellSitsBesideDrawAndCountsInBothBars() {
        typealias L = MeetingBarLayout
        let cells = L.cells(videoButtons: false)
        XCTAssertEqual(L.present, L.icon)
        XCTAssertEqual(L.draw, L.icon)
        let i = cells.firstIndex(of: L.recCell)! + 2
        XCTAssertEqual(cells[i], L.present)
        XCTAssertEqual(cells[i + 1], L.draw)
        XCTAssertGreaterThan(L.recordOnlyWidth, L.recordOnlyPill + L.pause + L.draw + L.notes + L.present)
    }

    // Armed, Record's fixed-size bar becomes: question, Keep recording, End recording. Measured at
    // the real fonts: it must fit the panel (which cannot grow), title shrink-to-fit not counted on.
    func testRecordBarArmedStripFitsItsPanel() {
        let w = EndConfirm.words(.endRecording)
        func width(_ t: String, _ weight: NSFont.Weight, _ size: CGFloat) -> CGFloat {
            ceil((t as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: weight)]).width)
        }
        let need = 12 + width(w.title, .semibold, 13) + 8
            + (width(w.keep, .medium, 12) + 24) + MeetingToolbarLayout.endArmedGap
            + (width(w.confirm, .semibold, 12) + 24) + MeetingBarLayout.trailingPad
        XCTAssertLessThanOrEqual(need, MeetingBarLayout.recordOnlyWidth,
                                 "armed strip needs \(need)pt, panel is \(MeetingBarLayout.recordOnlyWidth)pt")
    }

    func testRecordCellIsOneWidthInEveryState() {
        XCTAssertEqual(MeetingBarLayout.recCell, MeetingBarLayout.recPill + MeetingBarLayout.pause)
    }

    // End says what it does

    func testEndPromptUsesTheCloseWindowWords() {
        var s = LiveExitState(); s.kind = .host; s.isRecording = true
        let host = LiveExit.endPrompt(s)
        XCTAssertEqual(host?.choices, [.endMeetingForAll, .cancel])
        XCTAssertTrue(host?.message.contains("Recording will stop") ?? false)
        s.kind = .participant
        XCTAssertEqual(LiveExit.endPrompt(s)?.choices, [.leaveMeeting, .cancel])
        s.kind = .recordOnly
        XCTAssertNil(LiveExit.endPrompt(s))
        XCTAssertNil(LiveExit.endPrompt(LiveExitState()))
    }

    // MARK: R97.4 the puck's recording rows

    // Spec: studio-recording R97.4
    func testPuckOffersNoRecordingRowsWhenNothingIsRecording() {
        let rows = MeetingBarModel.puckRecordingRows(.idle, togglePause: {}, stop: {})
        XCTAssertTrue(rows.isEmpty, "Stop Recording greyed out with nothing recording is an item that cannot apply")
    }

    // Spec: studio-recording R97.4, R115.3
    func testPuckOffersPauseAndStopWhileRecording() {
        let rolling = MeetingBarModel.puckRecordingRows(.recording, togglePause: {}, stop: {})
        XCTAssertEqual(rolling.map(\.title), ["Pause Recording", "Stop Recording"])
        let paused = MeetingBarModel.puckRecordingRows(.paused, togglePause: {}, stop: {})
        XCTAssertEqual(paused.map(\.title), ["Resume Recording", "Stop Recording"])
        let saving = MeetingBarModel.puckRecordingRows(.saving, togglePause: {}, stop: {})
        XCTAssertTrue(saving.allSatisfy { !$0.enabled })
        // R115.3: the countdown can be cancelled from the puck, as from the bar's menu.
        XCTAssertEqual(MeetingBarModel.puckRecordingRows(.countdown, togglePause: {}, stop: {}).map(\.title), ["Cancel Countdown"])
    }
}
