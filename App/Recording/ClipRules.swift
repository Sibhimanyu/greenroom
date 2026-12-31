//
//  ClipRules.swift
//
//  Clipping as pure rules (Foundation only, Tests/ClipRulesTests.swift): what happened when someone asked for "the last
//  N minutes" (`ClipOutcome`), the one sentence for each outcome (the console, the co-host page and the Mac's toasts all
//  read it), which lengths may be asked for, and whether a clip can be made right now and, when it cannot, why.
//  The doing is `CoordinatorController.clip(minutes:)`.
//
import Foundation

/// What a clip request came to.
enum ClipOutcome: Equatable {
    /// Recording: the last N minutes of the master were bookmarked (cut later, losslessly, from the finished file).
    /// The label is the real length ("2 min", or less when the take is younger than that).
    case marked(String)
    /// Not recording: the rolling buffer was written out and trimmed to a finished clip.
    case cutFromBuffer(String)
    /// Greenroom Rooms: the last minutes, saved as a recording of its own. The real length.
    case keptLast(seconds: Int)
    /// The buffer could not be trimmed, so all of it was kept under its own name.
    case keptWholeBuffer(minutes: Int)
    /// Not recording and the clip buffer is not running.
    case bufferOff
    /// No session is running.
    case noSession
    /// Recording, but the file has not written a picture yet.
    case notReady
    /// It was tried and did not work; the reason in plain words.
    case failed(String)

    /// True when a clip now exists (or is marked).
    var succeeded: Bool {
        switch self {
        case .marked, .cutFromBuffer, .keptWholeBuffer, .keptLast: return true
        case .bufferOff, .noSession, .notReady, .failed: return false
        }
    }
}

enum ClipRules {

    /// The lengths a clip can be asked for, in minutes. The shortcuts and the buttons offer these and nothing else.
    static let lengths = [1, 2, 5]
    /// Greenroom Rooms: every whole minute up to what is kept, so no number key between is dead. The one list for a room.
    static let roomLengths = [1, 2, 3, 4, 5]
    static func isAllowed(minutes: Int) -> Bool { lengths.contains(minutes) }

    static let title = "Clip"
    static let subtitle = "Save the last few minutes"
    static func buttonTitle(minutes: Int) -> String { "Last \(minutes) min" }
    static func menuTitle(minutes: Int) -> String { "Clip last \(minutes) min" }
    static let help = "Saves the last few minutes. Recording: it is marked now and cut from the recording after. Otherwise it is cut from the clip buffer."

    // MARK: Whether it can be done now

    struct Availability: Equatable {
        var available: Bool
        /// Why not, when not.
        var reason: String?
        static let ready = Availability(available: true, reason: nil)
    }

    static let noSessionReason = "No session running. Start the session first."
    static let bufferOffReason = "The clip buffer isn\u{2019}t running. Start recording to clip."
    static let roomOffReason = "Turn on \u{201C}Keep the last 5 minutes\u{201D} in Room settings, or start recording."
    static let notReadyReason = "The recording hasn\u{2019}t written a picture yet. Try again in a moment."

    /// A clip works while recording (it marks the master) or while the rolling buffer is armed (it cuts from the buffer).
    /// The buffer is on for every session (studio-recording R37, no setting), so it is only off when it failed to start.
    static func availability(hasSession: Bool, recording: Bool, bufferArmed: Bool) -> Availability {
        if !hasSession { return Availability(available: false, reason: noSessionReason) }
        if recording || bufferArmed { return .ready }
        return Availability(available: false, reason: bufferOffReason)
    }

    // MARK: The words

    /// The one sentence for an outcome. `label` of a success is the real length ("2 min").
    static func sentence(_ outcome: ClipOutcome) -> String {
        switch outcome {
        case .marked(let label): return "Clipped the last \(label). It\u{2019}s in Recordings after the session."
        case .keptLast(let seconds):
            return "Saved the last \(seconds == 60 ? "minute" : seconds % 60 == 0 ? "\(seconds / 60) minutes" : "\(seconds) seconds")."
        case .cutFromBuffer(let label): return "Clipped the last \(label). It\u{2019}s saved with this session."
        case .keptWholeBuffer(let minutes): return "Clipped the whole buffer. It couldn\u{2019}t be trimmed to \(minutes) min, so all of it was kept."
        case .bufferOff: return bufferOffReason
        case .noSession: return noSessionReason
        case .notReady: return notReadyReason
        case .failed(let why): return "Couldn\u{2019}t clip. \(why)"
        }
    }
}
