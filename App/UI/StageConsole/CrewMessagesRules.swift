//
//  CrewMessagesRules.swift
//  Greenroom
//
//  The host's private messages with the crew (stage-cohost C9, crew-catalyst-sync K7.2), as plain values. The messages come from
//  `crew.json` (`CrewRules.Message`); the host stream gets every message, but the host's panel shows only the conversations the
//  host is in (a message between two crew members stays between them). Conversations are listed newest first, then the crew
//  members the host has not written to yet. Unread is what the crew sent after the last point the host read. Foundation only.
//
import Foundation

enum CrewMessagesRules {

    static let maxLength = 1000
    static let emptyThread = "Private between the two of you. Saved with the session."
    static let noCrew = "Messages from the crew appear here. Invite someone to the crew to start."

    struct Row: Equatable, Identifiable {
        /// The crew member's id.
        var id: String
        var name: String
        /// `operator` or `moderator`; nil when unknown.
        var role: String?
        /// "You: ok, thanks", "Can you show Q3?", or "No messages yet".
        var last: String
        var lastAt: Int64?
        var unread: Int
        /// Has a thread but is no longer in the session: the thread can be read, not added to.
        var left: Bool
    }

    /// The crew member on the other end of a message with the host; nil when the host is not in it.
    static func partner(of m: CrewRules.Message) -> String? {
        if m.from.id == CrewRules.hostId { return m.to == CrewRules.hostId ? nil : m.to }
        return m.to == CrewRules.hostId ? m.from.id : nil
    }

    /// Only the host's conversations, oldest first.
    static func hostMessages(_ all: [CrewRules.Message]) -> [CrewRules.Message] {
        all.filter { partner(of: $0) != nil }.sorted { ($0.at, $0.seq) < ($1.at, $1.seq) }
    }

    /// One conversation, oldest first.
    static func thread(_ all: [CrewRules.Message], with id: String) -> [CrewRules.Message] {
        hostMessages(all).filter { partner(of: $0) == id }
    }

    /// What the crew sent that the host has not read: after `readSeq[partner]` (0 when never read).
    static func unread(_ all: [CrewRules.Message], from id: String, readSeq: [String: Int]) -> Int {
        let read = readSeq[id] ?? 0
        return all.filter { $0.from.id == id && partner(of: $0) == id && $0.seq > read }.count
    }

    /// The largest `seq` in a conversation: what "read" moves to when the host opens it.
    static func newestSeq(_ all: [CrewRules.Message], with id: String) -> Int { thread(all, with: id).map(\.seq).max() ?? 0 }

    /// The list. `people` is who is in the session now; `peopleKnown` says whether that list has been heard (before it has,
    /// nobody is marked "Left").
    static func rows(messages all: [CrewRules.Message], people: [CrewRules.Who], peopleKnown: Bool, readSeq: [String: Int]) -> [Row] {
        let mine = hostMessages(all)
        var order: [String] = []
        for m in mine { if let p = partner(of: m), !order.contains(p) { order.append(p) } }
        var threads: [Row] = order.map { id in
            let msgs = mine.filter { partner(of: $0) == id }
            let last = msgs.last!
            let person = people.first { $0.id == id }
            let theirs = msgs.last { $0.from.id == id }
            return Row(id: id, name: person?.name ?? theirs?.from.name ?? "Someone", role: person?.role ?? theirs?.from.role,
                       last: lastLine(last), lastAt: last.at, unread: unread(all, from: id, readSeq: readSeq),
                       left: peopleKnown && person == nil)
        }
        threads.sort { ($0.lastAt ?? 0, newestSeq(all, with: $0.id)) > ($1.lastAt ?? 0, newestSeq(all, with: $1.id)) }
        let quiet = people.filter { p in !order.contains(p.id) && p.id != CrewRules.hostId }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            .map { Row(id: $0.id, name: $0.name, role: $0.role, last: "No messages yet", lastAt: nil, unread: 0, left: false) }
        return threads + quiet
    }

    static func lastLine(_ m: CrewRules.Message) -> String {
        let text = m.text.replacingOccurrences(of: "\n", with: " ")
        return m.from.id == CrewRules.hostId ? "You: " + text : text
    }

    static func unreadTotal(_ rows: [Row]) -> Int { rows.reduce(0) { $0 + $1.unread } }

    /// The tab's badge: nothing for none, "9+" past nine.
    static func badge(_ count: Int) -> String? { count <= 0 ? nil : (count > 9 ? "9+" : String(count)) }

    /// Why the composer cannot send (nil: it can). A blank message and a person who left are the two reasons.
    static func sendBlock(text: String, left: Bool, connected: Bool) -> String? {
        if left { return "They left the session. You can read the thread, not add to it." }
        if !connected { return "The crew link is not up yet." }
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Write a message first." }
        return nil
    }

    static func cleaned(_ text: String) -> String { String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxLength)) }

    /// The messages as the model shows them: the file's, with sends that have not come back through a pull yet (by id).
    static func combined(_ file: CrewRules.File, pending: [CrewRules.Message]) -> [CrewRules.Message] {
        CrewRules.merge(file, records: pending.map { .message($0) }).messages
    }

    static func clock(_ ms: Int64, timeZone: TimeZone = .current) -> String { NoteByline.clock(Date(timeIntervalSince1970: Double(ms) / 1000), timeZone: timeZone) }

    /// For the session page: "Ravi K \u{00B7} Operator" and the conversations in the order they began.
    static func pageThreads(_ all: [CrewRules.Message]) -> [(name: String, role: String?, messages: [CrewRules.Message])] {
        let rows = rows(messages: all, people: [], peopleKnown: false, readSeq: [:])
        return rows.sorted { (thread(all, with: $0.id).first?.at ?? 0) < (thread(all, with: $1.id).first?.at ?? 0) }
            .map { ($0.name, $0.role, thread(all, with: $0.id)) }
    }
}

/// What the console's Messages panel draws: the list, and every message the host is in (the view picks a thread out of it).
struct CrewMessagesState: Equatable {
    var rows: [CrewMessagesRules.Row] = []
    var messages: [CrewRules.Message] = []
    /// The crew link is up: a message can be sent.
    var connected = false
    var unread: Int { CrewMessagesRules.unreadTotal(rows) }
}
