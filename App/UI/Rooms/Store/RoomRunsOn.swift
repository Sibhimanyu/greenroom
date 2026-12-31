//
//  RoomRunsOn.swift
//  Greenroom Rooms
//
//  "Say it runs on Greenroom": the one owner of who is told, when and how. One line to Everyone a minute after the
//  first participant is in; whoever comes later is told privately, once. One of these lasts an opening of the room, so
//  a reconnect or Restart call never starts over. Kept in memory only. Pure: the clock is given.
//

import Foundation

struct RoomRunsOn: Equatable {
    static let setting = "Say it runs on Greenroom"
    static let settingLine = "One short chat message, with a link for feedback. People who join later get it privately."
    static let sentAutomatically = "Sent automatically"
    static let opening = "This meeting runs on Greenroom. Feedback: "

    static let afterFirst: TimeInterval = 60
    static let afterJoining: TimeInterval = 20
    static let spacing: TimeInterval = 1
    static let retryAfter: TimeInterval = 5
    /// This many people refused in a row and no more are tried in this call.
    static let enoughRefusals = 3

    static func words(_ link: String) -> String { opening + link }
    static func isLine(_ text: String) -> Bool { text.hasPrefix(opening + "https://") }
    static func isLine(_ line: RoomChatLine) -> Bool { line.mine && isLine(line.text) }

    /// `base` is what the service last said room links start with: its own page ("…/go/#") until a short address is
    /// set there, and then that address forwards `feedback` as it does a room.
    static func link(base: String?, origin: String) -> String {
        if let base, !base.contains("#"), base.hasPrefix("https://") {
            return (base.hasSuffix("/") ? base : base + "/") + "feedback"
        }
        return origin + "/feedback"
    }

    // MARK: Who

    private static func key(_ name: String) -> String { name.trimmingCharacters(in: .whitespaces).lowercased() }

    struct Person: Equatable {
        var id: UInt32
        var name: String
        /// The same across a rejoin (`RoomPickRules.ref`).
        var ref: String
    }

    /// The call\u{2019}s own participants: never a Moderator or Operator, and never your own other device.
    static func participants(_ guests: [(id: UInt32, name: String, persistentID: String?)], helpers: Set<String>,
                             myName: String) -> [Person] {
        guests.filter { !helpers.contains("zoom:\($0.id)") && key($0.name) != key(myName) }
            .map { Person(id: $0.id, name: $0.name, ref: RoomPickRules.ref(persistentID: $0.persistentID, userID: $0.id)) }
    }

    // MARK: Sending

    /// What the call lets you send.
    struct Can: Equatable {
        var everyone = true
        var one = true
    }

    enum Send: Equatable {
        case everyone
        case one(UInt32)
    }

    private struct Waiting: Equatable {
        var person: Person
        var due: Date
        var refused = false
    }

    private var seenRefs: Set<String> = []
    private var seenNames: Set<String> = []
    private var firstIn: Date?
    /// The line to Everyone has gone, or never will.
    private(set) var everyoneDone = false
    private var everyoneRefused = false
    private var everyoneNotBefore: Date?
    private var queue: [Waiting] = []
    private var lastSent: Date?
    private var refusals = 0
    private var stopped = false
    /// Asked of the caller and not yet answered.
    private var asked: Send?
    private var lateOnly = true
    /// Who was told privately, in order, and when the last was.
    private(set) var told: [String] = []
    private(set) var toldAt: Date?

    /// What to send now, if anything. `present` nil: there is no call to send in. Answer with `answered`.
    mutating func next(present: [Person]?, on: Bool, can: Can, now: Date) -> Send? {
        asked = nil
        guard let present else {
            // Refusals were that call\u{2019}s.
            (stopped, refusals) = (false, 0)
            if !on { queue = []; firstIn = nil }
            return nil
        }
        // Somebody there before is never told again; unsure (the same name) counts as there before.
        var fresh: [Person] = []
        for person in present {
            let name = Self.key(person.name)
            if !seenRefs.contains(person.ref) && !seenNames.contains(name) { fresh.append(person) }
            seenRefs.insert(person.ref)
            seenNames.insert(name)
        }
        guard on else {
            queue = []
            (firstIn, everyoneNotBefore) = (nil, nil)
            return nil
        }
        if !everyoneDone { return everyone(present, can: can, now: now) }
        if !stopped { queue += fresh.map { Waiting(person: $0, due: now + Self.afterJoining) } }
        // Whoever has left is not told when they come back.
        if !present.isEmpty { queue.removeAll { waiting in !present.contains { $0.ref == waiting.person.ref } } }
        if !can.one { queue = [] }
        if let lastSent, now.timeIntervalSince(lastSent) < Self.spacing { return nil }
        guard let head = queue.first, head.due <= now,
              let there = present.first(where: { $0.ref == head.person.ref }) else { return nil }
        asked = .one(there.id)
        return asked
    }

    private mutating func everyone(_ present: [Person], can: Can, now: Date) -> Send? {
        guard !present.isEmpty else { firstIn = nil; return nil }
        let first = firstIn ?? now
        firstIn = first
        guard now.timeIntervalSince(first) >= Self.afterFirst, everyoneNotBefore.map({ now >= $0 }) ?? true else { return nil }
        if can.everyone {
            asked = .everyone
            return asked
        }
        privatelyInstead(present, can: can, now: now)
        return nil
    }

    /// No line to Everyone in this call: each gets it privately.
    private mutating func privatelyInstead(_ present: [Person], can: Can, now: Date) {
        everyoneDone = true
        lateOnly = false
        if can.one { queue = present.map { Waiting(person: $0, due: now) } }
    }

    /// Whether what `next` asked for went. A refusal is tried once more, then left.
    mutating func answered(went: Bool, present: [Person], can: Can, now: Date) {
        switch asked {
        case .everyone:
            if went {
                everyoneDone = true
            } else if !everyoneRefused {
                everyoneRefused = true
                everyoneNotBefore = now + Self.retryAfter
            } else {
                privatelyInstead(present, can: can, now: now)
            }
        case .one:
            guard !queue.isEmpty else { break }
            lastSent = now
            if went {
                told.append(queue.removeFirst().person.name)
                toldAt = now
                refusals = 0
            } else if !queue[0].refused {
                queue[0].refused = true
                queue[0].due = now + Self.retryAfter
            } else {
                queue.removeFirst()
                refusals += 1
                if refusals >= Self.enoughRefusals { (stopped, queue) = (true, []) }
            }
        case nil: break
        }
        asked = nil
    }

    // MARK: Your chat

    static func tally(_ count: Int, late: Bool) -> String {
        "Sent privately to \(count) \(count == 1 ? "person" : "people")" + (late ? " who joined later" : "")
    }

    /// The one grey line in Everyone, after the last private one.
    var note: RoomChatLine? {
        guard !told.isEmpty else { return nil }
        var line = RoomChatLine(id: "runsOn:sent", name: "Greenroom", text: Self.tally(told.count, late: lateOnly))
        line.at = toldAt
        line.quiet = true
        line.toNames = told
        return line
    }

    /// Your chat as it lists the private ones: no conversation of their own. One is there, above what they wrote, once
    /// that person has a conversation. `note` goes in at its time.
    static func shown(_ lines: [RoomChatLine], note: RoomChatLine?) -> [RoomChatLine] {
        let talking = Set(lines.filter { !isLine($0) }.compactMap(\.partner))
        var out = lines.filter { line in
            guard isLine(line), line.partner != nil || line.privateWith != nil else { return true }
            return line.partner.map(talking.contains) == true
        }
        if let note {
            let at = note.at ?? .distantPast
            out.insert(note, at: out.firstIndex { ($0.at ?? .distantPast) > at } ?? out.endIndex)
        }
        return out
    }
}
