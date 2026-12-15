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
    static let startHelp = "Brings up the picture and opens the Stage console. Nothing is recorded until you press Record there."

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
    }

    static func topBar(recording: Bool, countingDown: Bool, takeBusy: Bool, saving: Bool) -> TopBar {
        if recording {
            return TopBar(showsRecord: false, showsTake: true, recordDisabled: false)
        }
        return TopBar(showsRecord: true, showsTake: false, recordDisabled: countingDown || takeBusy || saving)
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

    /// Whether the session counts as "live" for the main window stepping aside: a take rolls, or a Stage session is up
    /// with its console open. A Stage session whose console was closed with no take brings Home back (with its live row).
    static func mainWindowLive(recording: Bool, isStage: Bool, consoleClosed: Bool) -> Bool {
        recording || (isStage && !consoleClosed)
    }

    /// S2.4 (owner, 2026-12-15): how long the presenter, the room and the questions stay up after switching away from
    /// Stage, so a look at another tab does not throw the presenter out.
    static let keepAliveAfterLeaving: TimeInterval = 120
}
