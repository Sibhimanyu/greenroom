//
//  ReactionsRules.swift
//  Greenroom
//
//  The Mac's side of the audience's reactions (docs/specs/crew-catalyst-sync.md K9.3, K9.4): the service counts taps in closed
//  10-second buckets; the Mac pulls `reactions?after=<t>` and keeps them with the session as `reactions.json`
//  (`{buckets, lastT, set}`), merged by `t`. Foundation only, so the tests compile this file as it is:
//
//   - decoding a `reactions` answer and a `reactionSet` nudge or answer;
//   - `merge`: upsert by `t`, `lastT` (the newest CLOSED bucket) only grows, the open bucket at End is saved but does not move it;
//   - `reactions.json`: tolerant of a file that is missing, empty or half-written;
//   - the read-only summary the session page shows (totals per emoji, the busiest moment).
//
import Foundation

enum ReactionsRules {
    static let fileName = "reactions.json"
    /// A pull that keeps returning full answers is cut after this many rounds.
    static let maxRounds = 20

    struct Bucket: Codable, Equatable {
        /// Server ms at the bucket's start.
        var t: Int64
        /// Seconds into the take at the bucket's start, nil when no take was running.
        var take: Double?
        var counts: [String: Int]
    }

    struct ChosenSet: Codable, Equatable {
        var enabled: Bool
        var emoji: [String]
    }

    struct File: Codable, Equatable {
        var buckets: [Bucket] = []
        /// The newest closed bucket the Mac has: the next pull asks for what is after it.
        var lastT: Int64 = 0
        var set: ChosenSet?
    }

    struct Answer: Equatable {
        var buckets: [Bucket]
        var last: Int64
        var more: Bool
        var open: Bucket?
    }

    private static func whole(_ any: Any?) -> Int64? {
        guard let n = any as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() else { return nil }
        return n.int64Value
    }

    static func decodeBucket(_ any: Any?) -> Bucket? {
        guard let o = any as? [String: Any], let t = whole(o["t"]), t > 0 else { return nil }
        var counts: [String: Int] = [:]
        for (emoji, n) in (o["counts"] as? [String: Any]) ?? [:] {
            if let v = whole(n), v > 0, !emoji.isEmpty { counts[emoji] = Int(v) }
        }
        let take = (o["take"] as? NSNumber).flatMap { CFGetTypeID($0) == CFBooleanGetTypeID() ? nil : $0.doubleValue }
        return Bucket(t: t, take: take, counts: counts)
    }

    static func decodeAnswer(_ data: Data) -> Answer? {
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let list = o["buckets"] as? [Any] else { return nil }
        let buckets = list.compactMap(decodeBucket)
        return Answer(buckets: buckets, last: whole(o["last"]) ?? buckets.last?.t ?? 0, more: (o["more"] as? Bool) ?? false, open: decodeBucket(o["open"]))
    }

    /// `{enabled, emoji}` from the nudge's data, the `reaction-set` answer or the file; nil unless there are exactly five emoji.
    static func decodeSet(_ any: Any?) -> ChosenSet? {
        guard let o = any as? [String: Any], let emoji = o["emoji"] as? [String], emoji.count == 5 else { return nil }
        return ChosenSet(enabled: (o["enabled"] as? Bool) ?? true, emoji: emoji)
    }

    /// Takes in a pull. Buckets are upserted by `t` and kept in order; `lastT` follows the answer's `last` (only up). The open bucket
    /// (`open`, read at End session) is saved too but never moves `lastT`.
    static func merge(_ file: File, buckets: [Bucket], last: Int64?, open: Bucket? = nil) -> File {
        var byT = Dictionary(uniqueKeysWithValues: file.buckets.map { ($0.t, $0) })
        for b in buckets { byT[b.t] = b }
        if let open { byT[open.t] = open }
        var next = file
        next.buckets = byT.values.sorted { $0.t < $1.t }
        next.lastT = max(file.lastT, last ?? 0, buckets.map(\.t).max() ?? 0)
        return next
    }

    static func encode(_ file: File) -> Data? {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return try? e.encode(file)
    }

    static func decode(_ data: Data?) -> File {
        guard let data, let f = try? JSONDecoder().decode(File.self, from: data) else { return File() }
        return f
    }

    static func query(after: Int64) -> [(String, String)] { [("after", String(max(0, after)))] }

    // MARK: What the session page shows

    struct Summary: Equatable {
        /// Emoji and their total taps, most first (ties by the emoji so the order is steady).
        var totals: [(emoji: String, count: Int)]
        var total: Int
        /// Seconds into the take of the busiest 10 s, nil when none had a take time.
        var busiestAt: Double?

        static func == (a: Summary, b: Summary) -> Bool {
            a.total == b.total && a.busiestAt == b.busiestAt && a.totals.map(\.emoji) == b.totals.map(\.emoji) && a.totals.map(\.count) == b.totals.map(\.count)
        }
    }

    /// Nil when nobody tapped.
    static func summary(_ file: File) -> Summary? {
        var sums: [String: Int] = [:]
        var best: (n: Int, take: Double?)?
        for b in file.buckets {
            let n = b.counts.values.reduce(0, +)
            for (e, c) in b.counts { sums[e, default: 0] += c }
            if n > 0, n > (best?.n ?? 0) { best = (n, b.take) }
        }
        let total = sums.values.reduce(0, +)
        guard total > 0 else { return nil }
        let totals = sums.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map { (emoji: $0.key, count: $0.value) }
        return Summary(totals: totals, total: total, busiestAt: best?.take)
    }
}
