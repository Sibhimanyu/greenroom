//
//  RoomPictureCount.swift
//  Greenroom
//
//  What a call draws, counted, and said once a minute in the log so that one call can be compared with the next. Counting
//  is a lock and an addition, from any queue; the line is asked for by the log's own look (`RoomStallWatch`), no timer.
//

import Foundation

final class RoomPictureCount: @unchecked Sendable {

    enum Kind: Int, CaseIterable { case audience, myView, people, recorder, matte }

    static let shared = RoomPictureCount()
    static let every: TimeInterval = 60

    private let lock = NSLock()
    private var counts = [Int](repeating: 0, count: Kind.allCases.count)
    private var since: TimeInterval?

    func add(_ kind: Kind, _ count: Int = 1) {
        lock.lock(); counts[kind.rawValue] += count; lock.unlock()
    }

    /// Nil until a minute has passed since the last one, and for a minute in which nothing was drawn.
    func line(at: TimeInterval) -> String? {
        lock.lock(); defer { lock.unlock() }
        guard let from = since else { since = at; return nil }
        let span = at - from
        guard span >= Self.every else { return nil }
        let had = counts
        since = at
        counts = [Int](repeating: 0, count: Kind.allCases.count)
        guard had.contains(where: { $0 > 0 }) else { return nil }
        let rate = { (kind: Kind) in String(format: "%.1f", Double(had[kind.rawValue]) / span) }
        return "Pictures a second: audience \(rate(.audience)), my view \(rate(.myView)), people \(rate(.people)), "
            + "recorder \(rate(.recorder)); matte \(rate(.matte))."
    }
}
