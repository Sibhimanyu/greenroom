//
//  LiveExitRules.swift
//  Greenroom
//
//  The pure decisions behind "never leave a live class with no way back":
//  what closing the meeting window and quitting the app offer while a session
//  is live, and where a Dock click, "Show Greenroom" or the menu bar's live
//  header takes you. Foundation only, so the test target compiles this file as
//  it is. The coordinator and the app delegate draw the prompts and act.
//
//  Zoom's own behaviour is the model: closing the meeting window asks
//  "End Meeting for All" / "Leave Meeting" before anything ends, and the
//  default answer is the one that loses nothing.
//
import Foundation

/// What is running, as plain values.
struct LiveExitState: Equatable {
    enum Kind: Equatable {
        /// Nothing live: closing and quitting need no question.
        case idle
        /// A meeting Greenroom created, or one started (or now held) as host: End ends it for everyone.
        case host
        /// A meeting where End only leaves (host was given away, or never held).
        case participant
        /// The Record view: no meeting, a camera and perhaps a tape.
        case recordOnly
    }
    var kind: Kind = .idle
    var isRecording = false
    /// The meeting window can be shrunk to the control bar (a custom-UI meeting
    /// with its window open).
    var canShrink = false

    var isLive: Bool { kind != .idle }
}

/// One button in a close or quit prompt.
enum LiveExitChoice: Equatable {
    case endMeetingForAll, leaveMeeting, shrinkToControlBar
    case endMeetingAndQuit, leaveAndQuit, stopRecordingAndQuit, quit
    case cancel

    var title: String {
        switch self {
        case .endMeetingForAll: return "End Meeting for All"
        case .leaveMeeting: return "Leave Meeting"
        case .shrinkToControlBar: return "Shrink to Control Bar"
        case .endMeetingAndQuit: return "End Meeting & Quit"
        case .leaveAndQuit: return "Leave & Quit"
        case .stopRecordingAndQuit: return "Stop Recording & Quit"
        case .quit: return "Quit Greenroom"
        case .cancel: return "Cancel"
        }
    }

    /// Ends something for somebody else (or stops a tape): drawn destructive.
    var isDestructive: Bool {
        switch self {
        case .endMeetingForAll, .leaveMeeting, .endMeetingAndQuit, .leaveAndQuit, .stopRecordingAndQuit: return true
        case .shrinkToControlBar, .quit, .cancel: return false
        }
    }
}

struct LiveExitPrompt: Equatable {
    var title: String
    var message: String
    /// In button order, first to last. Cancel is always last and is the default
    /// (Return and Escape): a teacher who hit the key by accident is the person
    /// about to hit Return by reflex, and that answer must lose nothing.
    var choices: [LiveExitChoice]
}

enum LiveExit {

    /// Host or participant for the End / Leave words, matching what End will do. A meeting Greenroom
    /// created is ended for everyone (also over REST); any other is ended for everyone exactly when the
    /// SDK's leave would (`ZoomMeetingSDKClient.endsForAll`: started as host - Scheduled, your personal
    /// room - or host right now). Owner, 2026-11-27: a personal room said "Leave" and ended for all.
    /// A meeting joined by link (`joinedByLink`, studio-recording R17.4) is always a participant's Leave.
    static func meetingKind(createdHere: Bool, endsForAll: Bool, joinedByLink: Bool = false) -> LiveExitState.Kind {
        if joinedByLink { return .participant }
        return createdHere || endsForAll ? .host : .participant
    }


    /// Whether Greenroom started this meeting: the one fact End, the End/Leave prompts and the quit prompt all read
    /// (R101.1). A meeting it created is known by its number; while a Start is still creating one the number is not
    /// there yet, so the mode the Start began with answers (a snapshot taken at Start, not the Home Mode switch, which
    /// can move mid-meeting). Once the Start has finished, only a meeting actually created counts.
    static func createdHere(meetingCreated: Bool, startedInCreateMode: Bool, startInFlight: Bool) -> Bool {
        meetingCreated || (startInFlight && startedInCreateMode)
    }

    // MARK: Quit

    /// What quitting does about the recording file (R101.2): one "is a file still closing" fact for both modes.
    enum QuitTakeStep: Equatable {
        case nothing
        /// A take is rolling or paused: stop it, then the file closes.
        case stopNow
        /// The take was stopped and its file is still closing (End Session, or Record mode's stop): wait for it.
        case waitForFile
    }

    static func quitTakeStep(isRecording: Bool, fileClosing: Bool) -> QuitTakeStep {
        if isRecording { return .stopNow }
        return fileClosing ? .waitForFile : .nothing
    }

    /// What the meeting ending (the SDK's isJoined dropping) means (R101.3). Quit's own leave drops it too, and that
    /// is quit's teardown, not Zoom ending the meeting: it must not start a second one.
    enum MeetingOver: Equatable {
        /// A stop is already running: nothing to add.
        case ignore
        /// Quitting: `windDownForQuit` is the one teardown.
        case quitOwnsTeardown
        /// The Start is still running and reports it itself.
        case startReportsIt
        /// Zoom ended a live meeting: wind the session down.
        case endSession
        /// No meeting was live: only the chat closed.
        case chatClosed

        var logLine: String? {
            switch self {
            case .quitOwnsTeardown: return "Quitting \u{2014} leaving the meeting."
            case .endSession: return "Meeting over \u{2014} ending the session."
            case .chatClosed: return "Meeting over \u{2014} chat window closed."
            case .ignore, .startReportsIt: return nil
            }
        }
    }

    static func meetingOver(quitting: Bool, stopping: Bool, startInFlight: Bool, inMeeting: Bool) -> MeetingOver {
        if stopping { return .ignore }
        if quitting { return .quitOwnsTeardown }
        if startInFlight { return .startReportsIt }
        return inMeeting ? .endSession : .chatClosed
    }

    private static let recordingNote = "Recording will stop and be saved."

    /// The sheet shown when the meeting window's close button (or Command-W) is
    /// used. Nil when nothing is live: the window just closes.
    static func closePrompt(_ s: LiveExitState) -> LiveExitPrompt? {
        guard s.isLive else { return nil }
        switch s.kind {
        case .host:
            return LiveExitPrompt(
                title: "End the meeting for everyone?",
                message: join("Closing the window does not end the meeting. Shrink it to the control bar to keep going, or end it for all.",
                              s.isRecording ? recordingNote : nil),
                choices: withShrink([.endMeetingForAll], s) + [.cancel])
        case .participant:
            return LiveExitPrompt(
                title: "Leave the meeting?",
                message: join("Closing the window does not leave the meeting. Shrink it to the control bar to keep going, or leave.",
                              s.isRecording ? recordingNote : nil),
                choices: withShrink([.leaveMeeting], s) + [.cancel])
        case .recordOnly, .idle:
            // A recording has no window of its own to close; the bar is controlled by Stop.
            return nil
        }
    }

    /// The question End asks (the bar's End, the menu bar's End Session and the
    /// End shortcut), in the same words as the close prompt: "End Meeting for
    /// All" when hosting, "Leave Meeting" otherwise. Nil for the Record view
    /// (stopping a take ends nothing for anybody) and when nothing is live.
    static func endPrompt(_ s: LiveExitState) -> LiveExitPrompt? {
        guard s.isLive else { return nil }
        switch s.kind {
        case .host:
            return LiveExitPrompt(
                title: "End the meeting for everyone?",
                message: join("Everyone is dropped from the call, and the camera stops.",
                              s.isRecording ? recordingNote : nil),
                choices: [.endMeetingForAll, .cancel])
        case .participant:
            return LiveExitPrompt(
                title: "Leave the meeting?",
                message: join("You leave the call, and the camera stops.", s.isRecording ? recordingNote : nil),
                choices: [.leaveMeeting, .cancel])
        case .recordOnly, .idle:
            return nil
        }
    }

    /// The prompt for a quit (Command-Q, the app menu, the menu bar, the Dock).
    /// Nil when nothing is live, or when the system is ending the session
    /// (logout, shutdown, restart): that one must finish cleanly, never wait on
    /// a question nobody is there to answer.
    static func quitPrompt(_ s: LiveExitState, systemEnding: Bool = false) -> LiveExitPrompt? {
        guard s.isLive, !systemEnding else { return nil }
        switch s.kind {
        case .host:
            return LiveExitPrompt(
                title: "Quit Greenroom and end the meeting?",
                message: join("The meeting ends for everyone, and everyone is dropped from the call.",
                              s.isRecording ? recordingNote : nil),
                choices: [.endMeetingAndQuit, .cancel])
        case .participant:
            return LiveExitPrompt(
                title: "Quit Greenroom and leave the meeting?",
                message: join("You leave the meeting.", s.isRecording ? recordingNote : nil),
                choices: [.leaveAndQuit, .cancel])
        case .recordOnly:
            return LiveExitPrompt(
                title: s.isRecording ? "Quit Greenroom and stop recording?" : "Quit Greenroom?",
                message: s.isRecording ? "The recording is finished and saved first." : "The Record view closes.",
                choices: [s.isRecording ? .stopRecordingAndQuit : .quit, .cancel])
        case .idle:
            return nil
        }
    }

    private static func withShrink(_ first: [LiveExitChoice], _ s: LiveExitState) -> [LiveExitChoice] {
        s.canShrink ? first + [.shrinkToControlBar] : first
    }

    private static func join(_ a: String, _ b: String?) -> String {
        b.map { a + " " + $0 } ?? a
    }

    // MARK: System end

    /// The Apple event quit reasons ('why?' attribute of the quit event). Logout,
    /// shutdown and restart are system-driven: Greenroom ends cleanly and saves.
    static func isSystemEnd(quitReason: UInt32?) -> Bool {
        guard let quitReason else { return false }
        return [fourCC("quia"),   // kAEQuitAll: the system is quitting everything
                fourCC("rlgo"),   // kAEReallyLogOut
                fourCC("logo"),   // kAEShowRestartDialog / logout dialogs
                fourCC("shut"),   // kAEShutDown
                fourCC("rest"),   // kAERestart
                fourCC("rsdn"),   // kAEReallyShutDown
                fourCC("rrst")].contains(quitReason) // kAEReallyRestart
    }

    private static func fourCC(_ s: String) -> UInt32 {
        s.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
    }

    // MARK: Getting back

    /// What a Dock click, "Show Greenroom" or the menu bar's live header brings
    /// forward.
    enum ReopenTarget: Equatable {
        /// Greenroom's own meeting window (opened if it was closed).
        case meetingWindow
        /// The floating control bar, shrunk or the only surface left.
        case controlBar
        /// The main window, showing the live state.
        case mainWindow
    }

    struct ReopenState: Equatable {
        var isLive = false
        /// A custom-UI meeting: there is a meeting window and a control bar.
        var hasMeetingSurfaces = false
        /// The meeting window is hidden, shrunk to the bar or minimised.
        var meetingShrunk = false
    }

    static func reopenTarget(_ s: ReopenState) -> ReopenTarget {
        guard s.isLive, s.hasMeetingSurfaces else { return .mainWindow }
        return s.meetingShrunk ? .controlBar : .meetingWindow
    }

    /// Whether the app delegate has handled a reopen itself (so SwiftUI must not
    /// also open the main window on top of the meeting).
    static func reopenHandledByMeeting(_ s: ReopenState) -> Bool {
        s.isLive && s.hasMeetingSurfaces
    }
}

// MARK: - The two-step End

/// What the bar's End does between the first press and the meeting ending:
/// idle, then confirming (End turned into "End for everyone" next to "Keep
/// going"), then ending. Pure, so the timing is tested rather than watched.
/// The first press switches at once; Confirm is a single click; Esc, a click
/// elsewhere, "Keep going" or `timeout` seconds with no action put End back.
struct EndConfirm: Equatable {
    enum Phase: Equatable { case idle, confirming(since: Date), ending }
    enum Effect: Equatable { case none, arm, end }

    /// Long enough to read two buttons, short enough that End never lingers armed.
    static let timeout: TimeInterval = 6

    /// What is being ended: the words on every surface come from here.
    enum Kind: Equatable { case endForAll, leave, endRecording }

    struct Words: Equatable {
        /// The question the bar asks.
        var title: String
        /// The hover help on the confirm button.
        var detail: String
        /// The cancel button.
        var keep: String
        /// The confirm button.
        var confirm: String
    }

    /// One wording for the bar, the Meeting window toolbar, Record mode's bar and Home.
    static func words(_ kind: Kind) -> Words {
        switch kind {
        case .endForAll:
            return Words(title: "End the meeting for everyone?", detail: "Press End for everyone to end it. Esc keeps it going.",
                         keep: "Keep going", confirm: "End for everyone")
        case .leave:
            return Words(title: "Leave the meeting?", detail: "Press Leave to leave. Esc keeps it going.",
                         keep: "Keep going", confirm: "Leave")
        case .endRecording:
            return Words(title: "End the recording?", detail: "Press End recording to save it. Esc keeps recording.",
                         keep: "Keep recording", confirm: "End recording")
        }
    }

    private(set) var phase: Phase = .idle

    var isConfirming: Bool { if case .confirming = phase { return true } else { return false } }
    var isEnding: Bool { phase == .ending }

    /// End or Confirm was pressed. Idle arms; confirming ends; ending ignores.
    mutating func press(now: Date) -> Effect {
        switch phase {
        case .idle: phase = .confirming(since: now); return .arm
        case .confirming: phase = .ending; return .end
        case .ending: return .none
        }
    }

    /// Esc, Keep going or a click elsewhere. Does nothing once ending has begun.
    mutating func cancel() {
        if isConfirming { phase = .idle }
    }

    /// True (and back to idle) when the wait ran out.
    mutating func expire(now: Date) -> Bool {
        guard case .confirming(let since) = phase, now.timeIntervalSince(since) >= Self.timeout else { return false }
        phase = .idle
        return true
    }

    /// The countdown fill: 1 just armed, 0 at timeout. 0 when not confirming.
    func remaining(now: Date) -> Double {
        guard case .confirming(let since) = phase else { return 0 }
        return min(1, max(0, 1 - now.timeIntervalSince(since) / Self.timeout))
    }

    /// The meeting is over (or never ended): back to idle.
    mutating func reset() { phase = .idle }
}
