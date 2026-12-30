//
//  RoomClipRules.swift
//  Greenroom Rooms
//
//  A clip in the room's words: the press, what it says after, and one row under its recording. Pure; the cutting is
//  `Live/RoomClips.swift` and the drawing `Watch/RoomWatchClips.swift`.
//  Tests: `Tests/RoomClipTests.swift`.
//

import Foundation

/// One clip as the Watch page lists it.
struct RoomClipRow: Identifiable, Equatable {
    enum State: Equatable { case making, ready, failed }

    var id: String
    /// Where in the recording it was taken: "14:10".
    var at: String
    /// "2 minutes".
    var length: String
    var state = State.ready
    /// The clip's own video, once there is one.
    var file: URL? = nil
    /// A video with no recording above it goes by its file's name, not by where it was taken.
    var title: String? = nil

    /// "At 14:10", or its name.
    var heading: String { title ?? "At \(at)" }
    /// "clip at 14:10".
    var spoken: String { title ?? "clip at \(at)" }

    /// Under its time.
    var line: String {
        switch state {
        case .making: return "Making the clip"
        case .ready: return length
        case .failed: return "Not made yet. It is tried again when you next open Recordings."
        }
    }
}

enum RoomClipRules {
    /// The lengths offered in a room, in minutes.
    static let lengths = ClipRules.roomLengths
    /// The row and the button that open to them.
    static let title = "Save a clip"
    static func choice(_ minutes: Int) -> String { minutes == 1 ? "Last minute" : "Last \(minutes) minutes" }

    /// The name a clip with no recording above it goes by; its time is beside it.
    static func name(seconds: Int) -> String { "Clip, last \(amount(seconds: seconds))" }
    /// "2 minutes", "minute", "40 seconds": what follows "the last".
    static func amount(seconds: Int) -> String {
        seconds == 60 ? "minute" : length(seconds: seconds)
    }
    /// What the press says once such a clip is saved: its real length.
    static func kept(seconds: Int) -> String {
        "Saved the last \(amount(seconds: max(seconds, 1))). You\u{2019}ll find the clip in Recordings."
    }
    /// The room\u{2019}s switch, its line, and the heading of the clip menu while it is on.
    static let keepSwitch = "Keep the last 5 minutes"
    static let keepLine = "So you can save a clip without recording. Kept only on this Mac\u{2019}s memory, and gone when the room closes."
    static let kept5 = "Last 5 minutes kept"
    static let nothingKept = "Nothing is kept yet. Turn on \u{201C}Keep the last 5 minutes\u{201D} in Room settings."

    static let notReady = "The recording has only just started. Try again in a moment."
    static let notRecording = "Start recording first."
    static let notSaved = "The clip could not be saved. Try again."

    /// "35 seconds", "1 minute", "2 minutes", "1 minute 5 seconds".
    static func length(seconds: Int) -> String {
        let whole = max(seconds, 1)
        let minutes = whole / 60, rest = whole % 60
        let parts = [minutes > 0 ? RoomsWords.count(minutes, "minute") : nil,
                     rest > 0 ? RoomsWords.count(rest, "second") : nil]
        return parts.compactMap { $0 }.joined(separator: " ")
    }

    /// What the press says once the clip is marked.
    static func saved(seconds: Int) -> String {
        let one = max(seconds, 1)
        let said = one == 1 ? "The last second is" : one == 60 ? "The last minute is" : "The last \(length(seconds: one)) are"
        return said + " saved. You\u{2019}ll find the clip under this recording."
    }

    /// Seconds out of the app's own short label: "35s", "2 min", "1m 35s" (`SessionClip.durationLabel`).
    static func seconds(label: String) -> Int {
        label.split(separator: " ").reduce(0) { total, part in
            guard let number = Int(part.prefix { $0.isNumber }) else { return total }
            // "2 min" is two parts: the number, then the word.
            let word = part.drop { $0.isNumber }
            if word == "s" { return total + number }
            return total + number * 60
        }
    }
}
