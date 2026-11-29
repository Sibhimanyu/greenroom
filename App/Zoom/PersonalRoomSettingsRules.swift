//
//  PersonalRoomSettingsRules.swift
//  Greenroom
//
//  The pure part of the personal room's one setting (waiting room), spec
//  docs/specs/personal-room-settings.md. The PATCH body, how a GET answer is
//  read, what a read-back after saving proves (Zoom can answer 204 and still
//  keep the old value: no-passcode security rule, admin locks), its sentences,
//  and the My Meetings pencil's enabled/help rules. Foundation only.
//
import Foundation

enum PersonalRoomSettingsRules {
    /// What the room's GET answer says about who may walk in.
    struct Reading: Equatable {
        var waitingRoom: Bool
        var hasPasscode: Bool
        var authenticatedOnly: Bool
    }

    enum Outcome: Equatable {
        case saved
        /// Off was asked, Zoom kept it on, and nothing else protects the room.
        case keptOnNeedsPasscode
        /// Zoom answered but the value is not what was asked (an admin lock, say).
        case keptAsWas
    }

    /// Only the waiting room: no other setting and never a passcode.
    static func body(waitingRoom: Bool) -> [String: Any] {
        ["settings": ["waiting_room": waitingRoom]]
    }

    /// Reads GET /meetings/{PMI}. Keys: `settings.waiting_room`, a passcode in
    /// `password`, `encrypted_password` or `settings.passcode`, and
    /// `settings.meeting_authentication`. A missing key reads as off.
    static func read(_ json: [String: Any]) -> Reading {
        let settings = json["settings"] as? [String: Any]
        func filled(_ value: Any?) -> Bool { !((value as? String) ?? "").isEmpty }
        return Reading(
            waitingRoom: (settings?["waiting_room"] as? Bool) ?? false,
            hasPasscode: filled(json["password"]) || filled(json["encrypted_password"]) || filled(settings?["passcode"]),
            authenticatedOnly: (settings?["meeting_authentication"] as? Bool) ?? false)
    }

    static func outcome(asked: Bool, after reading: Reading) -> Outcome {
        if reading.waitingRoom == asked { return .saved }
        if !asked, reading.waitingRoom, !reading.hasPasscode, !reading.authenticatedOnly {
            return .keptOnNeedsPasscode
        }
        return .keptAsWas
    }

    static func sentence(_ outcome: Outcome) -> String? {
        switch outcome {
        case .saved: return nil
        case .keptOnNeedsPasscode:
            return "Zoom kept the waiting room on: a room with no waiting room needs a passcode. Add one in Zoom (Personal Room settings), then try again."
        case .keptAsWas:
            return "Zoom kept this setting as it was. Your Zoom account may lock it; check with your Zoom admin."
        }
    }

    static let couldNotConfirm = "Zoom took the change, but Greenroom couldn\u{2019}t read the room back to confirm it. Close this and open it again to see the current setting."

    /// The My Meetings Edit pencil.
    static func pencil(chosen: ScheduledEntry?, isLive: Bool) -> (enabled: Bool, help: String) {
        switch chosen {
        case .personalRoom?: return (!isLive, "Personal room settings")
        case .meeting?: return (!isLive, "Edit this meeting")
        case nil: return (false, "Edit this meeting")
        }
    }
}

/// The PATCH worked but the read-back did not (R4.5).
enum PersonalRoomSettingsError: LocalizedError {
    case couldNotConfirm
    var errorDescription: String? { PersonalRoomSettingsRules.couldNotConfirm }
}
