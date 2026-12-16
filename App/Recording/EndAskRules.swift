import Foundation

// EndAskRules: the one decision behind "every Stop and every End asks first" (owner, 2026-12-15: "globally, any time we
// try to end a session or a recording, that countdown-style confirmation should come").
//
// Every surface that can end something names itself with an `EndTrigger`; the coordinator's single entry point
// (`CoordinatorController.requestEnd`) takes that trigger and an `EndIntent`, asks `resolve` what the moment calls for
// (arm the countdown question, end at once because nothing is lost, or do nothing) and `placement` where the question is
// drawn. A new surface cannot skip the question: it has to add a trigger, and `rule(for:)` is an exhaustive switch.
//
// Foundation only (plus ExitAsk / EndConfirm / StageSessionRules / LiveExit, which are too), so the tests run it as it is.
// Spec: docs/specs/stage-mode.md S14.8, docs/specs/studio-recording.md R99.
enum EndIntent: Equatable {
    /// End Session, End meeting, Leave, End recording in Record mode, Stage's End session.
    case endSession
    /// Stop recording: the take only (a meeting's or Stage's keeps the session up; Record's ends it, as it always did).
    case stopRecording
    /// Quit the app. Asked only while something is live.
    case quit
    /// The Meeting window's close button: ONE card offering End (or Leave) with the countdown, Shrink to bar, or Keep.
    case closeWindow
}

/// Every place a Stop, End or quit can come from. The ones that ask are `.asks`; the few that cannot are `.exempt`, each
/// with the reason in words.
enum EndTrigger: CaseIterable, Equatable {
    // Surfaces a person presses or types on.
    case stageConsole       // the console's bottom bar, and a co-host's page (it presses the console's own actions)
    case menuBar            // the menu bar menu (End Session, Start/Stop Recording)
    case shortcut           // the global shortcuts (ShortcutRuntime)
    case controlBar         // the floating meeting bar: End, its REC pill, its menu
    case meetingToolbar     // the Meeting window's toolbar: End, REC
    case home               // Home's live row: End, Stop
    case recordBar          // Record mode's floating bar / pill: End recording
    case windowClose        // the Meeting window's close button and Command-W
    case appQuit            // Command-Q, the app menu, the Dock, the menu bar's Quit
    // Endings nobody pressed. They never reach `requestEnd`.
    case systemShutdown, recorderEndedItself, zoomEndedMeeting, cancelStart, debugTour

    enum Rule: Equatable {
        case asks
        case exempt(String)
    }

    /// The exhaustive table: no `default`, so a new case does not compile until someone decides.
    static func rule(for trigger: EndTrigger) -> Rule {
        switch trigger {
        case .stageConsole, .menuBar, .shortcut, .controlBar, .meetingToolbar, .home, .recordBar,
             .windowClose, .appQuit:
            return .asks
        case .systemShutdown:
            return .exempt("macOS is shutting down, restarting or logging out: it finishes cleanly and saves, and nobody is there to answer.")
        case .recorderEndedItself:
            return .exempt("The recorder ended the take itself (disk full, crash recovery): the file is kept, nothing was asked of anyone.")
        case .zoomEndedMeeting:
            return .exempt("Zoom or the host ended the meeting: it is already over, Greenroom only winds down.")
        case .cancelStart:
            return .exempt("Cancelling a start that is still building: no meeting or take exists yet, nothing is lost.")
        case .debugTour:
            return .exempt("Debug builds only (the UI tour); never ships.")
        }
    }

    var asks: Bool { Self.rule(for: self) == .asks }
}

enum EndAskRules {

    /// The facts at the moment of the press, as plain values.
    struct Facts: Equatable {
        /// Stage / Record, as opposed to a Zoom meeting.
        var recordMode = false
        var session: SessionMode = .meeting
        /// A Record-mode or Stage session's picture is up.
        var recordOnlyActive = false
        /// A meeting is joined or starting (`phase.isInMeeting`).
        var inMeeting = false
        var rolling = false
        var saving = false
        var takeBusy = false
        /// Host (End ends it for everyone) or participant (End leaves); `LiveExit.meetingKind`.
        var meetingKind: LiveExitState.Kind = .host
        /// Something is live and not already stopping (`hasLiveSession`).
        var liveSession = false
        var uploading = false
        /// The meeting window can be shrunk to the control bar.
        var canShrink = false
    }

    enum Resolution: Equatable {
        /// Arm the countdown question with these words.
        case ask(ExitAsk, EndConfirm.Words)
        /// Nothing is lost by ending now (a Record view with no take, a quit with nothing live): no question.
        case endNow
        /// Nothing to end, or it is busy: the press does nothing.
        case ignore
    }

    static func resolve(_ intent: EndIntent, _ f: Facts) -> Resolution {
        switch intent {
        case .quit:
            guard f.liveSession else { return .endNow }
            return .ask(.quit, quitWords(f))
        case .closeWindow:
            guard f.inMeeting, !f.recordMode else { return .ignore }
            return .ask(.closeWindow, EndConfirm.words(f.meetingKind == .participant ? .leave : .endForAll))
        case .endSession:
            if f.recordMode {
                // Stage: End session asks with or without a take. Record: only while a take rolls (S14.4).
                if f.recordOnlyActive, f.rolling || f.session == .stage {
                    if f.takeBusy { return .ignore }
                    return .ask(.stopTake, f.session == .stage ? StageSessionRules.endSessionWords(recording: f.rolling)
                                                       : EndConfirm.words(.endRecording))
                }
                return .endNow
            }
            guard f.inMeeting else { return .ignore }
            return .ask(.end, EndConfirm.words(f.meetingKind == .participant ? .leave : .endForAll))
        case .stopRecording:
            if f.recordMode {
                guard f.recordOnlyActive, f.rolling, !f.takeBusy else { return .ignore }
                if f.session == .stage {
                    return f.saving ? .ignore : .ask(.stopStageTake, StageSessionRules.stopRecordingWords())
                }
                return .ask(.stopTake, EndConfirm.words(.endRecording))
            }
            guard f.inMeeting, f.rolling, !f.saving else { return .ignore }
            return .ask(.stopRecording, meetingStopWords)
        }
    }

    /// The REC pill's question during a meeting.
    static let meetingStopWords = EndConfirm.Words(title: "Stop the recording?", detail: "Press Confirm to save it. Esc keeps recording.",
                                                   keep: "Keep recording", confirm: "Confirm")

    /// Quit's question, in the words of the quit prompt it replaces.
    static func quitWords(_ f: Facts) -> EndConfirm.Words {
        var state = LiveExitState()
        state.kind = f.recordMode ? .recordOnly : f.meetingKind
        state.isRecording = f.rolling
        let prompt = LiveExit.quitPrompt(state)
        let upload = f.uploading ? " A YouTube upload in progress is cancelled too." : ""
        return EndConfirm.Words(title: prompt?.title ?? "Quit Greenroom?",
                                detail: (prompt?.message ?? "") + upload + " Esc keeps going.",
                                keep: "Keep going",
                                confirm: shortConfirm(prompt?.choices.first))
    }

    private static func shortConfirm(_ choice: LiveExitChoice?) -> String { choice?.title ?? "Quit Greenroom" }

    /// The third answer on the card, beside Keep and the confirm: shrinking the window to the control bar.
    static func alternative(_ intent: EndIntent, _ f: Facts) -> String? {
        intent == .closeWindow && f.canShrink ? "Shrink to bar" : nil
    }

    // MARK: Where the question is drawn

    struct WindowFacts: Equatable { var isVisible: Bool; var isMiniaturized: Bool; var appHidden: Bool }

    /// The Stage console is only "up" when its page is the main window's AND that window is actually on screen.
    static func consoleVisible(onConsolePage: Bool, window: WindowFacts?) -> Bool {
        guard onConsolePage, let w = window else { return false }
        return w.isVisible && !w.isMiniaturized && !w.appHidden
    }


    enum Placement: Equatable {
        /// On the surface the person used (the console's bar, the control bar, the toolbar, Home, the Record bar).
        case inPlace
        /// A small glass question near the surface, or centred when none is up (`ExitAskPanel`).
        case floating
    }

    /// Surfaces that draw the question themselves, because they are what the person pressed.
    private static func triggerDrawsIt(_ t: EndTrigger) -> Bool {
        switch t {
        case .controlBar, .meetingToolbar, .home, .recordBar: return true
        case .stageConsole, .menuBar, .shortcut, .appQuit, .windowClose,
             .systemShutdown, .recorderEndedItself, .zoomEndedMeeting, .cancelStart, .debugTour: return false
        }
    }

    /// The quit and close-window questions have no in-place home (no surface draws them); the others draw where the press was, or
    /// wherever the session's own surface is up (`surfaceVisible`), and float otherwise (a shortcut or the menu bar with
    /// nothing of Greenroom's showing, a co-host's tap while the console is on another page: the console's actions
    /// carry `.stageConsole`, which does not assume the console is up).
    static func placement(ask: ExitAsk, trigger: EndTrigger, surfaceVisible: Bool) -> Placement {
        if ask == .quit || ask == .closeWindow { return .floating }
        if triggerDrawsIt(trigger) { return .inPlace }
        return surfaceVisible ? .inPlace : .floating
    }
}
