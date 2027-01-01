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

    private var held = RoomAsked<String, String>()
    /// It did not work for these, and they are still at the door: their button is back, with why.
    var failed: [String: String] { held.failed }

    func has(_ knock: String) -> Bool { held.asked[knock] != nil }

    /// A press. False while they are already being let in: nothing is asked again.
    @discardableResult
    mutating func begin(_ knock: String, _ name: String, now: Date) -> Bool { held.begin(knock, name, now: now) }

    /// Refused at once.
    mutating func refused(_ knock: String, words: String) { held.refused(knock, words: words) }

    /// "Not now" or "Turn away": what was held about them is over.
    mutating func forget(_ knock: String) { held.forget(knock) }

    /// When somebody next runs out of time.
    var deadline: Date? { held.deadline(patience: Self.patience) }

    /// A look at the door. Whoever has gone is forgotten, in or not: nothing is said of them. Whoever has stayed
    /// too long has failed, and is returned, once, in the order they were asked for.
    mutating func sync(present: Set<String>, now: Date) -> [(knock: String, name: String)] {
        held.drop { knock, _ in !present.contains(knock) }
        return held.late(after: Self.patience, now: now) { _, name in RoomLetAll.said(failed: [name]) ?? "" }
            .map { ($0.key, $0.value) }
    }

    func mark(_ knocks: inout [RoomKnock]) {
        for i in knocks.indices {
            knocks[i].lettingIn = has(knocks[i].id)
            knocks[i].problem = failed[knocks[i].id]
        }
    }
}
