//
//  RoomLiveScene.swift
//  Greenroom Rooms
//
//  How the live page moves, as plain values stepped in time (plans/rooms/briefs/night-4-live-builder.md, Part M).
//  A screen or a part is one thing for its whole life: every change only gives its springs somewhere new to go, so it
//  keeps the speed it has. One spring, with no swing past. Five motions: arrive, move, grow, swap, leave. Nothing moves
//  unless its place really changed. Stepped by the screen\u{2019}s own clock while something moves, and by a test or a
//  film at any rate. Pure.
//

import CoreGraphics
import Foundation

struct RoomLiveSpring: Equatable {
    var value: Double
    var velocity = 0.0
    var target: Double
    /// Seconds to one swing; a damping of 1 goes there without swinging past.
    var response = 0.38
    var damping = 1.0

    init(_ value: Double, to target: Double? = nil, response: Double = 0.38, damping: Double = 1) {
        self.value = value
        self.target = target ?? value
        self.response = response
        self.damping = damping
    }

    var still: Bool { abs(value - target) < 0.0006 && abs(velocity) < 0.006 }

    mutating func step(_ dt: Double) {
        if still { value = target; velocity = 0; return }
        let w = 2 * Double.pi / response
        var left = dt
        while left > 0 {
            let h = min(left, 1.0 / 240)
            velocity += (-w * w * (value - target) - 2 * damping * w * velocity) * h
            value += velocity * h
            left -= h
        }
    }

    mutating func snap() { value = target; velocity = 0 }
}

/// A rectangle of four springs.
struct RoomLiveBoxSpring: Equatable {
    var x, y, w, h: RoomLiveSpring

    init(_ r: CGRect) {
        x = RoomLiveSpring(r.minX); y = RoomLiveSpring(r.minY)
        w = RoomLiveSpring(r.width); h = RoomLiveSpring(r.height)
    }

    var rect: CGRect { CGRect(x: x.value, y: y.value, width: w.value, height: h.value) }
    var target: CGRect {
        get { CGRect(x: x.target, y: y.target, width: w.target, height: h.target) }
        set { x.target = newValue.minX; y.target = newValue.minY; w.target = newValue.width; h.target = newValue.height }
    }
    var still: Bool { x.still && y.still && w.still && h.still }
    mutating func step(_ dt: Double) { x.step(dt); y.step(dt); w.step(dt); h.step(dt) }
    mutating func snap() { x.snap(); y.snap(); w.snap(); h.snap() }
}

struct RoomLiveScene: Equatable {
    struct Part: Equatable {
        var role: RoomLayoutRole
        var shape: LayerShape
        /// Shares of the card\u{2019}s picture.
        var box: RoomLiveBoxSpring
        /// 0 gone, 1 there. Taken away it goes to 0, and back from wherever it is when wanted again.
        var appear: RoomLiveSpring
        var wait = 0.0
        var lift = RoomLiveSpring(0)

        var leaving: Bool { appear.target == 0 }

        /// Where it is drawn, in shares of the picture, and how solid.
        var drawn: (rect: CGRect, opacity: Double) {
            let there = min(max(appear.value, 0), 1)
            return (box.rect.scaled(0.9 + 0.1 * there), there)
        }
    }

    struct Card: Equatable {
        var screen: RoomLiveScreen
        /// The card\u{2019}s picture, in the stage\u{2019}s points.
        var box: RoomLiveBoxSpring
        /// 0 gone, 1 there.
        var open: RoomLiveSpring
        var name: RoomLiveSpring
        var wait = 0.0
        /// Seconds the green edge has left, and how much of it shows.
        var lit = 0.0
        var edge = RoomLiveSpring(0)
        var lift = RoomLiveSpring(0)
        var parts: [Part] = []
        /// Two of its parts are changing sides.
        var passing = false

        /// Back to front. While two change sides the larger goes behind; at rest it is as the layout has them.
        var stacked: [Part] {
            guard passing else { return parts }
            return parts.sorted { $0.box.target.width * $0.box.target.height > $1.box.target.width * $1.box.target.height }
        }

        var leaving: Bool { open.target == 0 }
        var opacity: Double { min(max(open.value, 0), 1) }
        /// Where the card is drawn.
        var rect: CGRect { box.rect.scaled(0.92 + 0.08 * opacity) }

        /// The picture inside a card drawn at `rect`.
        static func picture(_ rect: CGRect) -> CGRect {
            let inset = rect.width * 0.016
            return rect.insetBy(dx: inset, dy: inset * 9 / 16)
        }

        /// A share of the picture, in the stage\u{2019}s points.
        static func place(_ unit: CGRect, in card: CGRect) -> CGRect {
            let inner = picture(card)
            return CGRect(x: inner.minX + unit.minX * inner.width, y: inner.minY + unit.minY * inner.height,
                          width: unit.width * inner.width, height: unit.height * inner.height)
        }
    }

    struct Ghost: Equatable {
        var screen: RoomLiveScreen
        var rect: CGRect
        var life = 0.4
    }

    /// What the page should come to.
    struct Target: Equatable {
        var cards: [RoomLiveScreen: CGRect] = [:]
        var parts: [RoomLiveScreen: [RoomLayoutPart]] = [:]
        /// The order new parts were said in.
        var order: [RoomLayoutRole] = []
        var lifted: [(RoomLiveScreen, RoomLayoutRole?)] = []
        var lit: Set<RoomLiveScreen> = []
        /// Moved a little: show where it was.
        var nudged: Set<RoomLiveSpot> = []

        static func == (a: Target, b: Target) -> Bool {
            a.cards == b.cards && a.parts == b.parts && a.order == b.order && a.lit == b.lit && a.nudged == b.nudged
                && a.lifted.map { "\($0.0)\($0.1?.rawValue ?? "")" } == b.lifted.map { "\($0.0)\($0.1?.rawValue ?? "")" }
        }
    }

    static let othersStart = 0.06, partStagger = 0.05, litTime = 1.5
    /// A share of the picture: a part asked to go less far than this stays where it is.
    static let realMove = 0.025

    var cards: [Card] = []
    /// The faintest first, so that one coming or going passes under one that is there.
    var stacked: [Card] { cards.sorted { $0.opacity < $1.opacity } }
    var ghosts: [Ghost] = []
    var reduced = false

    private static func unit(_ r: UnitRect) -> CGRect { CGRect(x: r.x, y: r.y, width: r.w, height: r.h) }
    private func presence() -> RoomLiveSpring { RoomLiveSpring(0, to: 1, response: reduced ? 0.2 : 0.38) }

    mutating func aim(_ target: Target) {
        // The ones there already start first, so the newcomer never lands on them.
        for i in cards.indices {
            var card = cards[i]
            if let rect = target.cards[card.screen] {
                card.open.target = 1
                if !rect.close(to: card.box.target, within: 2) { card.box.target = rect }
                if reduced { card.box.snap() }
                aimParts(&card, target)
            } else {
                card.open.target = 0
                card.lit = 0
            }
            cards[i] = card
        }
        for screen in RoomLiveScreen.allCases where !cards.contains(where: { $0.screen == screen }) {
            guard let rect = target.cards[screen] else { continue }
            var card = Card(screen: screen, box: RoomLiveBoxSpring(rect), open: presence(),
                            name: RoomLiveSpring(0, to: 1))
            card.wait = cards.isEmpty || reduced ? 0 : Self.othersStart
            aimParts(&card, target)
            cards.append(card)
        }
        for i in cards.indices where !cards[i].leaving {
            let screen = cards[i].screen
            // Only what the last thing said is about wears the ring.
            if target.lit.contains(screen) { cards[i].lit = Self.litTime } else if !target.lit.isEmpty { cards[i].lit = 0 }
            cards[i].lift.target = target.lifted.contains { $0.0 == screen && $0.1 == nil } ? 1 : 0
        }
        cards.sort { RoomLiveScreen.allCases.firstIndex(of: $0.screen)! < RoomLiveScreen.allCases.firstIndex(of: $1.screen)! }
    }

    /// Whether anything on the card is really somewhere else. Then every part goes exactly to its place, so the gaps
    /// between them stay true; otherwise nobody stirs.
    private func changed(_ card: Card, _ wanted: [RoomLayoutPart], _ nudged: Set<RoomLiveSpot>) -> Bool {
        let here = card.parts.filter { !$0.leaving }
        if here.count != wanted.count { return true }
        return wanted.contains { part in
            guard let now = here.first(where: { $0.role == part.known }) else { return true }
            return nudged.contains(RoomLiveSpot(screen: card.screen, role: now.role))
                || !Self.unit(part.rect).close(to: now.box.target, within: Self.realMove)
        }
    }

    private mutating func aimParts(_ card: inout Card, _ target: Target) {
        let wanted = target.parts[card.screen] ?? []
        let move = changed(card, wanted, target.nudged)
        var moved: [(from: CGRect, to: CGRect)] = []
        for i in card.parts.indices {
            let role = card.parts[i].role
            guard let part = wanted.first(where: { $0.known == role }) else {
                card.parts[i].appear.target = 0
                card.parts[i].lift.target = 0
                card.parts[i].wait = 0
                continue
            }
            card.parts[i].appear.target = 1
            card.parts[i].shape = part.drawnShape
            card.parts[i].lift.target = target.lifted.contains { $0.0 == card.screen && $0.1 == role } ? 1 : 0
            let to = Self.unit(part.rect), from = card.parts[i].box.rect
            guard move, to != card.parts[i].box.target else { continue }
            if target.nudged.contains(RoomLiveSpot(screen: card.screen, role: role)) && !reduced {
                ghosts.removeAll { $0.screen == card.screen }
                ghosts.append(Ghost(screen: card.screen, rect: from))
            }
            moved.append((from, to))
            card.parts[i].box.target = to
            if reduced { card.parts[i].box.snap() }
        }
        if !reduced && Self.cross(moved.map { ($0.from, $0.to) }) { card.passing = true }
        var fresh = wanted.filter { part in !card.parts.contains { $0.role == part.known } }
        fresh.sort { (target.order.firstIndex(of: $0.known!) ?? 99) < (target.order.firstIndex(of: $1.known!) ?? 99) }
        for (n, part) in fresh.enumerated() {
            let to = Self.unit(part.rect)
            // In from a little way toward the side it will sit on.
            var start = to
            if abs(to.midX - 0.5) >= abs(to.midY - 0.5) { start.origin.x += to.midX >= 0.5 ? 0.06 : -0.06 }
            else { start.origin.y += to.midY >= 0.5 ? 0.08 : -0.08 }
            var box = RoomLiveBoxSpring(reduced ? to : start)
            box.target = to
            card.parts.append(Part(role: part.known!, shape: part.drawnShape, box: box, appear: presence(),
                                   wait: reduced ? 0 : Double(n) * Self.partStagger))
        }
        // As the layout has them, back to front.
        card.parts.sort { a, b in
            (wanted.firstIndex { $0.known == a.role } ?? -1) < (wanted.firstIndex { $0.known == b.role } ?? -1)
        }
    }

    /// Whether two of them change sides: they go straight through each other.
    private static func cross(_ moved: [(from: CGRect, to: CGRect)]) -> Bool {
        moved.enumerated().contains { n, a in
            moved.dropFirst(n + 1).contains { b in
                (a.from.midX - b.from.midX) * (a.to.midX - b.to.midX) < -0.02
                    || (a.from.midY - b.from.midY) * (a.to.midY - b.to.midY) < -0.02
            }
        }
    }

    /// It can go no further: a small push against the edge, and back.
    mutating func bump(_ spot: RoomLiveSpot, _ way: RoomLiveDirection?) {
        guard !reduced, let c = cards.firstIndex(where: { $0.screen == spot.screen }),
              let p = cards[c].parts.firstIndex(where: { $0.role == spot.role }) else { return }
        switch way {
        case .left: cards[c].parts[p].box.x.velocity -= 0.8
        case .right: cards[c].parts[p].box.x.velocity += 0.8
        case .up: cards[c].parts[p].box.y.velocity -= 1.1
        case .down: cards[c].parts[p].box.y.velocity += 1.1
        case nil: cards[c].parts[p].lift.velocity += 9
        }
    }

    var moving: Bool {
        !ghosts.isEmpty || cards.contains { card in
            card.lit > 0 || card.wait > 0 || !card.box.still || !card.open.still || !card.name.still || !card.lift.still
                || !card.edge.still || card.parts.contains { $0.wait > 0 || !$0.box.still || !$0.appear.still || !$0.lift.still }
        }
    }

    mutating func step(_ dt: Double) {
        for i in cards.indices {
            var card = cards[i]
            card.box.step(dt)
            card.lift.step(dt)
            card.lit = max(0, card.lit - dt)
            card.edge.target = card.lit > 0.25 ? 1 : 0
            card.edge.step(dt)
            var left = dt
            if card.wait > 0 {
                let used = min(card.wait, left)
                card.wait -= used
                left -= used
            }
            if left > 0 {
                card.open.step(left)
                card.name.step(left)
            }
            for p in card.parts.indices {
                var t = left
                if card.parts[p].wait > 0 {
                    let used = min(card.parts[p].wait, t)
                    card.parts[p].wait -= used
                    t -= used
                }
                guard t > 0 else { continue }
                card.parts[p].box.step(t)
                card.parts[p].appear.step(t)
                card.parts[p].lift.step(t)
            }
            if card.parts.allSatisfy(\.box.still) { card.passing = false }
            card.parts.removeAll { $0.leaving && $0.appear.value < 0.02 }
            cards[i] = card
        }
        cards.removeAll { $0.leaving && $0.open.value < 0.02 }
        for i in ghosts.indices { ghosts[i].life -= dt }
        ghosts.removeAll { $0.life <= 0 }
    }

    /// Everything where it is going, at once.
    mutating func settle() {
        for _ in 0..<600 where moving { step(1.0 / 60) }
        for i in cards.indices { cards[i].lit = 0; cards[i].edge = RoomLiveSpring(0) }
    }
}

/// What may still change is held for a moment before anything moves for it. Words still being spoken wait until they
/// stay the same, so that a word put right, or a place still being said, moves nothing. An answer\u{2019}s steps, a tenth
/// of a second apart, are gathered into one movement. Settled words and presses go through at once. Pure.
struct RoomLiveGather: Equatable {
    enum Pace: Equatable { case now, speaking, naming, answering }
    /// `named`: a part has been said and its side may still be coming.
    static let spoken = 0.6, named = 1.4, answered = 0.18

    private(set) var shown: [RoomLiveScreen: [RoomLayoutPart]] = [:]
    private var held: [RoomLiveScreen: [RoomLayoutPart]]? = nil
    private var left = 0.0

    var waiting: Bool { held != nil }

    mutating func hear(_ screens: [RoomLiveScreen: [RoomLayoutPart]], _ pace: Pace) {
        if pace == .now || screens == shown {
            shown = screens
            held = nil
        } else if screens != held {
            // A new guess starts the wait again; a further step joins the one already counting.
            if pace == .speaking { left = Self.spoken }
            else if pace == .naming { left = Self.named }
            else if held == nil { left = Self.answered }
            held = screens
        } else if pace == .speaking {
            left = min(left, Self.spoken)
        }
    }

    /// True when what was held is now to be shown.
    mutating func step(_ dt: Double) -> Bool {
        guard let waiting = held else { return false }
        left -= dt
        guard left <= 0 else { return false }
        shown = waiting
        held = nil
        return true
    }
}

extension CGRect {
    /// The same rectangle, larger or smaller about its middle.
    func scaled(_ k: Double) -> CGRect { insetBy(dx: width * (1 - k) / 2, dy: height * (1 - k) / 2) }

    func close(to other: CGRect, within slack: CGFloat) -> Bool {
        abs(minX - other.minX) <= slack && abs(minY - other.minY) <= slack
            && abs(width - other.width) <= slack && abs(height - other.height) <= slack
    }
}
