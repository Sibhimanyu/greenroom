import Foundation

/// The decisions of running a session, as pure functions over plain values: what a press of Record does, which
/// Stop runs, and the words a take's end says. `SessionRun` and the coordinator call these; nothing here touches
/// the recorder, Zoom or a window.
// Spec: studio-recording R65.1 (one session value), crash-safe-recording R2 (the take ends in one place)
enum SessionRunRules {

    // MARK: Record

    /// What a press of Record (the button, the shortcut, the menu) does, from the facts at that moment.
    enum RecordPress: Equatable {
        /// A countdown is running: the same press cancels it.
        case cancelCountdown
        /// The last file is still closing, or the session is stopping: never a second recording.
        case refuseStillSaving
        /// Nothing live and nothing starting: Record opens a Record-mode session.
        case startRecordSession
        /// A Record-mode take is rolling: stopping it asks first (and puts the picture away).
        case confirmStopTake
        /// A Record-mode session between takes: the press does nothing here (the bar's Start is the way).
        case nothing
        /// A meeting take is rolling: stopping it asks first, from every surface and the shortcut (R99, owner 2026-12-15).
        case confirmStopMeetingTake
        /// A meeting is up and nothing rolls: the press starts a take (after the countdown the person asked for).
        case beginMeetingTake
    }

    static func recordPress(countdownRunning: Bool, saving: Bool, stopping: Bool, anythingOnScreen: Bool,
                            recordMode: Bool, rolling: Bool) -> RecordPress {
        if countdownRunning { return .cancelCountdown }
        if saving || stopping { return .refuseStillSaving }
        if !anythingOnScreen { return .startRecordSession }
        if recordMode { return rolling ? .confirmStopTake : .nothing }
        return rolling ? .confirmStopMeetingTake : .beginMeetingTake
    }

    // MARK: Stop

    /// Which teardown a Stop runs.
    enum StopRoute: Equatable {
        /// A stop is already under way.
        case ignore
        /// A Record-mode session: finish the take, put the picture away, wait for a start still in flight.
        case recordSession
        /// A meeting (or a failed start being unwound): the full End Session teardown.
        case meeting
    }

    static func stopRoute(alreadyStopping: Bool, failed: Bool, recordMode: Bool) -> StopRoute {
        if alreadyStopping { return .ignore }
        if !failed, recordMode { return .recordSession }
        return .meeting
    }

    // MARK: Take guards

    /// Whether a Record-mode take may begin now.
    static func mayBeginRecordTake(recordSessionUp: Bool, rolling: Bool, saving: Bool, stopping: Bool) -> Bool {
        recordSessionUp && !rolling && !saving && !stopping
    }

    /// Pause or resume: the file is only paused while one is rolling, and never while its last file is closing.
    enum PauseStep: Equatable { case none, pause, resume }
    static func pauseStep(rolling: Bool, saving: Bool, hasRecorder: Bool, paused: Bool) -> PauseStep {
        guard rolling, !saving, hasRecorder else { return .none }
        return paused ? .resume : .pause
    }

    /// A take is the recorder's own to end only while one is rolling (a late callback after a normal stop is ignored).
    static func recorderEndedItselfMatters(rolling: Bool) -> Bool { rolling }

    // MARK: Words

    /// " (2 clips marked)", or nothing.
    static func marksSuffix(_ marks: Int) -> String {
        marks > 0 ? " (\(marks) clip\(marks == 1 ? "" : "s") marked)" : ""
    }

    /// "Recording saved: <path> (2 clips marked)".
    static func savedLine(path: String, marks: Int) -> String {
        "Recording saved: \(path)" + marksSuffix(marks)
    }

    /// "Recording kept: <path> ..." after the recorder ended the take itself.
    static func keptLine(path: String, marks: Int) -> String {
        "Recording kept: \(path)" + marksSuffix(marks)
    }

    /// The notification body after a meeting's take is stopped by hand: names the marks when there are some.
    static func savedBody(fileName: String, marks: Int, folder: String) -> String {
        marks > 0
            ? "\(fileName) \u{2014} \(marks) clip\(marks == 1 ? "" : "s") marked."
            : plainSavedBody(fileName: fileName, folder: folder)
    }

    /// The notification body everywhere else a take ends.
    static func plainSavedBody(fileName: String, folder: String) -> String {
        "\(fileName) \u{2014} in \(folder)."
    }

    /// The recordings folder a take went into, as said to people: the one that holds its session's folder, from the
    /// home folder when it is inside it.
    static func folderWords(_ recording: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> String {
        let folder = recording.deletingLastPathComponent().deletingLastPathComponent().path
        return folder.hasPrefix(home.path + "/") ? String(folder.dropFirst(home.path.count + 1)) : folder
    }
}
