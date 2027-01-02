//
//  RoomRecordingRules.swift
//  Greenroom Rooms
//
//  "What is being recorded?" in words: one line for the picture and one for each sound really going into the
//  take. The facts come from the engine; only the wording is here. Foundation only.
//

import Foundation

/// One sound going into the take, or one that should be and is not.
struct RoomSoundLine: Equatable, Identifiable {
    var text: String
    /// 0 to 1, when the engine measures this one.
    var level: Double? = nil
    var missing = false
    /// A phone's line can be turned off where it is: the phone's id.
    var turnOffPhone: String? = nil
    var id: String { text }
}

/// Which room each recording was started in, by folder name: that room has it, whichever is open when it is saved.
struct RoomRecordingOwners: Equatable {
    private var startedIn: [String: UUID] = [:]

    /// The first room asked for a folder is the one it keeps.
    mutating func room(for folder: String, open: UUID?) -> UUID? {
        if let known = startedIn[folder] { return known }
        startedIn[folder] = open
        return open
    }
}

struct RoomRecordingInfo: Equatable {
    var picture: String
    var sounds: [RoomSoundLine]
    /// The screen shows something other than what is recorded.
    var differs = false
    /// Each camera, screen and voice is being saved as a file of its own too.
    var keepsSeparately = false
}

enum RoomRecordingRules {
    /// What the microphone is really doing.
    enum Mic: Equatable {
        case recording(level: Double?)
        case silent
        case noPermission
        case noDevice
        case notRecording
    }

    /// The layout on the recording, as the words need it.
    enum Picture: Equatable {
        case everyone
        case screenAndPeople(screen: String)
        /// Any other layout, by its name; nil when there is only you and nothing to name.
        case layout(String?)
    }

    static func picture(_ on: Picture, guests: [String]) -> String {
        switch on {
        case .everyone: return names(["You"] + guests)
        case .screenAndPeople(let screen):
            return "\(screen), with \(names(["you"] + guests))"
        case .layout(let name): return name ?? "You"
        }
    }

    /// "You", "You and Maya", "You, Maya and Omar", "You, Maya and 3 others".
    static func names(_ all: [String]) -> String {
        switch all.count {
        case 0: return ""
        case 1: return all[0]
        case 2, 3, 4: return all.dropLast().joined(separator: ", ") + " and " + (all.last ?? "")
        default: return all.prefix(2).joined(separator: ", ") + " and \(all.count - 2) others"
        }
    }

    /// Guests on the direct line go into the recording by themselves; the call's need its sound taken.
    static func guestsRecorded(inCall: Int, callSoundTaken: Bool) -> Bool { inCall == 0 || callSoundTaken }

    static let levelFloor = -60.0

    static func level(decibels: Double?) -> Double? {
        guard let decibels, decibels.isFinite else { return nil }
        return min(max((decibels - levelFloor) / -levelFloor, 0), 1)
    }

    /// `guestsRecorded`: the call's sound is going into this take. `muted` writes silence for you,
    /// which reads the microphone itself, so it is said.
    static func sounds(mic: Mic, muted: Bool, guests: [String], guestsRecorded: Bool, macSound: Bool,
                       screenSound: String?) -> [RoomSoundLine] {
        var lines: [RoomSoundLine] = []
        switch mic {
        case _ where muted: lines.append(RoomSoundLine(text: "You\u{2019}re muted"))
        case .recording(let level): lines.append(RoomSoundLine(text: "Your microphone", level: level))
        case .silent: lines.append(RoomSoundLine(text: "Your microphone sends no sound", missing: true))
        case .noPermission: lines.append(RoomSoundLine(text: "Your microphone is off: allow it in System Settings", missing: true))
        case .noDevice: lines.append(RoomSoundLine(text: "No microphone is connected", missing: true))
        case .notRecording: lines.append(RoomSoundLine(text: "Your microphone is off", missing: true))
        }
        if !guests.isEmpty {
            lines.append(guestsRecorded
                ? RoomSoundLine(text: guests.count == 1 ? "\(guests[0])\u{2019}s voice" : "The voices of \(names(guests))")
                : RoomSoundLine(text: "Participants\u{2019} voices are not being recorded", missing: true))
        }
        if let screenSound { lines.append(RoomSoundLine(text: screenSound)) }
        if macSound { lines.append(RoomSoundLine(text: "This Mac\u{2019}s sound")) }
        return lines
    }

    /// A phone's microphone that is turned on. `muted`: the room's Mute writes silence for it too.
    static func phone(id: String, name: String, level: Double?, sending: Bool, muted: Bool) -> RoomSoundLine {
        let text = muted ? "\(name): silent while you\u{2019}re muted"
            : sending ? "\(name)\u{2019}s microphone" : "\(name)\u{2019}s microphone sends no sound"
        return RoomSoundLine(text: text, level: muted || !sending ? nil : level, missing: !muted && !sending,
                             turnOffPhone: id)
    }

    static let fullWords = "Recording stopped: this Mac is full. What you recorded is saved. Free up space to record again."

    static func nearlyFullWords(_ minutes: Int) -> String {
        "Disk space for \(RoomsWords.count(minutes, "more minute"))"
    }

    /// The Saved line in another room than the one that was recording.
    static func savedElsewhere(_ room: String) -> String { "Saved in \(room)." }
}

/// A rooms dialog's buttons: only deleting is red.
/// What a Delete question says about a share that outlives the delete.
struct RoomStillWatched: Equatable {
    /// How many people were added by email.
    var people = 0
    /// The link for anyone is on.
    var anyone = false
    /// There is a copy in the cloud and the web library has not said who can watch it: no number is given.
    var unknown = false

    static let stopButton = "Stop sharing and delete"
    static let keepSharingButton = "Delete, keep sharing"

    /// Whether people added by email may go on watching, so stopping the share is offered.
    var peopleMayWatch: Bool { people > 0 || unknown }

    private func watch(_ copy: String) -> String? {
        if unknown { return "People may still be able to watch the shared \(copy) in your cloud." }
        guard people > 0 else { return nil }
        return RoomsWords.count(people, "person can", "people can") + " still watch the shared \(copy) in your cloud."
    }

    /// Deleting a recording turns the link for anyone off; the people added keep watching the cloud copy.
    /// `withOthers`: its cloud copy is a folder that holds other recordings too.
    func deletingARecording(withOthers: Bool = false) -> String? {
        var parts: [String] = []
        if let people = watch("copy") { parts.append(people) }
        if peopleMayWatch && withOthers { parts.append("Stopping the share also stops it for the recordings saved with this one.") }
        if anyone { parts.append("Its link for anyone is turned off.") }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// Deleting a room keeps its recordings, so both kinds of link stay.
    func deletingARoom(recordings: Int) -> String? {
        var parts: [String] = []
        if let people = watch(recordings > 1 ? "copies" : "copy") { parts.append(people) }
        if anyone { parts.append("Anyone with the link can still watch.") }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    static func notStopped(_ why: String) -> RoomDeleteQuestion {
        RoomDeleteQuestion(title: "Nothing was deleted", text: "The link could not be turned off. \(why)",
                           button: stopButton)
    }
}

/// One line while a recording runs on a low battery. Plugging in clears it, and pulling the charger again brings it
/// back; put away with OK, it stays away until the next recording.
struct RoomBattery {
    static let lowPercent = 10
    private var done = false
    /// The line that would be said, had it not been put away.
    private(set) var held: String?

    /// The line to say now, or nil. `percent` is nil on a Mac with no battery.
    mutating func line(recording: Bool, onBattery: Bool, percent: Int?) -> String? {
        guard recording else {
            self = .init()
            return nil
        }
        held = nil
        guard onBattery, let percent, percent <= Self.lowPercent else { return nil }
        let words = "Battery at \(percent)%. Plug in to keep recording."
        if done { held = words }
        return done ? nil : words
    }

    mutating func putAway() { done = true }
    mutating func bringBack() { done = false }
}

// MARK: Recordings on a drive that is not there

extension RoomRecordingRules {
    static func awayLine(_ drives: [String]) -> String {
        drives.count == 1
            ? "\(drives[0]) isn\u{2019}t connected. Plug it in to see the recordings on it."
            : "\(RoomRecordingRules.names(drives)) aren\u{2019}t connected. Plug them in to see the recordings on them."
    }

    static func awayDeleteLine(_ drives: [String]) -> String {
        let one = drives.count == 1
        return "\(RoomRecordingRules.names(drives)) \(one ? "isn\u{2019}t" : "aren\u{2019}t") connected, so recordings on "
            + "\(one ? "it" : "them") are not counted here. Links you shared to them keep working."
    }
}

// MARK: The time on the bar

extension RoomRecordingRules {
    static func barTime(seconds: Int, paused: Bool) -> String { (paused ? "Paused " : "") + RoomsClock.mmss(seconds) }
}
