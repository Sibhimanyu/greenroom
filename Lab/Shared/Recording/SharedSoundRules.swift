//
//  SharedSoundRules.swift
//  Greenroom
//
//  The pure parts of "Shared sound" (docs/specs/meeting-audio.md R10): the
//  computer audio a participant shares with their screen. Who is skipped, which
//  settings and permission let it into the mix and into its own track, the
//  names, and the stamp clocks (one per sharer). Foundation only; the tests
//  compile this file as it is.
//

import Foundation

enum SharedSoundRules {
    /// R10.2: the owner's own share is not taken from Zoom's stream.
    static func accepts(userID: UInt32, localUserID: UInt32?) -> Bool { userID != localUserID }

    /// R10.4: in the take's mix when the meeting's audio is wanted and the host's permission lets the feeds run.
    static func wantsMix(meetingAudioWanted: Bool, permissionAllowsFeeds: Bool) -> Bool {
        meetingAudioWanted && permissionAllowsFeeds
    }

    /// R10.5: its own file when separate voices are wanted and the permission lets the feeds run.
    static func wantsTrack(voicesWanted: Bool, permissionAllowsFeeds: Bool) -> Bool {
        voicesWanted && permissionAllowsFeeds
    }

    static let label = "Shared sound"

    /// R10.6: "Shared sound: Priya", the name shown on the session page.
    static func title(sharer: String) -> String {
        let name = sharer.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? label : "\(label): \(name)"
    }

    /// R10.6: "Shared sound - Priya", the file's name before ".m4a" (no ":" in file names).
    static func fileLabel(sharer: String) -> String {
        let name = sharer.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? label : "\(label) - \(VoiceRules.safeName(name))"
    }

    /// R10.6: the title for a recovered file's stem, or nil when the stem is not a shared sound file.
    static func title(fromStem stem: String) -> String? {
        if stem == label { return label }
        guard stem.hasPrefix("\(label) - ") else { return nil }
        var name = String(stem.dropFirst(label.count + 3))
        if name.hasSuffix(")"), let open = name.range(of: " (", options: .backwards),
           Int(name[open.upperBound..<name.index(before: name.endIndex)]) != nil {
            name.removeSubrange(open.lowerBound...)
        }
        return title(sharer: name)
    }
}

/// R10.3: one `MeetingAudioClock` per sharer, apart from the mixed stream's.
/// Not thread safe: the feed guards it with its lock.
struct SharedSoundClocks {
    private var clocks: [UInt32: MeetingAudioClock] = [:]
    /// People come and go over a long meeting and each new id adds a clock: past this many, start over (a clock only remembers
    /// where the last block ended, so a restart costs one re-stamp).
    static let limit = 256

    /// The stamp of a block of `frames` that arrived at `arrival`, and whether it is this sharer's first.
    mutating func stamp(userID: UInt32, arrival: Double, frames: Int) -> (seconds: Double, isFirst: Bool) {
        let isFirst = clocks[userID] == nil
        if isFirst && clocks.count >= Self.limit { clocks = [:] }
        var clock = clocks[userID] ?? MeetingAudioClock()
        let seconds = clock.stamp(arrival: arrival, frames: frames)
        clocks[userID] = clock
        return (seconds, isFirst)
    }

    var count: Int { clocks.count }

    mutating func reset() { clocks = [:] }
}
