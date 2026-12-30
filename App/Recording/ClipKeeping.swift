//
//  ClipKeeping.swift
//  Greenroom Rooms
//
//  What the last five minutes need beside the encoder: when you were muted, by the time a block was spoken rather than
//  the time it is written, and the reactions of those minutes, to be written beside a clip. Foundation only.
//  Tests: `Tests/RoomLastFiveTests.swift`.
//

import Foundation

/// The stretches you were muted, on the host clock. Sound waits its turn on a queue, so what was said while muted may
/// be written after Unmute was pressed: each block is asked about its own time.
struct MuteLog {
    /// Far longer than sound can wait (`SoundBacklog`, about ten seconds).
    static let remembered = 600.0
    private var stretches: [(from: Double, to: Double)] = []

    mutating func set(_ muted: Bool, at now: Double) {
        let open = stretches.last.map { $0.to == .infinity } == true
        if muted, !open { stretches.append((now, .infinity)) }
        if !muted, open { stretches[stretches.count - 1].to = now }
        stretches.removeAll { $0.to < now - Self.remembered }
    }

    /// Whether any of the block starting at `time` was spoken while muted.
    func muted(from time: Double, seconds: Double) -> Bool {
        stretches.contains { time < $0.to && time + max(seconds, 0) > $0.from }
    }
}

/// The reactions of the last minutes, on the buffer's clock (host time minus pauses).
struct ClipReactions {
    private var kept: [(at: Double, entry: ReactionLogEntry)] = []

    mutating func add(_ entry: ReactionLogEntry, at: Double, window: Double) {
        kept.append((at, entry))
        kept.removeAll { $0.at < at - window - 5 }
    }

    mutating func empty() { kept = [] }
    var count: Int { kept.count }

    /// Those of the clip that ends at `end` and lasts `seconds`, placed from its start.
    func within(end: Double, seconds: Double) -> [ReactionLogEntry] {
        let start = end - seconds
        return kept.filter { $0.at >= start && $0.at <= end + 1 }.map { item in
            var entry = item.entry
            entry.positionMs = max(0, Int((min(item.at, end) - start) * 1000))
            entry.paused = nil
            return entry
        }
    }
}
