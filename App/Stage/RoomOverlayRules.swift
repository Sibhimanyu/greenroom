//
//  RoomOverlayRules.swift
//  Greenroom Rooms
//
//  The join card and the shown question of a room (day 29): what is laid over each finished picture. The one owner of
//  that decision. `RoomOverlay` is the only thing that puts a card on a picture in a room, on the audience screen and
//  on the pictures that are recorded, sent to a call and shown to you alike. Pure.
//

import Foundation

enum RoomOverlayRules {
    struct Facts: Equatable {
        /// "Show join card" is on.
        var askedJoin = false
        var questionsOn = false
        /// This Mac draws the audience screen. A presenter\u{2019}s laptop that has it draws its own page.
        var screenUp = false
        /// A presenter\u{2019}s laptop has the audience screen, is on it, and its page draws these cards.
        var laptopDraws = false
        /// Nil: there is no code to show.
        var join: StageCards.Join?
        /// The question the host shows.
        var question: StageCards.Question?
        /// The page already says it: in its own layout, or on the picture it is made of.
        var layoutShowsQuestion = false
        /// The ground word of the layout on the screen (`RoomGround`); nil: the room\u{2019}s sand.
        var ground: String?
    }

    struct Show: Equatable {
        var join: StageCards.Join?
        var question: StageCards.Question?
        /// The join card stands to the side: the question the layout itself shows is behind it otherwise.
        var aside = false
        /// What is behind the picture where it moves down for the question.
        var ground: String?
        var isEmpty: Bool { join == nil && question == nil }
    }

    /// The switch is offered only where a press would show something.
    static func canShowJoin(_ f: Facts) -> Bool { f.questionsOn && (f.screenUp || f.laptopDraws) && f.join != nil }

    /// Questions went off or the screen closed: the switch goes off with them. A code still on its way does not.
    static func switchTurnsOff(_ f: Facts) -> Bool {
        f.askedJoin && !(f.questionsOn && (f.screenUp || f.laptopDraws))
    }

    static func show(_ f: Facts) -> Show {
        guard f.screenUp else { return Show() }
        var out = Show()
        out.ground = f.ground
        if f.askedJoin && canShowJoin(f) { out.join = f.join }
        if !f.layoutShowsQuestion { out.question = f.question }
        out.aside = out.join != nil && f.layoutShowsQuestion && f.question != nil
        return out
    }

    /// What the laptop\u{2019}s own page draws over the screen it shows. It has no layout, so no place of its own for a
    /// question: the shown one is always on it. Empty where no laptop draws.
    static func laptop(_ f: Facts) -> Show {
        guard f.laptopDraws else { return Show() }
        var out = Show()
        out.ground = f.ground
        if f.askedJoin && canShowJoin(f) { out.join = f.join }
        out.question = f.question
        return out
    }

    /// False takes the join card out of the recording, and only out of it: the screen, the call and your view keep it.
    static var joinCardInRecording = true

    /// What every finished picture carries: the recording, what a call is sent (your video, One picture, the share) and
    /// your own view. The cards of the audience screen, whether or not that screen is up. A layout with a place of its
    /// own for the question leaves it out as it draws (`RoomOverlay.over`).
    static func picture(_ f: Facts) -> Show {
        var out = Show()
        out.ground = f.ground
        if f.askedJoin && canShowJoin(f) { out.join = f.join }
        out.question = f.question
        return out
    }

    /// Whether the page under the overlay already says the shown question, so it is never there twice.
    /// `takesPage`: the question is the page. `ownHolds`: an own layout has a question or a question list.
    /// `innerHolds`: a finished picture inside the page (the recording\u{2019}s, the room\u{2019}s) has a part for it.
    static func layoutShowsQuestion(lit: Set<RoomAudiencePart>, takesPage: Bool, ownHolds: Bool,
                                    innerHolds: (recording: Bool, room: Bool) = (false, false)) -> Bool {
        takesPage || ownHolds || lit.contains(.questions)
            || (lit.contains(.recording) && innerHolds.recording) || (lit.contains(.room) && innerHolds.room)
    }
}

extension StageControlWords {
    /// The cards a laptop\u{2019}s page draws over its screen; a missing one is gone. `ground` is behind the picture where it
    /// moves down for the question.
    static func cards(_ show: RoomOverlayRules.Show) -> String {
        json(["type": "cards",
              "question": show.question.map(PresenterRules.questionCard) as Any? ?? NSNull(),
              "join": show.join.map(PresenterRules.joinCard) as Any? ?? NSNull(),
              "ground": String(format: "#%06X", RoomGround(word: show.ground).hex ?? 0xF5F2EC)])
    }
}
