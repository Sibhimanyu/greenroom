//
//  RoomPickRules.swift
//  Greenroom Rooms
//
//  Somebody in the call made a Moderator or an Operator (day-27-make-a-helper): what the service says of each pick, where
//  that person is (the call, their page or both) and the one role they have, what their row offers, and the words. A person
//  is known by `ref`, never by name: two people with one name are two. Foundation only, so the tests drive it.
//

import CryptoKit
import Foundation

/// One pick, as the service lists it.
struct RoomPick: Equatable {
    var ref: String
    var name: String
    var role: RoomRole
    /// Somebody has opened the link and holds the seat. Else it is only sent.
    var isIn = false
    var crewID: String? = nil
    /// Seen in during this opening. The service says "sent" again once they leave; this tells the two apart.
    var wasIn = false
}

/// The link made by the last press.
struct RoomPickedLink: Equatable {
    var ref: String
    var link: String
}

/// A seat in the room as the crew list has it (never the owner\u{2019}s own page).
struct RoomPickSeat: Equatable {
    var id: String
    var connected = true
    var isOperator = false
    /// Their page is on their screen. A page that does not say counts as in view (day-29-where-a-line-goes).
    var inView = true
}

/// Where one person is connected and their one role: rows, chat and menus all read this.
struct RoomPersonPresence: Equatable {
    enum Where: Equatable { case call, page, both }

    var ref: String
    /// Their row in the call: "zoom:7" or "direct:<key>".
    var callID: String? = nil
    /// Their seat on the page.
    var crewID: String? = nil
    var pageOpen = false
    /// And on their screen, as far as their browser says.
    var inView = false
    /// Their role while the page is open; nil for a participant.
    var role: RoomRole? = nil
    /// A link is out and not opened yet.
    var sent: RoomRole? = nil
    /// The service has a pick for them.
    var picked = false

    var place: Where { callID == nil ? .page : pageOpen ? .both : .call }
}

enum RoomPickRules {

    // MARK: Who

    /// The same for as long as the meeting lasts, so a rejoin is the same person. The user id only when Zoom gives no other.
    static func ref(persistentID: String?, userID: UInt32) -> String {
        guard let persistentID, !persistentID.isEmpty else { return "u\(userID)" }
        return "p" + short(persistentID)
    }

    /// Somebody who came by our own link.
    static func ref(direct row: String) -> String { "d" + short(row) }

    private static func short(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    /// Their one conversation, whether it goes to the call or to the page.
    static func chatID(_ ref: String) -> String { "pick:" + ref }

    // MARK: The list

    /// Folds the picks into the list: one row for one person. `refs`: the call's rows that can be picked, by row id.
    /// `offers`: the rows that can be sent a link now.
    static func apply(_ people: inout [RoomPerson], picks: [RoomPick], seats: [RoomPickSeat], refs: [String: String],
                      offers: Set<String>, runTaken: String?) {
        var taken: Set<String> = []
        for i in people.indices {
            let id = people[i].id
            // Your own phone or camera is nobody to make a helper.
            guard let ref = refs[id], !people[i].isYourDevice else { continue }
            var presence = RoomPersonPresence(ref: ref, callID: id)
            var more: [RoomPersonMenu] = []
            if let pick = picks.first(where: { $0.ref == ref }) {
                presence.picked = true
                let seat = pick.isIn ? seats.first { $0.id == pick.crewID } : nil
                presence.crewID = pick.isIn ? pick.crewID : nil
                if let seat { taken.insert("crew:" + seat.id) }
                if let seat, seat.connected {
                    let isOperator = seat.isOperator
                    let role: RoomRole = isOperator ? .operatorRole : .moderator
                    presence.pageOpen = true
                    presence.inView = seat.inView
                    presence.role = role
                    people[i].place = role.word
                    people[i].runTaken = isOperator ? nil : runTaken
                    more = [isOperator ? .makeModerator : .makeOperator, .makeParticipant]
                } else if pick.isIn || pick.wasIn {
                    // Their page is closed or left: a participant again. The link still works for their browser.
                    more = [.takeBack]
                } else {
                    presence.sent = pick.role
                    people[i].place = linkSent(pick.role)
                    more = (offers.contains(id) ? [.sendLinkAgain] : []) + [.takeBack]
                }
            } else if offers.contains(id) {
                more = [.makeModerator, .makeOperator]
                people[i].runTaken = runTaken
            }
            people[i].presence = presence
            guard !more.isEmpty else { continue }
            var menu = people[i].menu ?? []
            menu.insert(contentsOf: more, at: menu.firstIndex(of: .remove) ?? menu.endIndex)
            people[i].menu = menu
        }
        people.removeAll { taken.contains($0.id) }
        // Somebody away by their link and still in the call has that row, with its Take back: not a second one.
        let linked = Set(people.compactMap { $0.away == nil ? $0.presence?.ref : nil })
        people.removeAll { $0.away?.ref.map(linked.contains) == true }
        // A seat whose person has left the call keeps its own row.
        for i in people.indices where people[i].id.hasPrefix("crew:") {
            let crewID = String(people[i].id.dropFirst("crew:".count))
            guard let pick = picks.first(where: { $0.isIn && $0.crewID == crewID }),
                  let seat = seats.first(where: { $0.id == crewID }) else { continue }
            people[i].presence = RoomPersonPresence(
                ref: pick.ref, crewID: crewID, pageOpen: seat.connected, inView: seat.connected && seat.inView,
                role: seat.isOperator ? .operatorRole : .moderator, picked: true)
        }
    }

    /// Seats whose person is also in the call, so that they are counted once.
    /// `refs` are the call\u{2019}s, worked out only when a pick has a seat.
    static func alsoInCall(_ picks: [RoomPick], refs: @autoclosure () -> Set<String>) -> Set<String> {
        let joined = picks.filter { $0.isIn && $0.crewID != nil }
        guard !joined.isEmpty else { return [] }
        let here = refs()
        return Set(joined.filter { here.contains($0.ref) }.compactMap(\.crewID))
    }

    // MARK: Words

    static let notMade = "The link couldn\u{2019}t be made. Try again."
    static let notSent = "The message couldn\u{2019}t be sent. The link is copied, so you can send it another way."

    private static func a(_ role: RoomRole) -> String { role == .operatorRole ? "an Operator" : "a Moderator" }

    static func linkSent(_ role: RoomRole) -> String { "\(role.word) link sent" }

    /// The private message the person gets in the call's chat.
    static func message(role: RoomRole, room: String, link: String) -> String {
        "You\u{2019}re now \(a(role)) in \(room). Open this link to help: \(link) It works only for you."
    }

    static func joined(_ name: String, _ role: RoomRole) -> String { "\(name) joined as \(a(role))" }

    /// Said on their page when the role changes.
    static func roleNote(_ role: RoomRole) -> String {
        role == .operatorRole ? "You\u{2019}re now an Operator. You can record, share and change the layout."
            : "You\u{2019}re now a Moderator. You can help with chat, questions, feedback and people."
    }
}

// MARK: - Where a private line goes

/// Where what is in the box goes.
enum RoomChatWay: Equatable {
    case everyone
    /// A helper\u{2019}s page, "crew:<seat>".
    case page(String)
    /// A presenter\u{2019}s page, "present:<seat>".
    case presenter(String)
    /// Somebody who came by our own link, "direct:<key>".
    case direct(String)
    /// One person in the call.
    case call(UInt32)
    case refused(String)
}

/// Where a line goes, and what else (day-29-where-a-line-goes). Never both alerts, never to Everyone.
struct RoomChatPlan: Equatable {
    var way: RoomChatWay
    /// Their hidden page, "crew:<seat>": the line is there too when they come back, with no alert.
    var quiet: String? = nil
    /// Tried once when `way` does not take it.
    var other: RoomChatWay? = nil
    /// By the call is news to their page: the line says "Sent in Zoom".
    var marks = false

    /// In view: the page. Hidden: the call, and the page quietly. Closed: the call. Not in the call: the page.
    /// `call` their row in the call now ("zoom:7" or "direct:<key>"), `seat` their page\u{2019}s ("crew:<seat>").
    static func picked(call: String?, seat: String?, pageOpen: Bool, inView: Bool, name: String) -> RoomChatPlan {
        guard let seat else { return RoomChatPlan(way: RoomChatWay.row(call ?? "", name: name)) }
        guard let call else { return RoomChatPlan(way: .page(seat)) }
        let inCall = RoomChatWay.row(call, name: name)
        // Somebody who came by our own link is not in the call\u{2019}s chat: their page, open, is as good as it was.
        if pageOpen && (inView || !call.hasPrefix("zoom:")) { return RoomChatPlan(way: .page(seat), other: inCall, marks: true) }
        return RoomChatPlan(way: inCall, quiet: pageOpen ? seat : nil, other: .page(seat), marks: true)
    }

    /// A private line goes the chosen way; if that does not take it, the other once; then `back`, with why when the page
    /// said. `say`: the call, or somebody by our own link, known at once. `page`: a helper\u{2019}s page, known later.
    /// `quietly`: the copy for a hidden page, only once the line has gone.
    func carry(say: @escaping (RoomChatWay) -> Bool,
               page: (String, _ failed: @escaping (String) -> Void) -> Void,
               quietly: (String) -> Void, back: @escaping (String?) -> Void) {
        if case .page(let row) = way {
            page(row) { [other] why in
                if let other, say(other) { return }
                back(why)
            }
        } else if say(way) {
            if let quiet { quietly(quiet) }
        } else if case .page(let row)? = other {
            page(row) { back($0) }
        } else {
            back(nil)
        }
    }
}

extension RoomChatWay {
    static func row(_ row: String, name: String) -> RoomChatWay {
        if row.hasPrefix("crew:") { return .page(row) }
        if row.hasPrefix("present:") { return .presenter(row) }
        if row.hasPrefix("direct:") { return .direct(row) }
        if row.hasPrefix("zoom:"), let userID = UInt32(row.dropFirst("zoom:".count)) { return .call(userID) }
        return .refused(RoomChatRules.refusedWords(name))
    }
}

/// Your lines that went to a picked person by the call, so each says "Sent in Zoom". Memory only, gone with the room.
struct RoomZoomMarks {
    private var waiting: [(body: String, to: String)] = []
    private var marked: Set<String> = []

    /// `body` is about to go into the call, to the row `to` ("zoom:7").
    mutating func expect(_ body: String, to row: String) {
        waiting.append((body, row))
        if waiting.count > 50 { waiting.removeFirst(waiting.count - 50) }
    }

    /// `lines`: the call\u{2019}s, before they are gathered into conversations.
    mutating func mark(_ lines: inout [RoomChatLine]) {
        guard !waiting.isEmpty || !marked.isEmpty else { return }
        for i in lines.indices where lines[i].mine {
            if !marked.contains(lines[i].id) {
                let body = lines[i].callBody ?? lines[i].text
                guard let at = waiting.firstIndex(where: { $0.body == body && $0.to == lines[i].partner }) else { continue }
                waiting.remove(at: at)
                marked.insert(lines[i].id)
            }
            lines[i].sentInZoom = true
        }
    }
}

/// Somebody picked to help has one conversation: every row and seat id they have had leads to it, and a line written
/// there goes to their page while it is open, else to their row in the call as it is now.
struct RoomPickChat {
    /// Old id to conversation, kept for the whole visit.
    private var aliases: [String: String] = [:]
    /// Where each of them is now.
    private var presences: [String: RoomPersonPresence] = [:]

    /// The conversation an id belongs to.
    func one(_ id: String) -> String { aliases[id] ?? id }

    /// Read from the list as it is. Answers the ids that have just been taken into a conversation.
    mutating func follow(_ people: [RoomPerson]) -> [(old: String, one: String)] {
        var moved: [(old: String, one: String)] = []
        presences = [:]
        for person in people {
            guard let presence = person.presence else { continue }
            let one = RoomPickRules.chatID(presence.ref)
            // A row that is now somebody else\u{2019}s never leads to the one who had it.
            if let had = aliases[person.id], had != one { aliases[person.id] = nil }
            guard presence.picked || aliases.values.contains(one) else { continue }
            presences[one] = presence
            for old in [person.id] + (presence.crewID.map { ["crew:" + $0] } ?? []) where aliases[old] != one {
                aliases[old] = one
                moved.append((old, one))
            }
        }
        return moved
    }

    /// The lines with each partner named by their conversation.
    func gathered(_ lines: [RoomChatLine]) -> [RoomChatLine] {
        lines.map { line in
            var line = line
            if let partner = line.partner { line.partner = one(partner) }
            return line
        }
    }

    /// The row of the call a conversation stands for now; nil when it is no picked person\u{2019}s.
    func callRow(_ one: String) -> String? { presences[one]?.callID }

    /// `open`: the conversation up, nil for Everyone. Anything but Everyone never goes to everyone.
    func plan(open: String?, known: [String: RoomChatPerson], present: [RoomChatPerson]) -> RoomChatPlan {
        guard let open else { return RoomChatPlan(way: .everyone) }
        guard let to = known[open] else { return RoomChatPlan(way: .refused(RoomChatRules.notSentWords)) }
        switch RoomChatRules.route(to: to, present: present) {
        case .everyone: return RoomChatPlan(way: .refused(RoomChatRules.notSentWords))
        case .refused(let why): return RoomChatPlan(way: .refused(why))
        case .only(let person):
            guard let at = presences[person.id] else { return RoomChatPlan(way: .row(person.id, name: person.name)) }
            return .picked(call: at.callID, seat: at.crewID.map { "crew:" + $0 }, pageOpen: at.pageOpen, inView: at.inView,
                           name: person.name)
        }
    }

    func way(open: String?, known: [String: RoomChatPerson], present: [RoomChatPerson]) -> RoomChatWay {
        plan(open: open, known: known, present: present).way
    }
}
