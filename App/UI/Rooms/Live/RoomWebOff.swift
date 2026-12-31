//
//  RoomWebOff.swift
//  Greenroom Rooms
//
//  What "Control from the web", switched off, leaves running: nothing of the room is sent for the web, and what was
//  made only for the web ends. What also serves invited helpers or a presenter\u{2019}s laptop carries on for them.
//  Pure. Tests: `Tests/RoomWebOffTests.swift`.
//

import Foundation

enum RoomWebOff {
    /// Sent with the close of what was made only for the web: the room is still open, and the pages say the web was
    /// turned off, not that the meeting ended.
    static let closeReason = "web_off"

    enum Ending: Equatable {
        /// Nothing to end, or invited helpers are served by it.
        case keep
        /// The session stays for the laptop or the audience\u{2019}s questions; the helpers\u{2019} side is let go.
        case letCrewGo
        /// Made only for the web: it ends.
        case end
    }

    /// Somebody was invited by email: in the room, or with an invite still good. A helper who came by the code is
    /// not one (the service puts them out with the room\u{2019}s goodbye).
    static func helpersInvited(people: [CoHostRules.Person], inviteStates: [String]) -> Bool {
        people.contains { !$0.isOwner && !$0.isDoor } || inviteStates.contains { $0 != "revoked" && $0 != "cancelled" }
    }

    /// Whether the snapshot carries the room (people, names at the door, chat).
    static func sends(switchOn: Bool, helpersInvited: Bool) -> Bool { switchOn || helpersInvited }

    static func ending(madeForWeb: Bool, helpersInvited: Bool, laptopAsked: Bool, questionsOn: Bool) -> Ending {
        guard madeForWeb, !helpersInvited else { return .keep }
        return laptopAsked || questionsOn ? .letCrewGo : .end
    }
}
