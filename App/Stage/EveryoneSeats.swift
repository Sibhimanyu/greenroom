//
//  EveryoneSeats.swift
//  Greenroom
//
//  The order of the other people in an Everyone box (docs/specs/studio-recording.md, R140): people keep their place,
//  someone new goes at the end, someone gone is removed and the rest close up. With more people than fit, the dwelled
//  speaker who is not visible swaps with the visible person who has been quiet longest. One value, held by the
//  program; the previews, the editor and the take's layout read the pictures it gives. Foundation only; the tests
//  compile this file as it is.
//
import Foundation

struct EveryoneSeats: Equatable {
    /// The places the swap keeps a speaker inside: with you in the box, the nine cells less yours (R13.1).
    static let visible = 8

    private(set) var order: [UInt32] = []

    /// R141: who can have a place: the others with a camera on who are not hidden, in the roster's order.
    static func eligible(others: [PanelPerson], hidden: Set<UInt32>, cameraOffToo: Bool = false) -> [UInt32] {
        others.filter { ($0.cameraOn || cameraOffToo) && !hidden.contains($0.id) }.map(\.id)
    }

    /// Brings the places up to date and gives them. `speaker` is the DWELLED speaker (`SpeakerDwell`), never the raw
    /// one; `recent` is who spoke, newest first. The same inputs twice change nothing.
    @discardableResult
    mutating func update(present: [UInt32], speaker: UInt32?, recent: [UInt32]) -> [UInt32] {
        let here = Set(present)
        order.removeAll { !here.contains($0) }
        var seated = Set(order)
        for id in present where seated.insert(id).inserted { order.append(id) }
        if let speaker, let at = order.firstIndex(of: speaker), at >= Self.visible {
            // Quietest: the furthest down `recent`, never spoke counting as longest; a tie takes the later place.
            func quiet(_ place: Int) -> (Int, Int) { (recent.firstIndex(of: order[place]) ?? Int.max, place) }
            if let place = (0..<Self.visible).max(by: { quiet($0) < quiet($1) }) { order.swapAt(place, at) }
        }
        return order
    }
}
