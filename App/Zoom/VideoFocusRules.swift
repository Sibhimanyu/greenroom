//
//  VideoFocusRules.swift
//  Greenroom
//
//  The window you are looking at gets the video budget first (owner decision,
//  2026-11-30, option A). Pure (no SDK, no AppKit): who is in front, who is
//  behind, and who gets which tier in that order.
//  Spec: docs/specs/video-subscriptions.md R5.6 to R5.9.
//
//  Rank:   front    the key window, else the frontmost one on screen
//          visible  the other windows with something showing, front to back
//          behind   minimised, off this desktop, or fully covered
//
//  A front or visible window is served at the tiers it wants, in that order;
//  the Gallery's page is chosen from the units left at its turn. A window that
//  is behind is capped: 90p, or no stream when the units are gone. The one
//  exception is a 720p place it already holds: 720p costs none of the 34
//  shared units, so it may stay (and comes back with no new request).
//
import CoreGraphics
import Foundation

/// What the app knows about one of its video windows.
struct FocusWindow: Equatable {
    var id: String
    /// The key window of the app, if it is one of ours.
    var isKey = false
    /// 0 is the frontmost window on screen; nil when it is not on this desktop's screen list.
    var zOrder: Int?
    var minimised = false
    /// 0...1: how much of it no other window covers.
    var visibleFraction: Double = 1
    /// The old, fixed order of the views (Active speaker first); breaks every tie.
    var tieBreak = 0
}

enum FocusRank: Int, Equatable {
    case front, visible, behind
}

struct FocusEntry: Equatable {
    var id: String
    var rank: FocusRank
}

enum FocusRules {
    /// Under this share showing, a window counts as covered.
    static let coveredBelow = 0.05

    static func isBehind(_ w: FocusWindow) -> Bool {
        w.minimised || w.zOrder == nil || w.visibleFraction < coveredBelow
    }

    /// Windows in the order they are served: the key window, the other windows
    /// showing in front-to-back order, then the ones behind.
    static func order(_ windows: [FocusWindow]) -> [FocusEntry] {
        func z(_ w: FocusWindow) -> Int { w.zOrder ?? Int.max }
        let showing = windows.filter { !isBehind($0) }.sorted {
            if $0.isKey != $1.isKey { return $0.isKey }
            return (z($0), $0.tieBreak, $0.id) < (z($1), $1.tieBreak, $1.id)
        }
        let behind = windows.filter(isBehind).sorted { ($0.tieBreak, $0.id) < ($1.tieBreak, $1.id) }
        return showing.enumerated().map { FocusEntry(id: $1.id, rank: $0 == 0 ? .front : .visible) }
            + behind.map { FocusEntry(id: $0.id, rank: .behind) }
    }

    /// The share of `frame` that no frame in `over` covers, sampled on a grid.
    static func visibleFraction(of frame: CGRect, over covers: [CGRect], samples: Int = 10) -> Double {
        guard frame.width > 0, frame.height > 0, samples > 0 else { return 0 }
        var open = 0
        for i in 0..<samples {
            for j in 0..<samples {
                let p = CGPoint(x: frame.minX + frame.width * (Double(i) + 0.5) / Double(samples),
                                y: frame.minY + frame.height * (Double(j) + 0.5) / Double(samples))
                if !covers.contains(where: { $0.contains(p) }) { open += 1 }
            }
        }
        return Double(open) / Double(samples * samples)
    }

    /// What a window behind may ask for: 90p, or the 720p it holds (R5.8).
    static func capped(_ r: VideoRequest) -> VideoRequest {
        var r = r
        if r.current == .p720, r.wanted == .p720 { return r }
        r.wanted = .p90
        r.floor = .p90
        return r
    }
}

/// Focus changes are noise until they last: a new order is used once it has
/// held for `hold` seconds (R5.9), so passing the mouse over windows does not
/// re-plan the budget. A window opening or closing is not noise.
struct FocusDebounce {
    var hold: TimeInterval = 1
    private(set) var committed: [FocusEntry] = []
    private var pending: [FocusEntry] = []
    private var pendingSince: Date?

    mutating func settle(_ observed: [FocusEntry], now: Date) -> [FocusEntry] {
        if committed.isEmpty || Set(committed.map(\.id)) != Set(observed.map(\.id)) {
            committed = observed; pending = []; pendingSince = nil
            return committed
        }
        if observed == committed { pending = []; pendingSince = nil; return committed }
        if observed != pending { pending = observed; pendingSince = now; return committed }
        if let since = pendingSince, now.timeIntervalSince(since) >= hold {
            committed = observed; pending = []; pendingSince = nil
        }
        return committed
    }

    mutating func reset() { self = FocusDebounce(hold: hold) }
}

enum FocusBudget {
    struct Result: Equatable {
        /// A tier per request key; nil when the budget is spent (or the window is behind and paused).
        var tiers: [String: VideoTier?] = [:]
        /// The shared units free when each window's turn came: the Gallery's page is sized from it.
        var freeUnits: [String: Int] = [:]
        /// Keys of places in windows that are behind and got no stream.
        var paused: Set<String> = []
    }

    /// Windows in `order` are served one after another. `requests(id, freeUnits)`
    /// gives a window's places for the units left at its turn (own video excluded).
    static func allocate(order: [FocusEntry], external: VideoUsage = VideoUsage(),
                         requests: (String, Int) -> [VideoRequest]) -> Result {
        var result = Result()
        var used = external
        for entry in order {
            let free = VideoBudget.smallUnitsFree(used: used)
            result.freeUnits[entry.id] = free
            var asks = requests(entry.id, free)
            if entry.rank == .behind { asks = asks.map(FocusRules.capped) }
            let chosen = VideoBudget.allocate(asks, external: used)
            for (key, tier) in chosen {
                result.tiers[key] = .some(tier)
                if let tier { used.take(tier) } else if entry.rank == .behind { result.paused.insert(key) }
            }
        }
        return result
    }
}

enum VideoPausedWords {
    /// On the name card of a place whose stream is paused because another window is in front (R5.8).
    static let behind = "Paused while another window is in front"
}
