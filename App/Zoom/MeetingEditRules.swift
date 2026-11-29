//
//  MeetingEditRules.swift
//  Greenroom
//
//  The pure part of the two edit sheets (Personal room, scheduled meeting;
//  spec docs/specs/meeting-edit-sheets.md): the settings a person can change
//  beyond the schedule, how Zoom's GET answer is read into them, the invite
//  (join link, passcode), the PATCH that carries only what changed, the
//  passcode rules, the waiting-room-needs-a-passcode rule, and the sentence
//  that names which setting Zoom kept. Foundation only.
//
import Foundation

/// One setting the sheets can change, with the words the sheet and the
/// "Zoom kept" sentence use for it.
enum MeetingSetting: String, CaseIterable {
    case waitingRoom, joinBeforeHost, muteUponEntry, hostVideo, participantVideo, passcode

    var label: String {
        switch self {
        case .waitingRoom: return "When people join"
        case .joinBeforeHost: return "Open the meeting before you start"
        case .muteUponEntry: return "Mute people when they join"
        case .hostVideo: return "Your video on"
        case .participantVideo: return "Everyone\u{2019}s video on"
        case .passcode: return "Passcode"
        }
    }
}

/// What the person sets on a meeting besides its schedule. The optional
/// ones are `nil` for a new meeting until the person touches them (nil is not
/// sent, so Zoom's account default stands); a loaded meeting has all of them.
struct MeetingOptions: Equatable {
    /// true = no waiting room.
    var studentsJoinDirectly = true
    var joinBeforeHost = false
    var muteUponEntry: Bool?
    var hostVideo: Bool?
    var participantVideo: Bool?
    /// What the person typed. Empty means "leave it as it is".
    var passcode = ""

    /// Zoom only honours "join before host" when there is no waiting room.
    var canJoinBeforeHost: Bool { studentsJoinDirectly }
    var effectiveJoinBeforeHost: Bool { joinBeforeHost && studentsJoinDirectly }

    /// Reads GET /meetings/{id}. A missing key reads as off. The passcode is
    /// never put into the options: the field starts empty.
    static func read(_ json: [String: Any]) -> MeetingOptions {
        let s = json["settings"] as? [String: Any]
        func flag(_ key: String) -> Bool { (s?[key] as? Bool) ?? false }
        return MeetingOptions(studentsJoinDirectly: !flag("waiting_room"),
                              joinBeforeHost: flag("join_before_host"),
                              muteUponEntry: flag("mute_upon_entry"),
                              hostVideo: flag("host_video"),
                              participantVideo: flag("participant_video"))
    }

    /// The settings that differ from `original`, in the sheet's order.
    func changed(from original: MeetingOptions) -> [MeetingSetting] {
        var out: [MeetingSetting] = []
        if studentsJoinDirectly != original.studentsJoinDirectly { out.append(.waitingRoom) }
        if effectiveJoinBeforeHost != original.effectiveJoinBeforeHost { out.append(.joinBeforeHost) }
        if let v = muteUponEntry, v != original.muteUponEntry { out.append(.muteUponEntry) }
        if let v = hostVideo, v != original.hostVideo { out.append(.hostVideo) }
        if let v = participantVideo, v != original.participantVideo { out.append(.participantVideo) }
        if !passcode.isEmpty { out.append(.passcode) }
        return out
    }

    /// The PATCH body for these options: only what changed (`password` at the
    /// top level, the rest under `settings`). Empty when nothing changed.
    func patch(from original: MeetingOptions) -> [String: Any] {
        var settings: [String: Any] = [:]
        for setting in changed(from: original) {
            switch setting {
            case .waitingRoom: settings["waiting_room"] = !studentsJoinDirectly
            case .joinBeforeHost: settings["join_before_host"] = effectiveJoinBeforeHost
            case .muteUponEntry: settings["mute_upon_entry"] = muteUponEntry
            case .hostVideo: settings["host_video"] = hostVideo
            case .participantVideo: settings["participant_video"] = participantVideo
            case .passcode: break
            }
        }
        var out: [String: Any] = [:]
        if !settings.isEmpty { out["settings"] = settings }
        if !passcode.isEmpty { out["password"] = passcode }
        return out
    }

    /// The `settings` block of the create call: today's two keys always
    /// (waiting room, join before host false), the rest only when touched.
    var createSettings: [String: Any] {
        var s: [String: Any] = ["waiting_room": !studentsJoinDirectly, "join_before_host": effectiveJoinBeforeHost]
        if let v = muteUponEntry { s["mute_upon_entry"] = v }
        if let v = hostVideo { s["host_video"] = v }
        if let v = participantVideo { s["participant_video"] = v }
        return s
    }
}

/// The join link and passcode Zoom reports for an existing meeting.
struct MeetingInvite: Equatable {
    var joinURL: String
    /// Empty when there is none, or Zoom gave only an encrypted one.
    var passcode: String
    var hasPasscode: Bool
    var authenticatedOnly: Bool

    static func read(_ json: [String: Any]) -> MeetingInvite {
        let s = json["settings"] as? [String: Any]
        func text(_ v: Any?) -> String { (v as? String) ?? "" }
        let code = [text(json["password"]), text(s?["passcode"])].first { !$0.isEmpty } ?? ""
        return MeetingInvite(joinURL: text(json["join_url"]), passcode: code,
                             hasPasscode: !code.isEmpty || !text(json["encrypted_password"]).isEmpty,
                             authenticatedOnly: (s?["meeting_authentication"] as? Bool) ?? false)
    }
}

enum MeetingEditRules {
    static let passcodeLimit = 10
    static let passcodeProblemText = "A passcode is up to 10 letters, numbers or @ - _ * only."
    static let waitingRoomRuleText = "Zoom needs a passcode or the waiting room. Add a passcode below."

    /// Zoom's rule: up to 10 characters from letters, numbers and @ - _ *.
    /// nil when fine (an empty field is fine: it means keep as is).
    static func passcodeProblem(_ text: String) -> String? {
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789@-_*")
        let ok = text.count <= passcodeLimit && text.unicodeScalars.allSatisfy { allowed.contains($0) }
        return ok ? nil : passcodeProblemText
    }

    /// Zoom keeps a meeting behind a passcode, the waiting room or "only signed-in
    /// users". With the waiting room off and none of the others, say so before
    /// Save. `invite` is nil for a new meeting: Zoom adds its default there, so no rule.
    static func waitingRoomRule(_ options: MeetingOptions, invite: MeetingInvite?) -> String? {
        guard let invite, options.studentsJoinDirectly else { return nil }
        if invite.hasPasscode || invite.authenticatedOnly || !options.passcode.isEmpty { return nil }
        return waitingRoomRuleText
    }

    /// Why Save is off for these options, nil when it may go ahead.
    static func blocker(_ options: MeetingOptions, invite: MeetingInvite?) -> String? {
        passcodeProblem(options.passcode) ?? waitingRoomRule(options, invite: invite)
    }

    /// Of the settings the person changed, those the read-back says Zoom did not keep.
    static func kept(asked: MeetingOptions, original: MeetingOptions,
                     now: MeetingOptions, invite: MeetingInvite) -> [MeetingSetting] {
        asked.changed(from: original).filter { setting in
            switch setting {
            case .waitingRoom: return now.studentsJoinDirectly != asked.studentsJoinDirectly
            case .joinBeforeHost: return now.effectiveJoinBeforeHost != asked.effectiveJoinBeforeHost
            case .muteUponEntry: return now.muteUponEntry != asked.muteUponEntry
            case .hostVideo: return now.hostVideo != asked.hostVideo
            case .participantVideo: return now.participantVideo != asked.participantVideo
            case .passcode: return invite.passcode.isEmpty ? !invite.hasPasscode : invite.passcode != asked.passcode
            }
        }
    }

    /// The one sentence under the form when Zoom kept something. Names the
    /// setting; the waiting room refused for want of a passcode keeps its own words.
    static func keptSentence(_ kept: [MeetingSetting], waitingRoom: PersonalRoomSettingsRules.Outcome?) -> String? {
        guard !kept.isEmpty else { return nil }
        if kept == [.waitingRoom], waitingRoom == .keptOnNeedsPasscode {
            return PersonalRoomSettingsRules.sentence(.keptOnNeedsPasscode)
        }
        if kept.count == 1 {
            return "Zoom kept \u{201C}\(kept[0].label)\u{201D} as it was. Your Zoom account may lock it; check with your Zoom admin."
        }
        return "Zoom kept these as they were: \(kept.map(\.label).joined(separator: ", ")). Your Zoom account may lock them; check with your Zoom admin."
    }
}

/// What GET /meetings/{id} gives an edit sheet: the editable request (settings,
/// and for a scheduled meeting name and time) and the invite.
struct MeetingEditLoad {
    var request: NewMeetingRequest
    var invite: MeetingInvite

    init(request: NewMeetingRequest, invite: MeetingInvite) {
        self.request = request
        self.invite = invite
    }

    init(json: [String: Any]) {
        request = NewMeetingRequest.parse(json)
        invite = MeetingInvite.read(json)
    }
}
