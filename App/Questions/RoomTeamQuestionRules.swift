//
//  RoomTeamQuestionRules.swift
//  Greenroom Rooms
//
//  A question the room's own team wrote (the host on the Mac, an Operator or a Moderator on the web). With no name
//  typed it has no name line anywhere an audience or a shared page looks: the team alone reads who added it. Pure.
//

import Foundation

enum RoomTeamQuestionRules {
    /// Who the Mac itself is called in `AudienceQuestion.author`.
    static let you = "you"

    static func byTeam(_ q: AudienceQuestion) -> Bool { !q.team.isEmpty || !q.author.isEmpty || !q.addedBy.isEmpty }

    /// Nobody is named where others look: not "Someone asks", and not the helper's own name.
    static func noAskerLine(_ q: AudienceQuestion) -> Bool { q.name.isEmpty && byTeam(q) }

    /// Who added it, as the team reads it: "you", or a helper's name. Nil for the audience's own.
    static func addedBy(_ q: AudienceQuestion) -> String? {
        guard byTeam(q) else { return nil }
        if q.author == QuestionsRules.hostAuthor { return you }
        if !q.author.isEmpty { return q.author }
        if !q.addedBy.isEmpty { return q.addedBy.components(separatedBy: " \u{00B7} ")[0] }
        return q.team == "host" ? you : "a helper"
    }

    /// The name the lists and the screens read: the typed one; none for the team's own; "someone" for a phone with none.
    static func asker(_ q: AudienceQuestion) -> String {
        if !q.name.isEmpty { return q.name }
        return byTeam(q) ? "" : "someone"
    }

    /// A room's recording names the asker alone, so the log never holds who typed the words.
    static func unsigned(_ events: [QuestionLogEvent], room: Bool) -> [QuestionLogEvent] {
        guard room else { return events }
        return events.map { event in
            var e = event
            if e.event == .asked { e.by = nil }
            return e
        }
    }
}
