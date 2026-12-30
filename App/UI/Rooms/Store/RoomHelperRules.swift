//
//  RoomHelperRules.swift
//  Greenroom Rooms
//
//  Someone to help is invited by email (Add people > Someone to help): the page's values, what its button and
//  choices say, what each invited person's line says, and when the room's one account row has to be finished.
//  Foundation only; compiled by the tests.
//
import Foundation

/// The four ways into a room, in the words used everywhere.
enum RoomRole: String, Equatable, CaseIterable {
    case participant, presenter, moderator, operatorRole = "operator"
    /// On Add people. A participant is somebody in the Zoom call, which the others are not.
    var added: String { self == .participant ? "Zoom participant" : word }
    var word: String {
        switch self {
        case .participant: return "Participant"
        case .presenter: return "Presenter"
        case .moderator: return "Moderator"
        case .operatorRole: return "Operator"
        }
    }
    var line: String {
        switch self {
        case .participant: return "Joins in Zoom: talk, camera or share."
        case .presenter: return "Shows their screen from their laptop\u{2019}s browser."
        case .moderator: return "Looks after questions and feedback."
        case .operatorRole: return "Runs the room with you: record, the audience screen and questions."
        }
    }
    var invite: String {
        switch self {
        case .participant: return "Invite a Zoom participant"
        case .presenter: return "Invite a presenter"
        case .moderator: return "Invite a moderator"
        case .operatorRole: return "Invite an operator"
        }
    }
    /// What happens, said under the ways in.
    var happens: String {
        switch self {
        case .participant: return "They join in Zoom, and you let them in."
        case .presenter: return "They type their name, and you let them in."
        case .moderator, .operatorRole: return "An email invite is for that address. They join from their browser."
        }
    }
    /// Helps run the room: invited by email, or with the room\u{2019}s helper code.
    var runsIt: Bool { self == .moderator || self == .operatorRole }
}

/// Someone invited here whose invite the service has not listed: on its way, or it never went.
struct RoomHelperOutgoing: Equatable {
    var email: String
    var canRun = false
    var failed = false
    static func id(_ email: String) -> String { "new:" + email }
}

/// What the service refused, or a note with who wrote it. It stays until OK.
struct RoomHelperNote: Equatable, Identifiable {
    var id: String
    var from = ""
    var text: String
    var line: String { from.isEmpty ? text : "\(from): \(text)" }
}

/// The ones waiting to be seen, oldest first.
struct RoomHelperNotes: Equatable {
    private(set) var waiting: [RoomHelperNote] = []
    private var heard: Set<String> = []

    static let okButton = "OK"
    static func more(_ others: Int) -> String? { others > 0 ? "\(others) more" : nil }

    mutating func arrive(_ notes: [RoomHelperNote]) {
        for note in notes where heard.insert(note.id).inserted { waiting.append(note) }
    }

    mutating func ok(_ id: String) { waiting.removeAll { $0.id == id } }
}

/// What one visit keeps about inviting help. A new room or visit starts with a new one.
struct RoomHelperState: Equatable {
    /// Set at the first Send: an answer that lands after the room closed finds a visit without it.
    var token: UUID?
    var notesForYou = RoomHelperNotes()
    /// This visit\u{2019}s private messages (`RoomHelperChat.open`). A new visit has none yet.
    var talk: UUID?
    /// What is typed, and a count that goes up when the app replaces it.
    var draft = ""
    var draftVersion = 0
    var canRun = false
    /// Why nothing could be sent; said under the field.
    var problem: String?
    var outgoing: [RoomHelperOutgoing] = []
    /// By row id: what is said on that row, when it was sent again, which are being sent again, which are gone
    /// while the service is told.
    var notes: [String: String] = [:]
    var sentAt: [String: Date] = [:]
    var resending: Set<String> = []
    var withdrawing: Set<String> = []
    /// The invite whose link was copied last.
    var copied: String?

    /// What was asked for, split into those to send to now. Nobody is ever invited twice; the field keeps only
    /// what still needs the person typing.
    mutating func send(_ typed: String, to emails: [String], invites: [RoomHelperInvite]) -> [String] {
        token = token ?? UUID()
        draft = typed
        problem = nil
        notes = [:]
        var fresh: [String] = [], inRoom: [String] = []
        for email in emails {
            let same = { (other: String) in other.caseInsensitiveCompare(email) == .orderedSame }
            if let there = invites.first(where: { same($0.email) && $0.isLive }) {
                if there.state == "joined" { inRoom.append(email) }
                else { withdrawing.remove(there.id); notes[there.id] = RoomHelperRules.alreadyInvited }
            } else if let at = outgoing.firstIndex(where: { same($0.email) }) {
                if outgoing[at].failed { outgoing[at].failed = false; outgoing[at].canRun = canRun; fresh.append(email) }
            } else {
                outgoing.append(RoomHelperOutgoing(email: email, canRun: canRun))
                fresh.append(email)
            }
        }
        if inRoom.isEmpty { replace("") }
        else { problem = RoomHelperRules.alreadyHere(inRoom); replace(inRoom.joined(separator: ", ")) }
        return fresh
    }

    /// `failed`: the addresses that did not go, out of `asked`. Their rows stay and say so.
    mutating func finished(asked: [String], failed: [String]) {
        outgoing.removeAll { asked.contains($0.email) && !failed.contains($0.email) }
        for at in outgoing.indices where failed.contains(outgoing[at].email) { outgoing[at].failed = true }
    }

    mutating func replace(_ text: String) {
        draft = text
        draftVersion += 1
    }
}

/// An invite as the service has it.
struct RoomHelperInvite: Equatable {
    var id: String
    var email: String
    var name: String? = nil
    var canRun = false
    /// `pending`, `joined`, `expired`, `revoked`.
    var state = "pending"
    /// The email did not go out: the link has to be handed over.
    var notEmailed = false
    var link: String? = nil
    var isLive: Bool { state != "revoked" && state != "cancelled" }
}

/// One invited person who is not in yet.
struct RoomInvitedRow: Equatable, Identifiable {
    enum Entry: Equatable { case sendAgain, copyLink, letRun, onlyQuestions, withdraw, remove }

    var id: String
    var who: String
    var role: RoomRole
    var can: String { role.word }
    var status: String
    var canCopy = false
    var copied = false
    /// Why "Make operator" can\u{2019}t be chosen.
    var runTaken: String? = nil
    /// "Send again" sits on the row itself, not only in its menu.
    var offersSendAgain = false
    /// What the row says back: sent again, already invited, or why something did not work.
    var note: String? = nil
    var menu: [Entry] = []
}

/// What the page draws.
struct RoomHelperPage: Equatable {
    /// Signed out: the Sign in page, with why.
    var signedOut: String? = nil
    var canRun = false
    /// Why nobody else can be an operator.
    var runTaken: String? = nil
    var problem: String? = nil
    var draft = ""
    var draftVersion = 0
    var rows: [RoomInvitedRow] = []
    /// Addresses the field never suggests: invited already, or in the room.
    var taken: [String] = []
    /// The other way in; nil while there is none to show.
    var code: RoomHelperCode? = nil
    var codeMissing: String? = nil
}

enum RoomHelperRules {
    static func getting(_ what: String, late: Bool) -> String {
        late ? "Still getting the \(what). Check the connection." : "Getting the \(what)\u{2026}"
    }

    static let placeholder = "Their email"
    static let inviteLasts = "The invite ends when you end the room."
    /// The Presenter page, and the presenter\u{2019}s email (`guest-mail.js`).
    static let presenterLasts = "Works until this room is closed."
    static let invitedHeader = "Invited"
    static let copyLink = "Copy link"
    static let copied = "Copied"

    static let seats = 2
    static let seatsTaken = "Both operator places are taken."
    static func runTaken(operatorsHere: Int) -> String? { operatorsHere >= seats ? seatsTaken : nil }
    static let operatorCan = "Record, the audience screen and questions"

    /// A place is taken by an operator who is in, or by one invited and not in yet. `except`: those being sent now.
    static func operatorsTaken(inRoom: Int, invites: [RoomHelperInvite], state: RoomHelperState, except: [String] = []) -> Int {
        let skip = Set(except.map { $0.lowercased() })
        var invited = Set(invites.filter { $0.canRun && $0.state == "pending" && !state.withdrawing.contains($0.id) }
            .map { $0.email.lowercased() })
        let listed = Set(invites.filter(\.isLive).map { $0.email.lowercased() })
        invited.formUnion(state.outgoing.filter { $0.canRun && !$0.failed }.map { $0.email.lowercased() }
            .filter { !listed.contains($0) })
        return inRoom + invited.subtracting(skip).count
    }

    /// Why this many more can\u{2019}t all be invited as operators; nil when they can.
    static func cannotRun(_ more: Int, taken: Int) -> String? {
        if more == 0 || more <= seats - taken { return nil }
        if taken >= seats { return seatsTaken }
        return seats - taken == 1 ? "There is room for one more operator." : "There is room for two operators."
    }

    /// The service's word for each choice. With both seats taken it is questions and feedback, whatever was chosen.
    static func role(canRun: Bool, runTaken: String?) -> String { canRun && runTaken == nil ? "operator" : "moderator" }

    static let sendTitle = "Send invite"

    // MARK: Words

    static let typeAnEmail = "Type their email."
    static let notWithdrawn = "Couldn\u{2019}t withdraw it. Try again."
    static let notSentAgain = "Couldn\u{2019}t send it again. Try again."
    static let notChanged = "Couldn\u{2019}t change it. Try again."
    static let alreadyInvited = "Already invited"
    static let saidSentAgain = "Sent again"
    static let sending = "Sending\u{2026}"
    static let notJoined = "Not joined yet"
    static let notEmailed = "Email not sent"
    static let ranOut = "Link ran out"

    static func alreadyHere(_ emails: [String]) -> String {
        emails.count == 1 ? "\(emails[0]) is already in the room." : "\(emails.joined(separator: ", ")) are already in the room."
    }

    static func entryTitle(_ entry: RoomInvitedRow.Entry) -> String {
        switch entry {
        case .sendAgain: return "Send again"
        case .copyLink: return copyLink
        case .letRun: return "Make operator"
        case .onlyQuestions: return "Make moderator"
        case .withdraw: return "Withdraw"
        case .remove: return "Remove from the list"
        }
    }

    /// The service allows one resend a minute and says so in its own words; anything else is said in ours.
    static func notSentAgainWords(_ service: String?) -> String {
        guard let service, service.hasPrefix("Sent a moment ago.") else { return notSentAgain }
        return service
    }

    // MARK: The list

    /// Send again is put away this long after it, which is the service's own wait.
    static let resendWait: TimeInterval = 60

    /// Everyone invited and not in yet. Someone who joined is in People, where they are removed.
    static func rows(_ invites: [RoomHelperInvite], state: RoomHelperState = RoomHelperState(), runTaken: String? = nil,
                     now: Date = Date()) -> [RoomInvitedRow] {
        func role(_ canRun: Bool) -> RoomRole { canRun ? .operatorRole : .moderator }
        let listed: [RoomInvitedRow] = invites
            .filter { $0.isLive && $0.state != "joined" && !state.withdrawing.contains($0.id) }
            .map { invite in
                let ranOut = invite.state == "expired" || invite.state == "missed"
                let unsent = !ranOut && invite.notEmailed
                let busy = state.resending.contains(invite.id)
                let cooling = state.sentAt[invite.id].map { now.timeIntervalSince($0) < resendWait } ?? false
                var row = RoomInvitedRow(id: invite.id, who: (invite.name ?? "").isEmpty ? invite.email : invite.name ?? invite.email,
                                        role: role(invite.canRun),
                                        status: busy ? sending : ranOut ? Self.ranOut : unsent ? notEmailed : notJoined)
                row.canCopy = !busy && unsent && !(invite.link ?? "").isEmpty
                row.copied = row.canCopy && state.copied == invite.id
                row.note = state.notes[invite.id]
                row.runTaken = invite.canRun ? nil : runTaken
                if busy { return row }
                let again = !cooling
                row.offersSendAgain = again && (unsent || ranOut || row.note == alreadyInvited)
                if again { row.menu.append(.sendAgain) }
                if ranOut { row.menu.append(.remove); return row }
                // A change sends a new link, so it waits as Send again does.
                if again && invite.canRun { row.menu.append(.onlyQuestions) }
                else if again { row.menu.append(.letRun) }
                row.menu.append(.withdraw)
                return row
            }
        let known = Set(invites.filter(\.isLive).map { $0.email.lowercased() })
        let onTheWay: [RoomInvitedRow] = state.outgoing.filter { !known.contains($0.email.lowercased()) }.map { one in
            var row = RoomInvitedRow(id: RoomHelperOutgoing.id(one.email), who: one.email, role: role(one.canRun),
                                    status: one.failed ? notEmailed : sending)
            row.note = state.notes[row.id]
            if one.failed {
                row.offersSendAgain = true
                row.menu = [.sendAgain, .withdraw]
            }
            return row
        }
        return listed + onTheWay
    }

    /// Whether anything can still change by itself, so the list is worth reading again.
    static func isWaiting(_ invites: [RoomHelperInvite]) -> Bool { invites.contains { $0.state == "pending" } }

    // MARK: The room's account row

    /// Whether closing, quitting and the queue of closes have to finish the questions session's account row: a
    /// Stage session's always; a room's only when a row was made, or is being made, for someone invited.
    static func finishesRow(savesVisit: Bool, rowMade: Bool, rowAsked: Bool) -> Bool { savesVisit || rowMade || rowAsked }
}

// MARK: - Guests invited by email

/// A guest whose invite was asked for here. The call tells a name, not an address, so nobody here is ever said
/// to have joined.
struct RoomGuestInvite: Equatable {
    enum State: Equatable { case sending, invited, failed, mailApp }
    var email: String
    var state = State.sending
    /// The room link it was written with.
    var link = ""
}

/// What one visit keeps about inviting guests.
struct RoomGuestMailState: Equatable {
    /// Participant or presenter.
    var role = RoomRole.participant
    var token: UUID?
    var draft = ""
    var draftVersion = 0
    var problem: String?
    var invites: [RoomGuestInvite] = []
    var notes: [String: String] = [:]
    var sentAt: [String: Date] = [:]
    var copied: String?

    /// Those to send to now. Nobody is invited twice; a failed one asked for again is sent again.
    mutating func send(_ typed: String, to emails: [String]) -> [String] {
        token = token ?? UUID()
        problem = nil
        notes = [:]
        var fresh: [String] = []
        for email in emails {
            if let at = invites.firstIndex(where: { $0.email.caseInsensitiveCompare(email) == .orderedSame }) {
                if invites[at].state == .failed { invites[at].state = .sending; fresh.append(invites[at].email) }
                else { notes[RoomGuestMailRules.id(invites[at].email, role)] = RoomHelperRules.alreadyInvited }
            } else {
                invites.append(RoomGuestInvite(email: email))
                fresh.append(email)
            }
        }
        draft = ""
        draftVersion += 1
        return fresh
    }

    mutating func finished(_ email: String, _ answer: RoomGuestMailRules.Answer, now: Date = Date()) {
        guard let at = invites.firstIndex(where: { $0.email == email }) else { return }
        let id = RoomGuestMailRules.id(email, role)
        switch answer {
        case .sent:
            invites[at].state = .invited
            sentAt[id] = now
        case .mailApp: invites[at].state = .mailApp
        case .failed(let why):
            invites[at].state = .failed
            notes[id] = why
        }
    }
}

/// What the guest page draws about email.
struct RoomGuestMailPage: Equatable {
    var draft = ""
    var draftVersion = 0
    var problem: String?
    var rows: [RoomInvitedRow] = []
    var taken: [String] = []
}

enum RoomGuestMailRules {
    static let invited = "Invited"
    static let mailApp = "Opened in your mail app"
    static let path = "/api/rooms/guest-mail"

    enum Answer: Equatable {
        case sent
        /// The service can't send it: the mail program is opened with it written.
        case mailApp
        case failed(String?)
    }

    /// The address the presenter code is typed at, with the code already in it.
    static func presentLink(address: String, code: String) -> String {
        "https://\(address)/present/#\(code.filter(\.isNumber))"
    }

    static func presentLine(address: String, code: String) -> String {
        "On their laptop, open \(address) and type this code."
    }

    static func id(_ email: String, _ role: RoomRole = .participant) -> String { role.rawValue + ":" + email }
    static func parts(of id: String) -> (role: RoomRole, email: String)? {
        for role in [RoomRole.participant, .presenter] where id.hasPrefix(role.rawValue + ":") {
            return (role, String(id.dropFirst(role.rawValue.count + 1)))
        }
        return nil
    }

    static func body(email: String, link: String, title: String, role: RoomRole = .participant) -> Data? {
        try? JSONSerialization.data(withJSONObject: ["email": email, "link": link, "title": title, "role": role.rawValue])
    }

    /// `status` 0: no answer at all. A service without the route answers 404.
    static func answer(status: Int, _ data: Data) -> Answer {
        let said = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if status == 200 {
            switch said?["mail"] as? String {
            case "sent": return .sent
            case "needs_mail", "not_set_up": return .mailApp
            default: return .failed(nil)
            }
        }
        if status == 404 { return .mailApp }
        if status == 429 {
            // The service's own sentence says which limit it was.
            if let error = said?["error"] as? String, !error.isEmpty { return .failed(error) }
            let wait = (said?["retryAfter"] as? NSNumber)?.intValue ?? 60
            return .failed("You can send it again in \(wait == 1 ? "1 second" : wait >= 120 ? "\(wait / 60) minutes" : "\(wait) seconds").")
        }
        return .failed(nil)
    }

    static func subject(from name: String, room: String, role: RoomRole = .participant) -> String {
        if role == .presenter {
            return name.isEmpty ? "You\u{2019}re invited to present in \(room)" : "\(name) invited you to present in \(room)"
        }
        return name.isEmpty ? "You\u{2019}re invited to \(room)" : "\(name) invited you to \(room)"
    }

    static func mailto(email: String, from name: String, room: String, link: String,
                       role: RoomRole = .participant) -> URL? {
        var parts = URLComponents()
        parts.scheme = "mailto"
        parts.path = email
        let words = role == .presenter ? "Open this, type your name and share your screen. No account needed." : "Join me here:"
        parts.queryItems = [URLQueryItem(name: "subject", value: subject(from: name, room: room, role: role)),
                            URLQueryItem(name: "body", value: words + "\n" + link)]
        return parts.url
    }

    static let earlierLink = "Sent with this room\u{2019}s earlier link."

    /// `link`: the room's link now, where there is one to compare with.
    static func rows(_ state: RoomGuestMailState, link: String? = nil, now: Date = Date()) -> [RoomInvitedRow] {
        state.invites.map { one in
            let id = id(one.email, state.role)
            let cooling = state.sentAt[id].map { now.timeIntervalSince($0) < RoomHelperRules.resendWait } ?? false
            let status: String
            switch one.state {
            case .sending: status = RoomHelperRules.sending
            case .invited: status = invited
            case .failed: status = RoomHelperRules.notEmailed
            case .mailApp: status = mailApp
            }
            var row = RoomInvitedRow(id: id, who: one.email, role: state.role, status: status)
            row.note = state.notes[id]
            if one.state == .sending { return row }
            var old = false
            if let link, !link.isEmpty, !one.link.isEmpty, one.state != .failed, !RoomGuestLink.isSame(one.link, link) {
                old = true
                row.note = row.note ?? earlierLink
            }
            row.canCopy = one.state == .failed
            row.copied = state.copied == id
            row.offersSendAgain = !cooling && (old || one.state == .failed || row.note == RoomHelperRules.alreadyInvited)
            row.menu = (cooling ? [] : [.sendAgain]) + [.copyLink, .remove]
            return row
        }
    }
}
