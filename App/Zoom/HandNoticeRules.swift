//
//  HandNoticeRules.swift
//  Greenroom
//
//  When the island says that somebody raised a hand, and in what words. Pure: no SDK,
//  no AppKit. HandNotice (App/UI) puts the answer on screen.
//
import Foundation

struct RaisedHand: Equatable {
    var id: UInt32
    var name: String
}

/// One message at a time: a hand that goes up while it shows joins it, a hand that goes
/// down leaves it, and each hand is told once for as long as it stays up.
struct HandNoticeState: Equatable {
    enum Change: Equatable { case none, show([RaisedHand]), hide }

    private(set) var showing: [RaisedHand] = []
    private var told: Set<UInt32> = []

    /// `raised` is every hand up now except your own.
    mutating func update(raised: [RaisedHand]) -> Change {
        let up = Set(raised.map(\.id))
        let new = raised.filter { !told.contains($0.id) }
        told = up
        let before = showing
        showing = before.filter { up.contains($0.id) } + new
        if showing == before { return .none }
        return showing.isEmpty ? .hide : .show(showing)
    }

    /// Answered, dismissed or timed out: these hands are not told again until they go down and up.
    mutating func closed() { showing = [] }
}

enum HandNoticeWords {
    static func title(_ hands: [RaisedHand]) -> String {
        let names = hands.map { $0.name.isEmpty ? "Someone" : $0.name }
        switch names.count {
        case 0: return ""
        case 1: return "\(names[0]) raised a hand"
        case 2: return "\(names[0]) and \(names[1]) raised their hands"
        default: return "\(names[0]) and \(names.count - 1) others raised their hands"
        }
    }

    static let detail = "Only you see this message."

    static func lower(count: Int) -> String { count > 1 ? "Lower all" : "Lower hand" }

    /// The number on the People button.
    static func badge(_ count: Int) -> String? { count <= 0 ? nil : (count > 99 ? "99+" : "\(count)") }

    static func spoken(_ count: Int) -> String? {
        count <= 0 ? nil : (count == 1 ? "1 hand raised" : "\(count) hands raised")
    }
}
