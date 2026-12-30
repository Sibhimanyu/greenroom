//
//  RoomReactionFeed.swift
//  Greenroom Rooms
//
//  Day 28: what the Reactions panel lists (what came since the room opened, and how often), and the rules for the
//  host’s own: at most five a second, and never twice when the call echoes it back.
//

import Foundation

/// An emoji that came since the room opened, and how often.
struct RoomReactionCount: Equatable {
    var emoji: String
    var count: Int
}

/// A line of "Coming in". `name` nil: the questions page.
struct RoomReactionRow: Equatable, Identifiable {
    var id: Int
    var name: String?
    var emoji: String
    var count: Int
    var at: Date
    var shown = true

    /// "Maya 👏 ×2"; "👏 12 from the questions page".
    var spoken: String {
        let times = count > 1 ? ", \(count) times" : ""
        guard let name else { return "\(count) \(emoji) from the questions page" }
        return "\(name), \(emoji)\(times)"
    }
}

struct RoomReactionFeed: Equatable {
    static let joins: TimeInterval = 10
    static let holds = 50

    struct Line: Equatable {
        var id: Int
        var person: String?
        var emoji: String
        var count: Int
        var at: Date
        var shown: Bool
    }

    /// Newest first.
    private(set) var lines: [Line] = []
    private var totals: [(key: String, count: RoomReactionCount)] = []
    private var made = 0

    static func == (a: RoomReactionFeed, b: RoomReactionFeed) -> Bool { a.lines == b.lines && a.made == b.made }

    /// `person` nil: the questions page. The same person (or the page) and emoji within 10 s are one line.
    mutating func add(_ emoji: String, count: Int, person: String?, at: Date, shown: Bool) {
        guard count > 0 else { return }
        let key = RoomShownReactions.key(emoji)
        if let i = totals.firstIndex(where: { $0.key == key }) { totals[i].count.count += count }
        else { totals.append((key, RoomReactionCount(emoji: emoji, count: count))) }
        var line = Line(id: 0, person: person, emoji: emoji, count: count, at: at, shown: shown)
        if let i = lines.firstIndex(where: { $0.person == person && RoomShownReactions.key($0.emoji) == key }),
           at.timeIntervalSince(lines[i].at) <= Self.joins, lines[i].shown == shown {
            let old = lines.remove(at: i)
            (line.id, line.count) = (old.id, old.count + count)
        } else {
            made += 1
            line.id = made
        }
        lines.insert(line, at: 0)
        if lines.count > Self.holds { lines.removeLast(lines.count - Self.holds) }
    }

    /// Most first; equal ones in the order they first came.
    var came: [RoomReactionCount] {
        totals.enumerated().sorted { ($1.element.count.count, $0.offset) < ($0.element.count.count, $1.offset) }
            .map(\.element.count)
    }

    func rows(name: (String) -> String) -> [RoomReactionRow] {
        lines.map { RoomReactionRow(id: $0.id, name: $0.person.map(name), emoji: $0.emoji, count: $0.count, at: $0.at, shown: $0.shown) }
    }
}

struct RoomOwnReactions: Equatable {
    /// What the card offers: all the call has.
    static let card = ["👏", "👍", "❤️", "😂", "😮", "🎉"]
    static let most = 5
    /// The call’s echo of one sent comes within this.
    static let echo: TimeInterval = 4

    private var sent: [TimeInterval] = []
    private var awaited: [(key: String, at: TimeInterval)] = []

    static func == (a: RoomOwnReactions, b: RoomOwnReactions) -> Bool { a.sent == b.sent }

    /// Whether one may go now; it is counted.
    mutating func take(at: TimeInterval) -> Bool {
        sent.removeAll { at - $0 >= 1 }
        guard sent.count < Self.most else { return false }
        sent.append(at)
        return true
    }

    /// One the call took: its echo is not another.
    mutating func wait(for emoji: String, at: TimeInterval) {
        awaited.removeAll { at - $0.at > Self.echo }
        awaited.append((RoomShownReactions.key(emoji), at))
    }

    /// Your own, as the call says it: true when it is the echo of one already handled here.
    mutating func isEcho(_ emoji: String, at: TimeInterval) -> Bool {
        let key = RoomShownReactions.key(emoji)
        guard let i = awaited.firstIndex(where: { $0.key == key && at - $0.at <= Self.echo }) else { return false }
        awaited.remove(at: i)
        return true
    }
}
