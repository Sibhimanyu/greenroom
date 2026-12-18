//
//  NoteByline.swift
//  Greenroom
//
//  Who wrote a note, in words (docs/specs/crew-catalyst-sync.md K7.1, stage-cohost C8): "Ravi K \u{00B7} Operator", the wall-clock
//  time it was written and, if a take was rolling, where in the take. One rule for every place a note is listed on the Mac
//  (the Stage console's thread, the Notes panel, the session page and its exports), so they never disagree. Foundation only.
//
//  The author is the note's `by` field; a note written before notes had one carries "Ravi (co-host): text" in its words
//  (`ScreenroomNote.authorAndWords`), shown as "Ravi" with the words alone. The host's own note has no author: "You" in the
//  live console, no byline on a page that is read later (the host is the one reading it).
//
import Foundation

struct NoteLine: Equatable {
    /// Who wrote it ("Ravi K", "You"); nil for the host's own note on a page read later.
    var who: String?
    /// "Operator", "Moderator" or "Host"; nil when it is not known (an old note) or for "You".
    var role: String?
    /// The words alone (an old note's "Name (co-host): " is taken off).
    var words: String
    /// Wall-clock time it was written ("12:31").
    var clock: String
    /// "at 4:12 in the take", or nil when the note was not timed against a recording.
    var take: String?
    /// The service's id of the note, so the host can react to it; nil for a note that did not come from the crew service.
    var crewId: String?
    /// The counts under the note, in the fixed order, only those someone gave.
    var reactions: [NoteReactions.Chip] = []

    /// "Ravi K \u{00B7} Operator", "Ravi", "You" or nil.
    var byline: String? {
        guard let who else { return nil }
        return NoteByline.byline(name: who, role: role)
    }

    /// The byline and the clock together, for a row's small line: "Ravi K \u{00B7} Operator \u{00B7} 12:31".
    var caption: String { ([byline, clock]).compactMap { $0 }.joined(separator: " \u{00B7} ") }
}

enum NoteByline {

    static func roleTitle(_ role: String) -> String {
        switch role {
        case "host": return "Host"
        case "operator": return "Operator"
        case "moderator": return "Moderator"
        default: return role.isEmpty ? "" : role.prefix(1).uppercased() + role.dropFirst()
        }
    }

    static func byline(name: String, role: String?) -> String {
        guard let role, !role.isEmpty else { return name }
        return name + " \u{00B7} " + roleTitle(role)
    }

    /// Who wrote it and as what. `live` is the Stage console, where the host's own notes read "You".
    static func author(of note: ScreenroomNote, live: Bool) -> (name: String, role: String?)? {
        if let by = note.by {
            if by.role == CrewRules.hostId {
                if live { return ("You", nil) }
                return by.name.isEmpty ? nil : (by.name, by.role)
            }
            return (by.name.isEmpty ? "Someone" : by.name, by.role)
        }
        if let old = CrewRules.legacyAuthor(in: note.text) { return (old.name, nil) }
        return live ? ("You", nil) : nil
    }

    /// The words alone.
    static func words(of note: ScreenroomNote) -> String { note.authorAndWords?.text ?? note.text }

    /// "at 4:12 in the take" for a note timed against the recording; nil for one timed from the session's start.
    static func takeLabel(of note: ScreenroomNote) -> String? {
        note.timedFrom == nil ? "at \(note.offsetLabel) in the take" : nil
    }

    /// The wall-clock time ("12:31"): 24 hours, in the given time zone (the Mac's, unless a test says otherwise).
    static func clock(_ date: Date, timeZone: TimeZone = .current) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.timeZone = timeZone
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }

    static func line(for note: ScreenroomNote, live: Bool, timeZone: TimeZone = .current) -> NoteLine {
        let who = author(of: note, live: live)
        return NoteLine(who: who?.name, role: who?.role, words: words(of: note),
                        clock: clock(note.markedAt, timeZone: timeZone), take: takeLabel(of: note),
                        crewId: note.crewId, reactions: NoteReactions.chips(note.reactions))
    }

    /// One line of an exported list: "Ravi K \u{00B7} Operator: words", or the words alone for the host's own.
    static func exportText(for note: ScreenroomNote, escape: (String) -> String = { $0 }) -> String {
        let words = escape(words(of: note))
        guard let who = author(of: note, live: false) else { return words }
        return escape(byline(name: who.name, role: who.role)) + ": " + words
    }

    /// The notes bar's one-line "last note": "Ravi: words" for a crew note, the words for the host's.
    static func lastLine(_ note: ScreenroomNote) -> String {
        guard let who = author(of: note, live: false) else { return note.text }
        return who.name + ": " + words(of: note)
    }
}

/// The four reactions (owner, 2026-12-18) and how they are counted and drawn.
enum NoteReactions {
    /// The fixed set, in display order: the key the service stores, the picture, the word for help text.
    static let set: [(key: String, emoji: String, word: String)] = [
        ("+1", "\u{1F44D}", "Thumbs up"), ("done", "\u{2705}", "Done"), ("on-it", "\u{1F440}", "On it"), ("important", "\u{2757}", "Important"),
    ]

    struct Chip: Equatable, Identifiable {
        var key: String
        var emoji: String
        var count: Int
        /// The host is one of them.
        var mine: Bool
        /// "Ravi K, You" for the tooltip.
        var names: String
        var id: String { key }
        var label: String { "\(emoji) \(count)" }
    }

    /// One chip per reaction someone gave, in the fixed order; keys outside the set and empty lists are left out.
    static func chips(_ reactions: [String: [NoteReactor]]?) -> [Chip] {
        guard let reactions else { return [] }
        return set.compactMap { item in
            guard let people = reactions[item.key], !people.isEmpty else { return nil }
            let mine = people.contains { $0.id == CrewRules.hostId }
            let names = people.map { $0.id == CrewRules.hostId ? "You" : $0.name }.joined(separator: ", ")
            return Chip(key: item.key, emoji: item.emoji, count: people.count, mine: mine, names: names)
        }
    }

    /// Whether the host has given this reaction.
    static func hostGave(_ key: String, in reactions: [String: [NoteReactor]]?) -> Bool {
        reactions?[key]?.contains { $0.id == CrewRules.hostId } ?? false
    }

    /// The text under a note on a page read later: "\u{1F44D} 2  \u{2705} 1", empty when nobody reacted.
    static func summary(_ reactions: [String: [NoteReactor]]?) -> String { chips(reactions).map(\.label).joined(separator: "  ") }
}
