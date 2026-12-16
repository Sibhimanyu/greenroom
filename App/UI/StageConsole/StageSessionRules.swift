//
//  StageSessionRules.swift
//  Greenroom
//
//  A Stage session as its own thing from a take (docs/specs/stage-mode.md S14): the words Home, the live row, the console's
//  top bar and the two questions say, and which controls the top bar shows while nothing records and while a take rolls.
//  Foundation only, so the test target compiles this file as it is. The behaviour is `RecordSession`'s
//  (`startTake` / `endTake` / `stopSession`); the console draws these values.
//
import Foundation

enum StageSessionRules {

    // MARK: Home (S14.1)

    static let startTitle = "Start Session"
    static let startHelp = "Brings up the picture and opens the Stage console, full screen. Nothing is recorded until you press Record there."

    // MARK: Home's live row, and what is left of Home while the console is closed (S14.5)

    static let openConsoleTitle = "Open console"
    static let openConsoleHelp = "Brings the Stage console back."
    static let endSessionTitle = "End session"
    static let endSessionHelp = "Saves any recording, puts the picture away and brings Home back."

    // MARK: The console's top bar (S14.4)

    static let recordTitle = "Record"
    static let notRecording = "Not recording"
    static let stopRecordingTitle = "Stop recording"

    static func recordHelp(shortcut: String?) -> String {
        "Starts a recording after the countdown set in Settings." + (shortcut.map { " Shortcut \($0)." } ?? "")
    }
    static let stopRecordingHelp = "Stops and saves this recording. The session stays up, so you can record again."

    /// What the bar shows.
    struct TopBar: Equatable {
        /// The red Record button (and the "Not recording" words in the time's place).
        var showsRecord: Bool
        /// REC with the time, Pause or Resume, and Stop recording.
        var showsTake: Bool
        /// Record cannot be pressed now (a countdown runs, a take is starting or being saved).
        var recordDisabled: Bool
        /// Why Record is faded, in plain words; nil when it can be pressed.
        var recordReason: String? = nil
    }

    static let countdownReason = "A countdown is running. Recording starts in a moment."
    static let savingReason = "The last recording is still being saved."
    static let takeStartingReason = "A recording is starting. Try again in a moment."
    /// Why Stop recording and End session cannot be pressed now (a take is starting or being saved); nil when they can.
    static func busyReason(takeBusy: Bool) -> String? { takeBusy ? "A recording is starting or being saved. Try again in a moment." : nil }
    /// Why Record cannot be pressed: the one function behind the fade and the guard.
    static func recordReason(countingDown: Bool, takeBusy: Bool, saving: Bool) -> String? {
        if countingDown { return countdownReason }
        if saving { return savingReason }
        if takeBusy { return takeStartingReason }
        return nil
    }

    static func topBar(recording: Bool, countingDown: Bool, takeBusy: Bool, saving: Bool) -> TopBar {
        if recording {
            return TopBar(showsRecord: false, showsTake: true, recordDisabled: false)
        }
        let why = recordReason(countingDown: countingDown, takeBusy: takeBusy, saving: saving)
        return TopBar(showsRecord: true, showsTake: false, recordDisabled: why != nil, recordReason: why)
    }

    // MARK: The two questions (S14.4), asked in place with the End machinery

    static func stopRecordingWords() -> EndConfirm.Words {
        EndConfirm.Words(title: "Stop recording?", detail: "Press Stop and save to keep this recording. The session stays up. Esc keeps recording.",
                         keep: "Keep recording", confirm: "Stop and save")
    }

    /// With a take rolling it says the recording is saved too.
    static func endSessionWords(recording: Bool) -> EndConfirm.Words {
        EndConfirm.Words(title: recording ? "End the session? The recording is saved." : "End the session?",
                         detail: recording ? "Press End session to save the recording and put the picture away. Esc keeps going."
                                           : "Press End session to put the picture away. Esc keeps going.",
                         keep: "Keep going", confirm: "End session")
    }

    // MARK: The main window (S14.3, S14.5)

    /// The main window never steps aside for a Stage session: once the session has settled (the picture is up and the
    /// start has ended) it becomes the console page and fills the screen. A start that is still building, or one that
    /// failed, leaves Home where it was.
    static func opensConsolePage(session: SessionMode, sessionUp: Bool, startInFlight: Bool) -> Bool {
        session == .stage && sessionUp && !startInFlight
    }

    /// The window opens in the console page when it is brought forward for a take that rolls with Home up in front
    /// (Open console on Home's live row, the pill's Console button): always, while the session is up.
    static func consoleReachable(session: SessionMode, sessionUp: Bool) -> Bool { session == .stage && sessionUp }

    /// S2.4 (owner, 2026-12-15): how long the presenter, the room and the questions stay up after switching away from
    /// Stage, so a look at another tab does not throw the presenter out.
    static let keepAliveAfterLeaving: TimeInterval = 120
}
