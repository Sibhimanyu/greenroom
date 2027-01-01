//
//  RoomLettingIn.swift
//  Greenroom Rooms
//
//  Who is being let in, from the press until they are no longer at the door. The one owner: every place that has
//  "Let in" draws what this writes on the door\u{2019}s people (`RoomKnock.lettingIn`, `.problem`). The call takes a
//  while to move somebody, and until then their button says so and asks nothing twice. Pure: time comes in.
//  The old app\u{2019}s rule is `WaitingAdmitRules`. Tests `Tests/RoomLettingInTests.swift`.
//

import Foundation

struct RoomLettingIn: Equatable {
    /// Asked for and still at the door this long: it did not work. Twice the old app\u{2019}s: a slow join is no failure.
    static let patience: TimeInterval = 10
    static let button = "Letting in\u{2026}"
    static func spoken(_ name: String) -> String { "Letting \(name) in" }

    private struct Asked: Equatable {
        var name: String
        var since: Date
    }

    private var asked: [String: Asked] = [:]
    /// It did not work for these, and they are still at the door: their button is back, with why.
    private(set) var failed: [String: String] = [:]

    func has(_ knock: String) -> Bool { asked[knock] != nil }

    /// A press. False while they are already being let in: nothing is asked again.
    @discardableResult
    mutating func begin(_ knock: String, _ name: String, now: Date) -> Bool {
        guard asked[knock] == nil else { return false }
        failed[knock] = nil
        asked[knock] = Asked(name: name, since: now)
        return true
    }

    /// Refused at once.
    mutating func refused(_ knock: String, words: String) {
        asked[knock] = nil
        failed[knock] = words
    }

    /// "Not now" or "Turn away": what was held about them is over.
    mutating func forget(_ knock: String) {
        asked[knock] = nil
        failed[knock] = nil
    }

    /// When somebody next runs out of time.
    var deadline: Date? { asked.values.map { $0.since + Self.patience }.min() }

    /// A look at the door. Whoever has gone is forgotten, in or not: nothing is said of them. Whoever has stayed
    /// too long has failed, and is returned, once, in the order they were asked for.
    mutating func sync(present: Set<String>, now: Date) -> [(knock: String, name: String)] {
        asked = asked.filter { present.contains($0.key) }
        failed = failed.filter { present.contains($0.key) }
        let late = asked.filter { now.timeIntervalSince($0.value.since) >= Self.patience }
            .sorted { ($0.value.since, $0.key) < ($1.value.since, $1.key) }
        for (knock, one) in late {
            asked[knock] = nil
            failed[knock] = RoomLetAll.said(failed: [one.name])
        }
        return late.map { ($0.key, $0.value.name) }
    }

    func mark(_ knocks: inout [RoomKnock]) {
        for i in knocks.indices {
            knocks[i].lettingIn = asked[knocks[i].id] != nil
            knocks[i].problem = failed[knocks[i].id]
        }
    }
}
