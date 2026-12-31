//
//  RoomWatchReactionRules.swift
//  Greenroom Rooms
//
//  The reactions graph on the Watch page, as numbers: the shape along the line, what is under the pointer, and the
//  one sentence a screen reader is given. No names and no raised hands are in what comes here.
//

import Foundation

/// What came in one short stretch of a recording: how many of each emoji.
struct RoomWatchReaction: Equatable {
    /// Where the stretch begins, seconds of what is playing.
    var seconds: Double
    var counts: [String: Int]

    var sum: Int { counts.values.reduce(0, +) }
}

enum RoomWatchReactionRules {
    /// How long a stretch is, as counted.
    static let step = 10.0

    static func total(_ reactions: [RoomWatchReaction]) -> Int { reactions.reduce(0) { $0 + $1.sum } }

    /// How many points the shape has, whatever the length.
    static func points(_ total: Double) -> Int { min(120, max(60, Int(total / step))) }

    /// The shape\u{2019}s heights, 0 to 1 of the tallest, smoothed a little.
    static func shape(_ reactions: [RoomWatchReaction], total: Double) -> [Double] {
        let count = points(total)
        guard total > 0 else { return [] }
        var bins = [Double](repeating: 0, count: count)
        for one in reactions where one.seconds >= 0 && one.seconds < total {
            let middle = min(one.seconds + step / 2, total)
            bins[min(count - 1, Int(middle / total * Double(count)))] += Double(one.sum)
        }
        // Wider for a short recording, where one stretch is several points long.
        let sigma = max(1, 0.6 * step / total * Double(count))
        let reach = Int((sigma * 3).rounded(.up))
        let smooth = (0..<count).map { at in
            (-reach...reach).reduce(0.0) { sum, offset in
                guard bins.indices.contains(at + offset) else { return sum }
                return sum + bins[at + offset] * exp(-Double(offset * offset) / (2 * sigma * sigma))
            }
        }
        let tallest = smooth.max() ?? 0
        return tallest > 0 ? smooth.map { $0 / tallest } : smooth
    }

    /// What is at a second of the line: the stretches within one point of it, added up, and where the fullest of them
    /// begins. nil where nothing is.
    static func at(_ seconds: Double, in reactions: [RoomWatchReaction], total: Double) -> RoomWatchReaction? {
        let half = max(step, total / Double(points(total))) / 2
        let near = reactions.filter { abs($0.seconds + step / 2 - seconds) <= half }
        guard let fullest = near.max(by: { $0.sum < $1.sum }) else { return nil }
        let counts = near.reduce(into: [String: Int]()) { all, one in all.merge(one.counts, uniquingKeysWith: +) }
        return RoomWatchReaction(seconds: fullest.seconds, counts: counts)
    }

    /// The most first.
    static func ordered(_ counts: [String: Int]) -> [(emoji: String, count: Int)] {
        counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    /// The first of the fullest stretches.
    static func busiest(_ reactions: [RoomWatchReaction]) -> RoomWatchReaction? {
        reactions.max { $0.sum != $1.sum ? $0.sum < $1.sum : $0.seconds > $1.seconds }
    }

    /// The next stretch from `seconds` that way, for the arrows; nil at the end.
    static func next(from seconds: Double?, forward: Bool, in reactions: [RoomWatchReaction]) -> Double? {
        let all = reactions.map(\.seconds).sorted()
        guard let seconds else { return forward ? all.first : all.last }
        return forward ? all.first { $0 > seconds } : all.last { $0 < seconds }
    }

    static func sentence(_ reactions: [RoomWatchReaction]) -> String {
        let count = total(reactions)
        guard let most = busiest(reactions) else { return "No reactions." }
        return "\(RoomsWords.count(count, "reaction")). The most at \(RoomsClock.mmss(Int(most.seconds)))."
    }
}
