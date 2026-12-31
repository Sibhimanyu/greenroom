//
//  RoomReactions.swift
//  Greenroom Rooms
//
//  Day 28, reactions and raised hands: what is up now. Emoji of the call’s people (on their tile), the questions
//  page’s taps (grouped at the room’s edge), and the hands in the order they went up. Every surface draws from
//  this one value. Pure; times are `ProcessInfo.systemUptime`. Tests: `Tests/RoomReactionTests.swift`.
//

import Foundation

struct RoomPersonReaction: Equatable {
    var emoji: String
    var until: TimeInterval
    /// A new one each time, so the same emoji sent again is a new one.
    var serial: Int
}

/// One kind of emoji with its count.
struct RoomReactionGroup: Equatable, Identifiable {
    var emoji: String
    var count: Int
    var until: TimeInterval
    var id: String { emoji }
    var text: String { count > 1 ? "\(emoji) \(count)" : emoji }
    var spoken: String { "\(count) \(RoomReactionWords.name(emoji, count: count)) from the audience" }
}

enum RoomReactionWords {
    private static let names: [String: (String, String)] = [
        "\u{1F44F}": ("clap", "claps"), "\u{1F44D}": ("thumbs up", "thumbs up"), "\u{2764}\u{FE0F}": ("heart", "hearts"),
        "\u{1F602}": ("laugh", "laughs"), "\u{1F62E}": ("surprise", "surprises"), "\u{1F389}": ("cheer", "cheers"),
    ]
    static func name(_ emoji: String, count: Int) -> String {
        guard let pair = names[emoji] else { return emoji }
        return count == 1 ? pair.0 : pair.1
    }
}

struct RoomReactions: Equatable {
    static let lasts: TimeInterval = 3
    /// At most this many kinds are up at once, the most tapped.
    static let kinds = 3
    /// More kinds than this held at once are not taken: the service sends five.
    static let held = 24

    private(set) var byPerson: [String: RoomPersonReaction] = [:]
    private(set) var hands: [String] = []
    private var audience = Tally()
    private var all = Tally()
    private var serial = 0

    /// The questions page only: the Mac’s edge and the web. In the order they appeared.
    var crowd: [RoomReactionGroup] { audience.shown }
    /// The questions page and the call’s emoji, no names: the audience screen and the recording.
    var everyone: [RoomReactionGroup] { all.shown }
    var isEmpty: Bool { byPerson.isEmpty && audience.groups.isEmpty && all.groups.isEmpty }

    mutating func person(_ id: String, _ emoji: String, at now: TimeInterval) {
        guard !emoji.isEmpty else { return }
        prune(at: now)
        serial += 1
        byPerson[id] = RoomPersonReaction(emoji: emoji, until: now + Self.lasts, serial: serial)
        all.add(emoji, 1, at: now)
    }

    /// Taps since the last time, not totals.
    mutating func taps(_ taps: [String: Int], at now: TimeInterval) {
        prune(at: now)
        for (emoji, count) in taps.sorted(by: { $0.key < $1.key }) where count > 0 && !emoji.isEmpty {
            audience.add(emoji, count, at: now)
            all.add(emoji, count, at: now)
        }
    }

    /// Every hand up now. Gives back the ones that just went up, in order.
    @discardableResult
    mutating func raised(_ up: [String]) -> [String] {
        let now = Set(up), before = Set(hands)
        hands.removeAll { !now.contains($0) }
        let new = up.filter { !before.contains($0) }
        hands += new
        return new
    }

    func hand(_ id: String) -> Int? { hands.firstIndex(of: id).map { $0 + 1 } }

    mutating func prune(at now: TimeInterval) {
        if byPerson.contains(where: { $0.value.until <= now }) { byPerson = byPerson.filter { $0.value.until > now } }
        audience.prune(at: now)
        all.prune(at: now)
    }

    /// When the next thing goes: what one timer waits for. Nil: nothing is up.
    func next(after now: TimeInterval) -> TimeInterval? {
        (byPerson.values.map(\.until) + audience.groups.map(\.until) + all.groups.map(\.until)).filter { $0 > now }.min()
    }

    /// Kinds in the order they appeared, each counted up in place until 3 s after its last.
    private struct Tally: Equatable {
        var groups: [RoomReactionGroup] = []

        var shown: [RoomReactionGroup] {
            guard groups.count > RoomReactions.kinds else { return groups }
            // The most tapped; of equals, the one already longer up.
            let most = groups.enumerated().sorted { ($1.element.count, $0.offset) < ($0.element.count, $1.offset) }
                .prefix(RoomReactions.kinds).map(\.offset).sorted()
            return most.map { groups[$0] }
        }

        mutating func add(_ emoji: String, _ count: Int, at now: TimeInterval) {
            let until = now + RoomReactions.lasts
            if let at = groups.firstIndex(where: { $0.emoji == emoji }) {
                groups[at].count = min(groups[at].count + count, 999_999)
                groups[at].until = until
            } else if groups.count < RoomReactions.held {
                groups.append(RoomReactionGroup(emoji: emoji, count: min(count, 999_999), until: until))
            }
        }

        mutating func prune(at now: TimeInterval) {
            if groups.contains(where: { $0.until <= now }) { groups.removeAll { $0.until <= now } }
        }
    }
}

/// The one quiet line when a hand goes up while Participants is closed.
enum RoomHandWords {
    static let lower = "Lower hand"
    static let raised = "Hand raised"
    static let show = "Show"

    static func said(_ names: [String]) -> String? {
        let firsts = names.map { String($0.split(separator: " ").first ?? "") }.filter { !$0.isEmpty }
        switch firsts.count {
        case 0: return nil
        case 1: return "\(firsts[0]) raised a hand"
        case 2: return "\(firsts[0]) and \(firsts[1]) raised a hand"
        default: return "\(firsts[0]) and \(firsts.count - 1) others raised a hand"
        }
    }
}

/// When the line is said: a hand already up as the call comes up is only shown, and several close together are one line.
struct RoomHandNews {
    /// A hand seen this soon after the call came up was up before.
    static let settles: TimeInterval = 3
    static let groups: TimeInterval = 10

    private var began: TimeInterval?
    private var recent: [(id: String, at: TimeInterval)] = []

    /// `new`: the hands that just went up; `up`: all up now. Gives the ids to name, nil for nothing to say.
    mutating func step(new: [String], up: [String], inCall: Bool, listIsOpen: Bool, now: TimeInterval) -> [String]? {
        guard inCall else { began = nil; recent = []; return nil }
        if began == nil { began = now }
        recent.removeAll { now - $0.at > Self.groups || !up.contains($0.id) }
        guard !new.isEmpty, now - (began ?? now) >= Self.settles else { return nil }
        if listIsOpen { recent = []; return nil }
        recent += new.map { ($0, now) }
        return recent.map(\.id)
    }
}

extension RoomModel {
    /// What is up, on the people as made; "Lower hand" only where this call lets us, first in the person’s menu.
    mutating func react(_ reactions: RoomReactions, canLower: Bool) {
        crowd = reactions.crowd
        for i in people.indices {
            let id = people[i].id
            people[i].reaction = reactions.byPerson[id]?.emoji
            people[i].hand = reactions.hand(id)
            let others = people[i].menu?.filter { $0 != .lowerHand }
            let lowers = canLower && people[i].hand != nil && !people[i].isYou
            people[i].menu = lowers ? [.lowerHand] + (others ?? []) : others
        }
    }

    /// The Participants list as it reads: you, then the hands in the order they went up, then the rest.
    var listed: [RoomPerson] {
        participants.enumerated().sorted { a, b in
            func place(_ p: RoomPerson) -> Int { p.isYou ? 0 : p.hand ?? Int.max }
            return (place(a.element), a.offset) < (place(b.element), b.offset)
        }.map(\.element)
    }

    var handsUp: Int { participants.filter { !$0.isYou && $0.hand != nil }.count }
}
