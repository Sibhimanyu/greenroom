//
//  RoomAskingRules.swift
//  Greenroom Rooms
//
//  One thing asks at a time, in the whole room, and on the island: everything that waits to be answered
//  (`RoomIslandRules.standing`), "Share your screen?" among them. Here is which of them is up; the island\u{2019}s desk
//  holds it and the room follows it (`RoomModel.turn`). Nothing lands on the count down. Pure; time comes in. Tests
//  `Tests/RoomAskingRulesTests.swift`.
//

import Foundation

/// Whose turn it is: the island\u{2019}s card with this key, or nothing.
enum RoomTurn: Equatable {
    case island(String)
    case nothing
}

/// A question waiting on the island, the most important first.
struct RoomQuestionWaiting: Equatable {
    var key: String
    var urgent = false

    /// Before everything: an urgent problem, the call ending, someone at the door.
    var isFirst: Bool { urgent || key.hasPrefix("door|") || key.hasPrefix("ending|") }
    var isShare: Bool { key.hasPrefix("share|") }
    /// Which audience a display gets decides what can be shared, so these come before the share as a room opens.
    var isDisplay: Bool { key.hasPrefix("display|") || key == "mirrored" }

    /// What makes it the same question though its words change: all the choices of one display, the door while the
    /// first in line is the same person.
    var slot: String {
        let parts = key.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        switch parts.first {
        case "door": return "door|" + (parts.count > 1 ? String(parts[1].prefix { $0 != "," }) : "")
        case "display": return "display|" + (parts.count > 1 ? parts[1] : "")
        case "ending": return "ending"
        // Asking, waiting, failed: one question.
        case "share": return "share"
        default: return key
        }
    }
}

/// One queue for the whole room. A question that is up stays until it is answered or put away; only what is first
/// takes its place, and it comes back after.
struct RoomAskingQueue {
    /// How long the share waits for the displays to be read.
    static let displaysWait: TimeInterval = 3
    /// Between one question and the next, so a second press meant for the first does nothing.
    static let gap: TimeInterval = 0.4

    private var up: String?
    private var upIsFirst = false
    private var aside: String?
    private var gapUntil: TimeInterval = -.infinity
    private var upSince: TimeInterval?
    /// The displays have been read, or have had their time. Stays so.
    private(set) var opened = false

    mutating func take(_ questions: [RoomQuestionWaiting], countingDown: Bool, roomUp: Bool,
                       displaysRead: Bool, at now: TimeInterval) -> RoomTurn {
        if roomUp && upSince == nil { upSince = now }
        if displaysRead || upSince.map({ now - $0 >= Self.displaysWait }) == true { opened = true }
        let waits = { (slot: String) in questions.contains { $0.slot == slot } }

        if let first = questions.first(where: \.isFirst) {
            if let was = up, was != first.slot {
                if waits(was) {
                    if !upIsFirst { aside = was }
                } else if !first.urgent {
                    (up, gapUntil) = (nil, now + Self.gap)
                }
            }
            if !first.urgent && now < gapUntil { return .nothing }
            (up, upIsFirst) = (first.slot, true)
            return .island(first.key)
        }
        // Nothing lands on the count down; what was up keeps its place.
        if countingDown { return .nothing }
        if let was = up {
            if waits(was) { return turn(was, questions) }
            (up, upIsFirst, gapUntil) = (nil, false, now + Self.gap)
        }
        if now < gapUntil { return .nothing }
        var next: String?
        if let kept = aside, waits(kept) { next = kept }
        // The share waits for the displays, and what comes after it waits behind it.
        else if let first = questions.first { next = first.isShare && !opened ? nil : first.slot }
        guard let next else { return .nothing }
        if next == aside || aside.map(waits) == false { aside = nil }
        (up, upIsFirst) = (next, false)
        return turn(next, questions)
    }

    private func turn(_ slot: String, _ questions: [RoomQuestionWaiting]) -> RoomTurn {
        questions.first { $0.slot == slot }.map { .island($0.key) } ?? .nothing
    }
}

extension RoomModel {
    /// "Share your screen?" is the question up now (before the queue has looked: it is, if there is one).
    var asksShare: Bool {
        guard shareAsk != nil, countdown == nil else { return false }
        switch turn {
        case nil: return true
        case .island(let key): return RoomQuestionWaiting(key: key).isShare
        case .nothing: return false
        }
    }
}
