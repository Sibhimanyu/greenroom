//
//  RoomShareAgain.swift
//  Greenroom Rooms
//
//  "LG TV is back." with Share again (day 26). A shared screen or window that went away by itself is watched for; when
//  that same screen, or a window of that app with exactly that title, is here again, it is offered once. Never shared
//  by itself, never guessed. Foundation only.
//

import Foundation

struct RoomShareAgain: Equatable {
    static let button = "Share again", notNow = "Not now"
    /// How long it must be back before it is said: long enough for a new screen\u{2019}s own question to come first.
    static let settled: TimeInterval = 1

    /// What is shared, as last seen.
    private(set) var last: RoomKeptShare?
    /// Which window that is cannot be told by its name: its title is another now, or two have had it.
    private var renamed = false
    private var twinned = false
    /// What went away by itself.
    private(set) var gone: RoomKeptShare?
    private var backSince: TimeInterval?
    /// Not now, for this return.
    private var said = false

    /// `windows`: whether `facts.windows` was listed this time; without it nothing is known about a window.
    mutating func follow(_ facts: RoomShareFacts, windows: Bool, shared: RoomKeptShare?, at now: TimeInterval) {
        if facts.sharing {
            (gone, backSince, said) = (nil, nil, false)
            // While the screen is being pulled out the capture may move to another: that one does not take its place.
            if let shared, !(last.map { $0.what == .screen && !Self.here($0, facts) } ?? false) {
                if shared != last { (renamed, twinned) = (false, false) }
                last = shared
            }
            if windows, let last, last.what == .window { watch(last, facts) }
            return
        }
        if let was = last {
            if was.what == .window && !windows { return }
            last = nil
            // Still here: it was not lost. A whiteboard, or a window there is any doubt about, is never looked for.
            let unsure = was.what == .window && (renamed || twinned || !RoomShareAsk.titled(was, in: facts.windows).isEmpty)
            if Self.canReturn(was, facts) && !unsure && !Self.here(was, facts) { (gone, backSince, said) = (was, nil, false) }
        }
        if facts.someoneElseShares { gone = nil }
        guard let gone, gone.what != .window || windows else { return }
        if Self.here(gone, facts) {
            if backSince == nil { backSince = now }
        } else {
            (backSince, said) = (nil, false)
        }
    }

    /// What to offer now.
    func offer(_ facts: RoomShareFacts, at now: TimeInterval) -> RoomKeptShare? {
        guard !said, !facts.sharing, let gone, let backSince, now - backSince >= Self.settled else { return nil }
        if gone.what == .screen && (!Self.here(gone, facts) || facts.taken.contains(gone.display)) { return nil }
        return gone
    }

    mutating func notAgain() { said = true }

    /// You stopped sharing, by any way there is.
    mutating func forget() { self = RoomShareAgain() }

    /// While a window is shared: what it is called now, and whether another has the same name.
    private mutating func watch(_ kept: RoomKeptShare, _ facts: RoomShareFacts) {
        if RoomShareAsk.titled(kept, in: facts.windows).count > 1 { twinned = true }
        // Not in the list: it has just closed, so what it was last called stands.
        if let now = facts.windows.first(where: { $0.id == facts.sharedWindow }) { renamed = now.title != kept.title }
    }

    /// Share again was pressed: what to share, if it is still here.
    mutating func take(_ facts: RoomShareFacts, at now: TimeInterval) -> RoomShareStep? {
        guard let kept = offer(facts, at: now) else { return nil }
        let step: RoomShareStep?
        switch kept.what {
        case .screen: step = .screen(kept.display)
        case .window: step = RoomShareAsk.window(kept, in: facts.windows).map { .window($0.id) }
        case .whiteboard: step = nil
        }
        if step != nil { (gone, backSince) = (nil, nil) }
        return step
    }

    static func words(_ kept: RoomKeptShare) -> String {
        let name = kept.what == .window ? kept.title : kept.name
        return "\(name.isEmpty ? "The screen" : name) is back."
    }

    private static func canReturn(_ kept: RoomKeptShare, _ facts: RoomShareFacts) -> Bool {
        switch kept.what {
        case .screen: return !kept.display.isEmpty
        case .window: return facts.allowed && !kept.title.isEmpty
        case .whiteboard: return false
        }
    }

    private static func here(_ kept: RoomKeptShare, _ facts: RoomShareFacts) -> Bool {
        switch kept.what {
        case .screen: return facts.displays.contains { $0.id == kept.display }
        case .window: return RoomShareAsk.window(kept, in: facts.windows) != nil
        case .whiteboard: return true
        }
    }
}

extension RoomModel {
    /// The last in line: after the door, "Share your screen?" and a new screen\u{2019}s question, never on the count down.
    static func saysAgain(asking: RoomAsking?, countdown: Int?) -> Bool { asking == nil && countdown == nil }
}
