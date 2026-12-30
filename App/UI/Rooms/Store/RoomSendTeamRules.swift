//
//  RoomSendTeamRules.swift
//  Greenroom Rooms
//
//  Send suggests the people who helped in the room (plans/rooms/briefs/day-27-team-suggestions.md): the service's
//  answer, who still gets a row, and their place in the email field's suggestions. Pure. Nothing is shared here.
//

import Foundation

enum RoomSendTeamRules {
    static let heading = "Your team in this room"
    static let send = "Send"
    static let sendAll = "Send to all"

    /// `GET /api/library/sessions/<id>/team`. A role it does not know, or a row with no address, is left out.
    static func parse(_ data: Data) -> [RoomSend.Teammate] {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let rows = o["team"] as? [[String: Any]] else { return [] }
        var seen = Set<String>()
        return rows.prefix(20).compactMap { row in
            guard let email = row["email"] as? String, email.contains("@"), seen.insert(email.lowercased()).inserted,
                  let role = row["role"] as? String, ["operator", "moderator", "presenter"].contains(role) else { return nil }
            let name = (row["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return RoomSend.Teammate(email: email, name: name.isEmpty ? email : name, role: role.capitalized,
                                     has: row["has"] as? Bool == true)
        }
    }

    /// The team first, those the typing matches, then what was found without them. With nothing typed no list
    /// opens at all, so it never covers the team's own rows.
    static func rows(team: [RoomSend.Teammate], found: [PeopleFieldRules.Row], token: String,
                     exclude: [String]) -> [PeopleFieldRules.Row] {
        guard !team.isEmpty else { return found }
        let typed = token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !typed.isEmpty else { return [] }
        let skip = Set(exclude.map { $0.lowercased() })
        let mine = team.filter { mate in
            !skip.contains(mate.id) && (mate.id.hasPrefix(typed) || mate.name.lowercased().hasPrefix(typed)
                || mate.name.lowercased().split(separator: " ").contains { $0.hasPrefix(typed) })
        }
        let listed = Set(mine.map(\.id))
        let rest = found.filter {
            switch $0 {
            case .person(let person): return !listed.contains(person.id)
            case .add(let email): return !listed.contains(email.lowercased())
            default: return true
            }
        }
        let first = mine.map { PeopleFieldRules.Row.person(PersonSuggestion(email: $0.email, name: $0.name, recent: false)) }
        return Array((first + rest).prefix(PeopleFieldRules.maxRows))
    }
}

extension RoomSend {
    /// Those not given access yet, nor waiting for it: each has a row.
    var teamToSend: [Teammate] {
        let listed = Set(people.map { $0.email.lowercased() })
        return team.filter { !$0.has && !listed.contains($0.id) }
    }
}
