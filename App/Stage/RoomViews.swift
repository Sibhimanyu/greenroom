//
//  RoomViews.swift
//  Greenroom Rooms
//
//  A room's two pictures (plans/rooms/briefs/day-8-my-view-stays.md): my view, which is always Auto with its own
//  memory and movement, and the recording, which is its own picture only while a separate layout is on. Otherwise
//  they are one. Turning the separate layout on starts the recording from where my view is, so nothing jumps;
//  turning it off glides the recording into my view and never moves my view.
//
//  Pure: Foundation and CoreGraphics only; the tests compile this file as it is.
//

import Foundation

struct RoomViews {
    struct Picture {
        /// The places at this moment, part way through a move.
        var shot: ResolvedShot
        var result: RoomAuto.Result
    }

    private struct One {
        var auto = RoomAuto()
        var motion = RoomStageLook.Motion()
        var edges = RoomEdges()

        mutating func draw(_ target: ResolvedShot, _ result: RoomAuto.Result, now: TimeInterval) -> Picture {
            Picture(shot: edges.apply(motion.step(target, now: now), talking: result.talking, now: now), result: result)
        }
    }

    private var mine = One()
    /// The recording's own, only while it is a separate picture or still gliding back into mine.
    private var other: One?
    /// The host\u{2019}s window while the count down shows what will be recorded, and on its way back to my view.
    private var shownInWindow: One?
    /// What the host\u{2019}s window shows instead of my view; nil: my view. Set by `step`.
    private(set) var window: Picture?
    /// Who has been heard, for a picture that is not on yet.
    var heard: RoomAuto { mine.auto }

    /// `inputs` carries the panel's pick; my view takes no notice of it. `place` gives a picture its places.
    /// `peek`: the host\u{2019}s window moves into the recording\u{2019}s layout; without it, back. Nothing else is touched.
    /// `tile`: the host\u{2019}s window moves to this instead of my view, which has the tile of what participants get
    /// (`RoomPictureTile`); the count down\u{2019}s picture comes first.
    mutating func step(_ inputs: RoomAuto.Inputs, separate: Bool, peek: Bool = false, now: TimeInterval,
                       tile: ((RoomShowing) -> (showing: RoomShowing, shot: ResolvedShot))? = nil,
                       place: (RoomShowing) -> ResolvedShot) -> (mine: Picture, recording: Picture) {
        let before = mine
        var plain = inputs
        plain.mode = .auto
        plain.alwaysIncludeMe = false
        plain.own = nil
        plain.showsWhoIsHere = true
        let result = mine.auto.step(plain, now: now)
        let target = place(result.picture)
        let my = mine.draw(target, result, now: now)
        window = nil
        // On its way back: the same moves, the other way, until it is my view again.
        func back() {
            guard var shown = shownInWindow else { return }
            let made = shown.draw(target, result, now: now)
            shownInWindow = made.shot == my.shot ? nil : shown
            window = shownInWindow == nil ? nil : made
        }
        if !(separate && peek) {
            if let tile {
                let made = tile(result.picture)
                var tiled = result
                tiled.picture = made.showing
                var shown = shownInWindow ?? before
                window = shown.draw(made.shot, tiled, now: now)
                shownInWindow = shown
            } else {
                back()
            }
        }
        guard separate || other != nil else { return (my, my) }
        var recording = other ?? before
        if separate {
            let picked = recording.auto.step(inputs, now: now)
            let made = recording.draw(place(picked.picture), picked, now: now)
            other = recording
            if peek {
                var shown = shownInWindow ?? before
                window = shown.draw(place(picked.picture), picked, now: now)
                shownInWindow = shown
            }
            return (my, made)
        }
        // "Same as my view": the recording takes Auto and glides there; then they are one again.
        recording.auto = mine.auto
        let made = recording.draw(target, result, now: now)
        other = made.shot == my.shot ? nil : recording
        return (my, made)
    }

    /// The room's look went away for a moment: nothing glides from where it was.
    mutating func still() {
        mine.motion = RoomStageLook.Motion()
        other?.motion = RoomStageLook.Motion()
        shownInWindow = nil
        window = nil
    }
}
