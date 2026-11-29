//
//  VideoSubscriptionRules.swift
//  Greenroom
//
//  How an element asks Zoom for a person's video, and how long it keeps it, as
//  pure rules (docs/specs/video-subscriptions.md R2.7, R5.2, R7.6, R12). No SDK,
//  no AppKit: the callers pass `now`, sizes in backing pixels and plain tiers.
//
//  The lesson of 2026-11-23 to 2026-11-29 (E3.12): setting `userid` subscribes
//  the element at the size its view has. A setResolution 0 to 2 s later that
//  changes the size is a second subscription request on the same element, and
//  Zoom refused it with code 7 in 17 of the 18 refusals since 344e42b. The same
//  setResolution asked again 8 s later was accepted 10 times out of 10. So the
//  first request is the `userid` alone, a tier change waits, and a code 7 is
//  asked again after the queue's spacing, not after the 8 s wait.
//
import Foundation

/// The resolution the SDK picks by itself from a view's height (E2.2), before any
/// setResolution. 1080p is a level here, never a tier Greenroom asks for (R5.1).
enum VideoSizeLevel: Int, Comparable {
    case p90 = 90, p180 = 180, p360 = 360, p720 = 720, p1080 = 1080

    static func < (a: VideoSizeLevel, b: VideoSizeLevel) -> Bool { a.rawValue < b.rawValue }

    /// R5.2: from the host's height in backing pixels: 850 or more 1080p, 720 or
    /// more 720p, 360 or more 360p, 180 or more 180p, else 90p.
    static func of(heightPixels h: Double) -> VideoSizeLevel {
        if h >= 850 { return .p1080 }
        if h >= 720 { return .p720 }
        if h >= 360 { return .p360 }
        if h >= 180 { return .p180 }
        return .p90
    }

    /// The tier this level holds; nil for 1080p, which Greenroom never keeps.
    var tier: VideoTier? { VideoTier(rawValue: rawValue) }
}

/// R2.7: what an element asks for once its view is in a visible window.
enum VideoFirstAsk {
    /// A tier change waits this long after the `userid` that subscribed the
    /// element. Refusals were seen 0, 1 and 2 s after it (log seconds, so up to
    /// 2.99 s); asks 8 s after it were all accepted (E3.12).
    static let lowerAfter: TimeInterval = 4

    enum Plan: Equatable {
        /// The `userid` was the one request: the view's size picked this tier.
        case sizeOnly(VideoTier)
        /// The size would take more than the place may hold: one setResolution
        /// down to `tier`, no earlier than `at`.
        case lower(to: VideoTier, at: Date)

        /// The tier the place holds once the plan is done.
        var tier: VideoTier {
            switch self {
            case .sizeOnly(let t): return t
            case .lower(let t, _): return t
            }
        }

        /// A setResolution pins the tier: the SDK no longer follows the view's size (E2.3).
        var pinned: Bool { if case .lower = self { return true } else { return false } }
    }

    /// `wish` is what the budget gave the place (R5.3). Never above the size
    /// level (R5.2: "a bigger resolution may cause subscribing fail", and every
    /// upward setResolution in the log was refused when asked early). Own video
    /// gets no setResolution at all (R2.5: 39 of 39 first calls failed).
    static func plan(wish: VideoTier, heightPixels: Double, ownVideo: Bool, userSetAt: Date) -> Plan {
        let level = VideoSizeLevel.of(heightPixels: heightPixels)
        if ownVideo { return .sizeOnly(min(wish, level.tier ?? .p720)) }
        if let held = level.tier, held <= wish { return .sizeOnly(held) }
        return .lower(to: min(wish, .p720), at: userSetAt.addingTimeInterval(lowerAfter))
    }
}

/// Which SDK request an element made last, so a refusal knows what it refused (R7.6).
enum VideoRequestKind: String, Equatable {
    /// Setting `userid` (made, or a new person on the same element).
    case user
    case resolution
    /// An explicit subscribeVideo(YES), made only while the data type is None (R2.3).
    case subscribe
}

/// R12: elements a closed window gave back, kept subscribed for a while so the
/// same window, or another showing the same person, draws at once.
enum WarmVideo {
    /// How long a warm element is kept.
    static let keepFor: TimeInterval = 60
    /// At most this many at once; the oldest goes first.
    static let maxEntries = 6
}

struct WarmVideoEntry<Handle: Hashable>: Equatable {
    let handle: Handle
    let user: UInt32
    /// The tier it holds against the budget.
    let tier: VideoTier
    /// Your own picture: free, never counted (E2.1).
    let free: Bool
    let parkedAt: Date
}

struct WarmVideoPool<Handle: Hashable> {
    typealias Entry = WarmVideoEntry<Handle>
    private(set) var entries: [Entry] = []

    var isEmpty: Bool { entries.isEmpty }

    /// Keeps `entry`. Returns what must be released now: the oldest past the cap.
    mutating func park(_ entry: Entry) -> [Handle] {
        entries.removeAll { $0.handle == entry.handle }
        entries.append(entry)
        var out: [Handle] = []
        while entries.count > WarmVideo.maxEntries { out.append(entries.removeFirst().handle) }
        return out
    }

    /// The warm element for `user` that holds exactly `tier`, if any: reusing it
    /// needs no request at all. A different tier would be a setResolution on a
    /// drawing element, and upward ones wait on the probe (R5.4), so those are
    /// not reused. Expired entries are never handed out.
    mutating func take(user: UInt32, tier: VideoTier, at now: Date) -> Entry? {
        guard let i = entries.firstIndex(where: {
            $0.user == user && $0.tier == tier && now.timeIntervalSince($0.parkedAt) < WarmVideo.keepFor
        }) else { return nil }
        return entries.remove(at: i)
    }

    /// Forgets one entry (it was refused while warm). True when it was there.
    mutating func remove(_ handle: Handle) -> Bool {
        let before = entries.count
        entries.removeAll { $0.handle == handle }
        return entries.count != before
    }

    /// Kept for `keepFor`, then released.
    mutating func expire(at now: Date) -> [Handle] {
        let old = entries.filter { now.timeIntervalSince($0.parkedAt) >= WarmVideo.keepFor }
        entries.removeAll { now.timeIntervalSince($0.parkedAt) >= WarmVideo.keepFor }
        return old.map(\.handle)
    }

    /// People who left the meeting.
    mutating func drop(usersNotIn present: Set<UInt32>) -> [Handle] {
        let gone = entries.filter { !present.contains($0.user) }
        entries.removeAll { !present.contains($0.user) }
        return gone.map(\.handle)
    }

    /// The meeting ended: everything goes.
    mutating func drain() -> [Handle] {
        defer { entries = [] }
        return entries.map(\.handle)
    }

    /// What the warm elements hold against the budget (own video is free).
    var usage: VideoUsage {
        var usage = VideoUsage()
        for e in entries where !e.free { usage.take(e.tier) }
        return usage
    }

    /// Budget pressure: warm elements count against the budget but rank below
    /// every live place. While any live request would get less than it would with
    /// no warm elements at all, the oldest warm element is released.
    mutating func evictions(for requests: [VideoRequest], external: VideoUsage) -> [Handle] {
        let unhindered = VideoBudget.allocate(requests, external: external)
        var out: [Handle] = []
        while !entries.isEmpty {
            var withWarm = external
            for (tier, n) in usage.counts { for _ in 0..<n { withWarm.take(tier) } }
            let got = VideoBudget.allocate(requests, external: withWarm)
            let short = requests.contains { r in
                let free = unhindered[r.key] ?? nil
                let now = got[r.key] ?? nil
                guard let free else { return false }
                return now.map { $0 < free } ?? true
            }
            guard short else { break }
            // The oldest paid entry; a free one never hinders anyone.
            guard let i = entries.firstIndex(where: { !$0.free }) else { break }
            out.append(entries.remove(at: i).handle)
        }
        return out
    }
}
