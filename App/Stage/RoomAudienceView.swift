//
//  RoomAudienceView.swift
//  Greenroom Rooms
//
//  An own layout as the audience screen draws it: the recording's parts and their rules (`RoomAuto`), at the page's own
//  shape, with its own glides and talking edges. The render queue's own; nothing is made unless the screen shows one.
//
//  With `keepsPlaces` (the audience screen; not One picture) the layout is always drawn as it is: a part with nothing
//  yet has a placeholder under the place, until what comes has faded in over it (`RoomPlaceholderRules`).
//

import CoreGraphics
import Foundation

struct RoomAudienceView {
    var keepsPlaces = false
    private var auto = RoomAuto()
    private var motion = RoomStageLook.Motion()
    private var edges = RoomEdges()
    /// A share that drops is held as the audience screen\u{2019}s other pictures are, so a short drop never blinks.
    private var screenHold = RoomAudienceHold()
    private var wasShare = false

    /// The places on a page of `size`. Nil: the layout waits for something (a screen part and no screen), and the page
    /// shows the room as the recording would; never with `keepsPlaces`. `filled`: the cards of words that have any.
    mutating func step(_ layout: RoomOwnLayout, _ live: RoomAuto.Inputs, _ sources: DirectorSources, on size: CGSize,
                       background: ShotBackground, now: TimeInterval,
                       filled: Set<RoomLayoutRole> = []) -> (picture: RoomShowing, shot: ResolvedShot)? {
        var inputs = live
        var sources = sources
        inputs.mode = layout.mode
        inputs.own = layout
        inputs.alwaysIncludeMe = false
        inputs.editing = false
        inputs.keepsPlaces = keepsPlaces
        if keepsPlaces {
            if live.screen { wasShare = sources.shareOn }
            inputs.screen = screenHold.holds(live.screen, at: now)
            // Held: the box is the same one, and whoever draws it keeps the last picture.
            if inputs.screen && !live.screen { sources.shareOn = wasShare; sources.ownerScreenOn = !wasShare }
        }
        let result = auto.step(inputs, now: now)
        guard result.picture.kind == .own else { return nil }
        var boxes = RoomStageLook.ownBoxes(layout, result.picture, sources, on: size, audience: true, closesUp: !keepsPlaces)
        if keepsPlaces {
            // A card with nothing to say is left to its placeholder.
            let silent = Set(layout.parts.filter { $0.known?.isPanel == true && !RoomPlaceholder.has($0, placed: [:], filled: filled) }
                .map { RoomStageLook.ownBox + $0.id })
            boxes.removeAll { silent.contains($0.id) }
        }
        let shot = ResolvedShot(background: background, boxes: boxes, fellBackToStage: false,
                                ground: RoomGround.colour(layout.ground))
        var moved = edges.apply(motion.step(shot, now: now), talking: result.talking, now: now)
        if keepsPlaces { moved.boxes = Self.held(layout, moved.boxes, target: boxes, on: size) }
        return (result.picture, moved)
    }

    /// `boxes` with a placeholder under every part whose own is not there, or not all the way there.
    static func held(_ layout: RoomOwnLayout, _ boxes: [ResolvedBox], target: [ResolvedBox], on size: CGSize) -> [ResolvedBox] {
        func of(_ part: RoomLayoutPart, _ box: ResolvedBox) -> Bool {
            let id = RoomStageLook.ownBox + part.id
            return box.id == id || box.id.hasPrefix(id + "-")
        }
        var out = boxes
        let parts = layout.parts.filter { $0.known != nil }
        for (index, part) in parts.enumerated() {
            let mine = out.filter { of(part, $0) }
            if target.contains(where: { of(part, $0) }), !mine.isEmpty, mine.allSatisfy({ $0.opacity >= 0.999 }) { continue }
            // Under its own place, and under whatever lies over the part.
            let above = parts[index...]
            let at = out.firstIndex { box in above.contains { of($0, box) } } ?? out.count
            var hold = RoomStageLook.placeholder(part, on: size)
            let ground = RoomGround(word: layout.ground)
            if ground.isDark { hold.label = "dark" } else if ground == .sand { hold.label = "sand" }
            out.insert(hold, at: at)
        }
        return out
    }

    /// The same parts in the same places, whatever their ids and names: one picture does for both.
    static func same(_ a: RoomOwnLayout?, _ b: RoomOwnLayout) -> Bool {
        guard let a, a.parts.count == b.parts.count, RoomGround(word: a.ground) == RoomGround(word: b.ground) else { return false }
        return zip(a.parts, b.parts).allSatisfy {
            $0.role == $1.role && $0.rect == $1.rect && $0.shape == $1.shape && $0.whole == $1.whole && $0.picture == $1.picture
        }
    }
}
