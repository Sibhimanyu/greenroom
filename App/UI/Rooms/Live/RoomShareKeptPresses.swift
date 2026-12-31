//
//  RoomShareKeptPresses.swift
//  Greenroom Rooms
//
//  The one owner of a room\u{2019}s opening question: it asks once, does what the answer says through the share\u{2019}s own
//  presses, and keeps what is really shared. Foundation only, so the tests drive it with a fake.
//

import Foundation

@MainActor protocol RoomShareKeptHands: AnyObject {
    /// `windows` is asked for only when a window is kept: listing them is not free.
    func shareFacts(windows: Bool) -> RoomShareFacts
    /// What you share and can be seen coming in now, to keep; nil while nothing is, or it is a laptop\u{2019}s.
    var sharedNow: RoomKeptShare? { get }
    func shareStep(_ step: RoomShareStep)
}

@MainActor final class RoomShareKeptPresses {
    private weak var hands: RoomShareKeptHands?
    private(set) var ask: RoomShareAsk?
    /// An answer is being done: the share\u{2019}s own presses redraw the room, which must not move the question on.
    private var doing = false

    /// "Share again": what went away by itself and may be offered back.
    private(set) var back = RoomShareAgain()
    private var listed: TimeInterval = -.infinity
    /// Listing windows is not free: while one is waited for it is looked for this often.
    static let look: TimeInterval = 2

    var redraw: () -> Void = {}
    var clock: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

    init(hands: RoomShareKeptHands) { self.hands = hands }

    /// The room has just come up. True: the card has the recording, which waits for the answer.
    func open(_ kept: RoomKeptShare?, record: Bool) -> Bool {
        end()
        guard let hands, kept?.on == true else { return false }
        ask = RoomShareAsk.opening(kept, record: record, facts: facts(hands, kept))
        return ask?.record == true
    }

    /// The room closed.
    func end() { (ask, back, listed) = (nil, RoomShareAgain(), -.infinity) }

    /// The beat: the line that offers it back, or nil.
    func again(_ shared: RoomKeptShare?) -> String? {
        guard !doing, let hands else { return nil }
        var facts = hands.shareFacts(windows: false)
        let now = clock()
        // A shared window is looked at too, for its name: at once when it is new, then now and then.
        let watched = facts.sharing && shared?.what == .window && (shared != back.last || now - listed >= Self.look)
        let waited = back.gone?.what == .window && now - listed >= Self.look
        let windows = watched || waited || (!facts.sharing && back.last?.what == .window)
        if windows { (facts, listed) = (hands.shareFacts(windows: true), now) }
        back.follow(facts, windows: windows, shared: shared, at: now)
        return back.offer(facts, at: now).map(RoomShareAgain.words)
    }

    func shareAgain() {
        guard !doing, let hands else { return }
        let step = back.take(hands.shareFacts(windows: back.gone?.what == .window), at: clock())
        if let step { perform([step]) }
        redraw()
    }

    /// You stopped sharing: nothing of it is looked for.
    func forget() { back.forget() }

    func notAgain() {
        back.notAgain()
        redraw()
    }

    private func facts(_ hands: RoomShareKeptHands, _ kept: RoomKeptShare?) -> RoomShareFacts {
        hands.shareFacts(windows: kept?.what == .window && ask?.isDone != true)
    }

    /// The beat: what the answer is waiting for, and the card as it is now.
    func follow() -> RoomShareCard? {
        guard let hands, var now = ask, !now.isDone else { return nil }
        if doing { return nil }
        let steps = now.follow(facts(hands, now.kept), at: clock())
        ask = now
        perform(steps)
        return now.isDone ? nil : now.card(facts(hands, now.kept))
    }

    func press(_ choice: RoomShareChoice) {
        guard !doing, let hands, var now = ask, !now.isDone else { return }
        let steps = now.press(choice, facts: facts(hands, now.kept))
        ask = now
        perform(steps)
        if steps.contains(where: \.shares) {
            var after = now
            let more = after.tried(facts(hands, after.kept), at: clock())
            ask = after
            perform(more)
        }
        redraw()
    }

    private func perform(_ steps: [RoomShareStep]) {
        doing = true
        steps.forEach { hands?.shareStep($0) }
        doing = false
    }
}

private extension RoomShareStep {
    var shares: Bool {
        switch self {
        case .screen, .window, .whiteboard: return true
        case .chooseWindow, .record, .stopShare: return false
        }
    }
}
