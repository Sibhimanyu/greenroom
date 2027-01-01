//
//  RoomPeopleValues.swift
//  Greenroom Rooms
//
//  A person in the room, what can be done to them, and someone at the door.
//
import Foundation

/// What can be done to a person, when a store says (nil: the whole list of the mockups).
enum RoomPersonMenu: Equatable {
    case showScreen, useCamera, stopCamera, makeOperator, makeModerator, mute, showOnly, remove, turnMicOn, turnMicOff, message, stopSharing
    case sendLinkAgain, takeBack, makeParticipant, stopShowing
    case askUnmute, stopVideo, askVideo, lowerHand
    var title: String {
        switch self {
        case .showScreen: return "Show their screen"
        case .useCamera: return "Use this camera"
        case .stopCamera: return "Stop using this camera"
        case .makeOperator: return "Make operator"
        case .makeModerator: return "Make moderator"
        case .mute: return "Mute"
        case .showOnly: return "Record only them"
        case .message: return "Send a message"
        case .turnMicOn: return "Turn their microphone on"
        case .turnMicOff: return "Turn their microphone off"
        case .stopSharing: return "Stop sharing"
        case .stopShowing: return "Stop showing"
        case .remove: return "Remove from the room"
        case .sendLinkAgain: return "Send the link again"
        case .takeBack: return "Take it back"
        case .makeParticipant: return "Make participant again"
        case .askUnmute: return "Ask to unmute"
        case .stopVideo: return "Turn off camera"
        case .askVideo: return "Ask to turn on camera"
        case .lowerHand: return RoomHandWords.lower
        }
    }
}

extension RoomPersonMenu {
    /// Sound then camera, by how somebody in the call is now. No sound joined: nothing to ask about it.
    static func devices(hasSound: Bool, muted: Bool, cameraOn: Bool) -> [RoomPersonMenu] {
        (hasSound ? [muted ? .askUnmute : .mute] : []) + [cameraOn ? .stopVideo : .askVideo]
    }

    /// The line said after asking somebody, by whether the call took it. Nil: nothing to say.
    func said(_ name: String, done: Bool) -> String? {
        let first = RoomsWords.firstWord(name) ?? name
        switch self {
        case .askUnmute: return done ? "Asked \(first) to unmute" : "Couldn\u{2019}t ask \(first) to unmute."
        case .stopVideo:
            return done ? "Turned off \(first)\u{2019}s camera" : "Couldn\u{2019}t turn off \(first)\u{2019}s camera."
        case .askVideo:
            return done ? "Asked \(first) to turn on their camera" : "Couldn\u{2019}t ask \(first) to turn on their camera."
        case .lowerHand: return done ? nil : "Couldn\u{2019}t lower \(first)\u{2019}s hand."
        default: return nil
        }
    }
}

/// The card open in the popped-out Participants window: its own, never the one beside the picture.
@MainActor final class RoomWindowCard {
    private(set) var person: String?
    /// The window it is in: the card\u{2019}s X closes that one.
    var panel = RoomPanel.people
    /// The room draws again.
    var changed: () -> Void = {}

    /// The room's model as the window draws it. Somebody who has left takes their card with them.
    func model(_ room: RoomModel) -> RoomModel {
        var made = room
        made.personOpen = person
        if made.openPerson == nil {
            person = nil
            made.personOpen = nil
        }
        return made
    }

    /// Opening and Back stay in the window; the card's X closes the window.
    func actions(_ base: RoomActions, room: RoomModel) -> RoomActions {
        var made = base
        made.openPerson = { [weak self] in self?.show($0) }
        made.closePerson = { [weak self] in self?.show(nil) }
        let panel = panel
        made.closeCard = { [weak self] in
            self?.forget()
            base.closeWindow(panel, in: room)
        }
        return made
    }

    func forget() { person = nil }

    private func show(_ id: String?) {
        person = id
        changed()
    }
}

/// A presenter's computer sound, there only while their laptop sends some.
struct RoomPersonSound: Equatable {
    /// By you, or by itself (`echo`).
    var muted = false
    var volume: Float = 1
    /// It has the call in it.
    var echo = false
}

/// The two tiers. A participant is in the room as a person: you, the call's people, guests by the room's link.
/// The team is what you handle yourself, apart from the call, which never knows of it.
enum RoomTier: Equatable { case participant, team }

/// Somebody away. `role`: Moderator or Operator; nil for a presenter. `ref`: the one-person link that brought them.
struct RoomPersonAway: Equatable {
    var role: RoomRole? = nil
    var ref: String? = nil
}

struct RoomPerson: Identifiable, Equatable {
    /// How they came in, which decides what they may do.
    enum Pass: String { case stage, crew }
    var id: String
    var name: String
    var tint: RoomTint
    var pass: Pass = .stage
    /// "This Mac", "Participant", "Presenter", "Moderator", "Operator", "Phone", "Showing their screen".
    var place: String
    var isYou = false
    var isRemote = false
    /// Your own gear, such as a paired phone.
    var isYourDevice = false
    /// It is your second camera, with a tile of its own in the room\u{2019}s picture.
    var isSecondCamera = false
    var micOn = true
    var cameraOn = true
    var isSharing = false
    var menu: [RoomPersonMenu]? = nil
    /// Why this person can\u{2019}t be made an operator.
    var runTaken: String? = nil
    /// Somebody in the call who may be, or is, a moderator or operator too (`RoomPickRules`).
    var presence: RoomPersonPresence? = nil
    var sound: RoomPersonSound? = nil
    /// Their picture, when there may be one (`RoomFaceRules`).
    var face: RoomFace? = nil
    /// Their emoji, for the three seconds it is up; their place among the raised hands, 1 first.
    var reaction: String? = nil
    var hand: Int? = nil
    /// Let in, and not here now: listed so they can be removed, never counted or offered anything else.
    var away: RoomPersonAway? = nil
    /// Written by `RoomPressWaits`: what was pressed for them and is not done yet, and why the last one did not work.
    var waits: [RoomWaitSign] = []
    var problem: String? = nil
    var isAway: Bool { away != nil }
    var isCrew: Bool { pass == .crew }
    /// The one owner of the split: a moderator or operator, a presenter, your own phone or camera. Somebody in the
    /// room who was also given a role stays a participant.
    var tier: RoomTier { isCrew || id.hasPrefix("laptop:") || isYourDevice || isSecondCamera ? .team : .participant }
    func unavailable(_ entry: RoomPersonMenu) -> String? { entry == .makeOperator ? runTaken : nil }
    /// The press of the same kind of thing that is still going, if there is one.
    func wait(for entry: RoomPersonMenu) -> RoomWaitSign? {
        let group = entry == .sendLinkAgain ? .role : RoomWaitKind(entry)?.group
        return waits.first { $0.kind.group == group }
    }

    /// An operator: may record and see to the audience screen and questions. A participant is offered both roles.
    var canRun: Bool { menu?.contains(.makeModerator) == true && menu?.contains(.makeOperator) != true }
    /// Moderator or Operator: a helper's row, or a participant with their page open.
    var helperRole: RoomRole? { if let away { return away.role }; return isCrew ? (canRun ? .operatorRole : .moderator) : presence?.role }
    /// The card's buttons: a role held is its switch, not a button.
    var cardEntries: [RoomPersonMenu] {
        (menu ?? []).filter { helperRole == nil || ($0 != .makeOperator && $0 != .makeModerator) }
    }

    func cardTitle(_ entry: RoomPersonMenu) -> String {
        let first = RoomsWords.firstWord(name) ?? name
        switch entry {
        case .mute: return "Mute \(first)"
        case .showOnly: return "Record only \(first)"
        case .askUnmute: return "Ask \(first) to unmute"
        case .stopVideo: return "Turn off \(first)\u{2019}s camera"
        case .askVideo: return "Ask \(first) to turn on their camera"
        // Your own phone is not somebody to ask.
        case .turnMicOn where isYourDevice: return "Turn its microphone on"
        case .turnMicOff where isYourDevice: return "Turn its microphone off"
        case .remove: return isYourDevice ? "Remove" : entry.title
        default: return entry.title
        }
    }
    /// Two capitals for the square, such as "MA".
    var initials: String { FaceTile.initials(name) }
}

/// Someone at the door.
struct RoomKnock: Identifiable, Equatable {
    var id: String
    var name: String
    var detail: String
    /// Turned away, or removed, earlier in this room: asked about by name, never let in with the rest.
    var wasTurnedAway = false
    /// Someone who came with the helper code: the card asks which role, not "Let in".
    var helper: RoomKnockHelper? = nil
    var face: RoomFace? = nil
    /// Written by `RoomLettingIn`: "Let in" was pressed and they are still at the door.
    var lettingIn = false
    /// Why the last "Let in" or "Turn away" did not work.
    var problem: String? = nil
    /// Written by `RoomPressWaits`: "Turn away" was pressed and they are still at the door.
    var turningAway: RoomWaitSign? = nil
}

extension RoomModel {
    /// The call is open and you are the only one on the list: not with a presenter, a moderator or anybody at the door.
    var nobodyHasJoined: Bool {
        callIsOpen && knocks.isEmpty && !hasHelperHere && !(onStage + crew).contains { !$0.isYou && !$0.isYourDevice && !$0.isAway }
    }

    /// A moderator or operator who can be written to: company for the chat, never for the call\u{2019}s own things.
    var hasHelperHere: Bool { people.contains { $0.isCrew && $0.menu?.contains(.message) == true } }
    /// Your phone as a camera, with somebody holding it to write to.
    var hasPhoneToWriteTo: Bool { people.contains { $0.isYourDevice && !$0.isCrew && $0.menu?.contains(.message) == true } }
}

extension RoomPerson {
    /// What their row shows. The team has only what its role has: never a struck-through mic or camera for something
    /// that is not there.
    var hasCamera: Bool { tier == .participant }
    /// Of the team, only your own phone has a microphone, where it can be turned on or off.
    var hasMic: Bool {
        tier == .participant || menu?.contains { [.turnMicOn, .turnMicOff, .mute, .askUnmute].contains($0) } == true
    }
    /// The team's order: presenters, your own cameras, moderators, operators.
    var teamRank: Int {
        if id.hasPrefix("laptop:") { return 0 }
        if isYourDevice || isSecondCamera { return 1 }
        return helperRole == .operatorRole ? 3 : 2
    }
}
