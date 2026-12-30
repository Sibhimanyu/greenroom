//
//  RoomHelperCodeRules.swift
//  Greenroom Rooms
//
//  A moderator or operator who comes with the room's helper code and asks to join: what the service says of the code
//  and who is asking, what the Mac sends back, and the words (plans/rooms/reports/d26-helper-code.md). A yes gives live
//  control of the room and nothing else; their email is read for the door's card and goes nowhere. Foundation only.
//

import Foundation

/// Someone asking to help, as the service has it.
struct RoomHelperAsk: Equatable {
    var person: String
    var ask: String
    var name: String
    var email: String
    /// The role their page asked for: it only marks which button comes first.
    var want: RoomRole?
    /// With the code and no account. They can be let in as either role.
    var guest = false
}

/// Someone told yes who has no seat yet.
struct RoomHelperJoining: Equatable, Identifiable {
    var person: String
    var ask: String
    var name: String
    var email: String
    var role: RoomRole
    var guest = false
    /// Of somebody away who came by a one-person link.
    var ref: String? = nil
    var id: String { person }
    var who: String { name.isEmpty ? email : name }
}

/// Someone taken out, or twice told "Not now": they cannot ask again until the host lets them.
struct RoomHelperBarred: Equatable, Identifiable {
    var person: String
    var name: String
    var email: String
    var id: String { person }
    var who: String { name.isEmpty ? email : name }
}

/// The room's one helper code, and who is at its door.
struct RoomHelperCode: Equatable {
    var code: String
    var link: String
    var asks: [RoomHelperAsk] = []
    var joining: [RoomHelperJoining] = []
    /// Let in, and away for now: they have no seat, and the yes holds until it is removed or the room closes.
    var away: [RoomHelperJoining] = []
    /// Asks whose yes could not be carried out: their card is back.
    var failed: Set<String> = []
    /// A new code has been asked for and not yet taken.
    var changing = false
    var removed: [RoomHelperBarred] = []
    var operatorFree = true
    var seen = ""
    /// Those in the call picked to help, and the link the last pick made.
    var picks: [RoomPick] = []
    var picked: RoomPickedLink? = nil

    /// Where the code is typed: the home page of the link's address.
    var shownJoining: [RoomHelperJoining] { joining.filter { !failed.contains($0.ask) } }

    var address: String {
        guard let url = URL(string: link), let host = url.host else { return link }
        return url.port.map { "\(host):\($0)" } ?? host
    }

    /// The Operator page's link and code to scan say which role they came for. The six digits are the same.
    func link(for role: RoomRole) -> String { role == .operatorRole ? link + "&as=operator" : link }
}

/// What the door's card offers for someone asking to help.
struct RoomKnockHelper: Equatable {
    var want: RoomRole?
    var operatorFree = true
    var failed = false
    var guest = false

    /// Always in this order, whichever they asked for; no Operator when both places are taken.
    var roles: [RoomRole] {
        guard operatorFree else { return [.moderator] }
        return [.moderator, .operatorRole]
    }
}

enum RoomHelperCodeRules {
    static let path = "/api/rooms/helpers"
    static let knockStart = "door:"

    static let notSignedIn = "Not signed in"
    static let newCode = "New code"
    static let getting = "Getting the code\u{2026}"
    static let notNow = "Couldn\u{2019}t get the code. Trying again."
    static let webIsOff = "To invite by code, turn on Control from the web in Room settings."
    /// What stands where the code goes until there is one.
    enum Gap: Equatable { case getting, failed(String), said(String) }
    static func gap(why: String?) -> Gap {
        switch why {
        case nil, getting?: return .getting
        case notNow?: return .failed(notNow)
        case let other?: return .said(other)
        }
    }

    static let letBack = "Let them ask again"
    static let removedHeader = "Removed"

    static func wants(_ name: String) -> String { "\(name) wants to help" }
    static let joining = "Joining\u{2026}"
    static let oldCodeStillWorks = "The old code still works until Greenroom can reach the service."
    static let placesTaken = "Both places are taken."
    static let couldNotLetIn = "Couldn\u{2019}t be let in. Try again."
    static func line(address: String) -> String { "They type the code at \(address) or scan it. No account needed." }

    // MARK: The knock

    /// The card's id names the ask, so a card drawn for an earlier ask never answers a later one.
    static func knockID(_ ask: RoomHelperAsk) -> String { knockStart + ask.person + ":" + ask.ask }

    static func parts(of knock: String) -> (person: String, ask: String)? {
        guard knock.hasPrefix(knockStart) else { return nil }
        let both = knock.dropFirst(knockStart.count).split(separator: ":", maxSplits: 1).map(String.init)
        return both.count == 2 ? (both[0], both[1]) : nil
    }

    static func knocks(_ code: RoomHelperCode?, runTaken: String?) -> [RoomKnock] {
        guard let code else { return [] }
        let operatorFree = code.operatorFree && runTaken == nil
        func knock(_ ask: RoomHelperAsk, operatorFree: Bool) -> RoomKnock {
            let name = ask.name.isEmpty ? ask.email : ask.name, failed = code.failed.contains(ask.ask)
            return RoomKnock(id: knockID(ask), name: name,
                             detail: failed ? couldNotLetIn : ask.guest ? notSignedIn : ask.email,
                             helper: RoomKnockHelper(want: ask.want, operatorFree: operatorFree, failed: failed,
                                                     guest: ask.guest))
        }
        // A yes that could not be carried out comes back as a card. An operator already holds their own place.
        let back = code.joining.filter { code.failed.contains($0.ask) }.map {
            knock(RoomHelperAsk(person: $0.person, ask: $0.ask, name: $0.name, email: $0.email, want: $0.role, guest: $0.guest),
                  operatorFree: operatorFree || ($0.role == .operatorRole && runTaken == nil))
        }
        return code.asks.map { knock($0, operatorFree: operatorFree) } + back
    }

    // MARK: The wire

    static func listing(_ data: Data) -> RoomHelperCode? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], o["ok"] as? Bool == true,
              let code = o["code"] as? String, !code.isEmpty, let link = o["link"] as? String, !link.isEmpty
        else { return nil }
        func text(_ row: [String: Any], _ key: String) -> String { row[key] as? String ?? "" }
        let asks = (o["asks"] as? [[String: Any]] ?? []).compactMap { row -> RoomHelperAsk? in
            let person = text(row, "person"), ask = text(row, "ask")
            guard !person.isEmpty, !ask.isEmpty, !person.contains(":") else { return nil }
            let want = text(row, "want")
            return RoomHelperAsk(person: person, ask: ask, name: text(row, "name"), email: text(row, "email"),
                                 want: want == "operator" ? .operatorRole : want == "moderator" ? .moderator : nil,
                                 guest: row["guest"] as? Bool == true)
        }
        let removed = (o["removed"] as? [[String: Any]] ?? []).compactMap { row -> RoomHelperBarred? in
            let person = text(row, "person")
            guard !person.isEmpty else { return nil }
            return RoomHelperBarred(person: person, name: text(row, "name"), email: text(row, "email"))
        }
        let seats = { (key: String) in (o[key] as? [[String: Any]] ?? []).compactMap { row -> RoomHelperJoining? in
            let person = text(row, "person"), ask = text(row, "ask")
            guard !person.isEmpty, !ask.isEmpty, !person.contains(":") else { return nil }
            return RoomHelperJoining(person: person, ask: ask, name: text(row, "name"), email: text(row, "email"),
                                     role: text(row, "role") == "operator" ? .operatorRole : .moderator,
                                     guest: row["guest"] as? Bool == true, ref: row["ref"] as? String)
        } }
        let picks = (o["picks"] as? [[String: Any]] ?? []).compactMap { row -> RoomPick? in
            let ref = text(row, "ref"), crewID = text(row, "crewId")
            guard !ref.isEmpty else { return nil }
            return RoomPick(ref: ref, name: text(row, "name"), role: text(row, "role") == "operator" ? .operatorRole : .moderator,
                            isIn: text(row, "state") == "in", crewID: crewID.isEmpty ? nil : crewID)
        }
        let picked = (o["picked"] as? [String: Any]).flatMap { row -> RoomPickedLink? in
            let ref = text(row, "ref"), link = text(row, "link")
            return ref.isEmpty || link.isEmpty ? nil : RoomPickedLink(ref: ref, link: link)
        }
        return RoomHelperCode(code: code, link: link, asks: asks, joining: seats("joining"), away: seats("away"), removed: removed,
                              operatorFree: o["operatorFree"] as? Bool ?? false, seen: o["seen"] as? String ?? "",
                              picks: picks, picked: picked)
    }

    enum Command: Equatable {
        /// `role` nil: Not now.
        case answer(person: String, ask: String, role: RoomRole?)
        case newCode
        case letBack(String)
        /// Remove on someone still joining, or away.
        case cancel(String)
        /// A link for somebody in the call, and taking one back.
        case pick(ref: String, name: String, role: RoomRole)
        case unpick(String)
    }

    static func body(room: String, seen: String?, command: Command?) -> Data {
        var o: [String: Any] = ["room": room]
        switch command {
        case nil: if let seen, !seen.isEmpty { o["seen"] = seen }
        case .answer(let person, let ask, let role)?:
            o["answer"] = ["person": person, "ask": ask, "role": role?.rawValue ?? "no"]
        case .newCode?: o["newCode"] = true
        case .letBack(let person)?: o["letBack"] = person
        case .cancel(let person)?: o["cancel"] = person
        case .pick(let ref, let name, let role)?: o["pick"] = ["ref": ref, "name": name, "role": role.rawValue]
        case .unpick(let ref)?: o["unpick"] = ref
        }
        return (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])) ?? Data()
    }
}
