//
//  RoomSeenRules.swift
//  Greenroom Rooms
//
//  "Glass is only you, solid is everyone": whether a popped-out window of ours is in the picture of your screen,
//  what its pill says, and what it leaves out while others see it. Pure; `Live/RoomShareSeen` keeps the choice.
//

import Foundation

enum RoomSeenState: Equatable {
    case onlyYou, everyone
    /// Pressed, and the capture has not yet said it has the window.
    case showing
    /// Taken off, and the capture may still have it.
    case hiding
    /// Still there after `RoomSeenRules.patience`.
    case stillShowing
}

/// The share as the windows need it.
struct RoomSeenShare: Equatable {
    var sharing = false
    /// A whole display: the only share a window of ours can be let into.
    var wholeDisplay = false
    var goingOut = false
    /// Which display is shared (the one asked for and the one on air): another one is a new share.
    var display = ""
    var offered: Bool { sharing && wholeDisplay && goingOut }
    /// That display is the one being shared, or is about to be.
    func shows(display id: String) -> Bool {
        sharing && wholeDisplay && self.display.split(separator: "|").contains(Substring(id))
    }
}

/// How one window is drawn.
struct RoomSeenLook: Equatable {
    var pill: RoomSeenState? = nil
    var glass = false
    /// Others may have it in their picture: its controls and honey edge leave the window for a sheet of their own,
    /// and what is only yours leaves the page.
    var out = false
}

enum RoomSeenRules {
    /// The window draws itself without its controls before it goes on the list.
    static let before: TimeInterval = 0.25
    /// Frames already on their way once the capture has confirmed a window is gone.
    static let settle: TimeInterval = 0.5
    /// How long "Hiding\u{2026}" is said before it says the window is still showing.
    static let patience: TimeInterval = 5

    /// One window and the capture: `lets` it is confirmed in the picture, `held` it is or may be (or was until a
    /// moment ago), `late` it was taken off `patience` ago and is held still.
    struct Facts: Equatable {
        var offers = true
        var chosen = false
        var lets = false
        var held = false
        var late = false
    }

    static func look(_ share: RoomSeenShare, _ facts: Facts) -> RoomSeenLook {
        guard facts.offers else { return RoomSeenLook(glass: share.sharing) }
        let pill: RoomSeenState?
        if facts.chosen { pill = facts.lets ? .everyone : .showing }
        else if facts.held { pill = facts.late ? .stillShowing : .hiding }
        else { pill = share.offered ? .onlyYou : nil }
        // Never glass, and never "Only you", while others may have it.
        let out = facts.chosen || facts.held
        return RoomSeenLook(pill: pill, glass: share.sharing && !out, out: out)
    }

    static let onlyYou = "Only you"
    static let showEveryone = "Show everyone"
    static let everyone = "Everyone sees this"
    static let hide = "Hide"
    static let showing = "Showing\u{2026}"
    static let hiding = "Hiding\u{2026}"
    static let stillShowing = "Still showing"
    static let tryAgain = "Try again"
    /// Every word the pill can say: it is as wide as the longest, so nothing moves under the pointer.
    static let allWords = [onlyYou, showEveryone, everyone, hide, showing, hiding, stillShowing, tryAgain]

    /// `pointed`: under the pointer or with the keyboard, it says what a press does.
    static func words(_ state: RoomSeenState, pointed: Bool) -> String {
        switch state {
        case .onlyYou: return pointed ? showEveryone : onlyYou
        case .everyone: return pointed ? hide : everyone
        case .showing: return pointed ? hide : showing
        case .hiding: return hiding
        case .stillShowing: return pointed ? tryAgain : stillShowing
        }
    }

    static func spokenValue(_ state: RoomSeenState) -> String { words(state, pointed: false) }

    /// The sheets over a shown window are up only while the window itself is, and not while it is dragged or
    /// resized: they follow it, so they would trail behind.
    static func overlayShows(visible: Bool, miniaturized: Bool, dragging: Bool) -> Bool {
        visible && !miniaturized && !dragging
    }

    // MARK: What leaves a window others see

    /// The chat with only what is known to have gone to everyone: no other line or quote of one, no way to write to
    /// one person, no word that names one.
    static func forEveryone(_ model: RoomModel) -> RoomModel {
        var m = model
        m.chat = RoomOpenChat.lines(model.chat).map(RoomChatRules.said)
        var panel = model.chatPanel
        panel.to = nil
        panel.people = []
        panel.conversations = []
        panel.preview = nil
        panel.previewWith = nil
        panel.unread = panel.unreadEveryone
        if let reply = panel.replyingTo, !m.chat.contains(where: { $0.id == reply.id }) { panel.replyingTo = nil }
        if let problem = panel.problem, problem != RoomChatRules.notSentWords {
            panel.problem = nil
        }
        m.chatPanel = panel
        RoomFaceRules.none(&m)
        return m
    }
}

extension RoomSeenRules {
    /// The participants with only who is here: the team, who waits, who was invited and what can be done with somebody
    /// are for the host alone.
    static func listForEveryone(_ model: RoomModel) -> RoomModel {
        var m = model
        (m.knocks, m.waiting, m.invited, m.callIsOpen, m.callMutable) = ([], [], [], false, false)
        m.mutingEveryone = nil
        m.people = model.participants.map {
            var person = $0
            // Not how an invitation to help stands.
            if !person.isYou && !RoomRole.allCases.map(\.word).contains(person.place) {
                person.place = (person.helperRole ?? .participant).word
            }
            person.menu = nil
            person.face = nil
            (person.waits, person.problem) = ([], nil)
            return person
        }
        return m
    }
}

/// What the people on your second display draw.
struct RoomPeopleWindowContent: Equatable {
    var people: [RoomPeopleScreenPerson] = []
    /// Everybody here (`RoomModel.counted`), those with no face included.
    var count = 0
    /// Who can be acted on from a face, by their id. The host\u{2019}s own window only.
    var roster: [String: RoomPerson] = [:]
    var door: RoomKnock? = nil
    var doorWaits = false
    var doors: [RoomKnock]? = nil
    var comesStraightIn = false
}
