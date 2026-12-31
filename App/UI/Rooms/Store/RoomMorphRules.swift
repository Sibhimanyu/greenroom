//
//  RoomMorphRules.swift
//  Greenroom Rooms
//
//  Where the one shape is, and what shows in it, as the room turns into the bar and back (and the bar into the
//  small G). `p` runs from 0, the bigger place, to 1, the smaller; going back is the same values backwards.
//  Bar/RoomMorph draws it.
//

import CoreGraphics
import Foundation

/// A spring that never passes its end, and turns round from wherever it is.
struct RoomMorphSpring: Equatable {
    var from: Double
    var to: Double
    /// Per second, as it stood when this started: what was moving keeps its way for a moment before it turns.
    var speed: Double = 0
    var duration: Double

    /// Stiff enough that what is left at `duration` cannot be seen.
    private var rate: Double { 8 / max(duration, 0.001) }

    private var terms: (a: Double, b: Double) {
        let a = from - to
        return (a, speed + rate * a)
    }

    func value(at time: Double) -> Double {
        if time <= 0 { return from }
        if time >= duration { return to }
        let (a, b) = terms
        return min(max(to + (a + b * time) * exp(-rate * time), 0), 1)
    }

    func velocity(at time: Double) -> Double {
        if time >= duration { return 0 }
        let t = max(time, 0)
        let (a, b) = terms
        return (b - rate * (a + b * t)) * exp(-rate * t)
    }

    /// The same movement, now going to `end`.
    func turned(to end: Double, at time: Double) -> RoomMorphSpring {
        RoomMorphSpring(from: value(at: time), to: end, speed: velocity(at: time), duration: duration)
    }
}

enum RoomMorphRules {
    struct End: Equatable {
        var rect: CGRect
        var radius: CGFloat
    }

    struct Shape: Equatable {
        /// The card. Standing still (Reduce Motion) it stays at the bigger place and a second one fades in at the other.
        var card: End
        var cardOpacity: Double = 1
        var secondOpacity: Double = 0
        /// How far the card\u{2019}s ground has gone to the smaller place\u{2019}s.
        var ground: Double
        /// What the bigger place shows, and what the smaller one does.
        var first: Double
        var last: Double
    }

    /// `lingers`: the bigger place is the room, whose picture stays while the shape is still big. The bar\u{2019}s
    /// buttons, on the way to the G, are gone by half-way, before the shape cuts them.
    static func shape(_ p: Double, from a: End, to b: End, still: Bool = false, lingers: Bool = true) -> Shape {
        let p = unit(p)
        if still {
            return Shape(card: a, cardOpacity: 1 - p, secondOpacity: p, ground: 0, first: 1 - p, last: p)
        }
        let t = CGFloat(p)
        func mix(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x + (y - x) * t }
        let rect = CGRect(x: mix(a.rect.minX, b.rect.minX), y: mix(a.rect.minY, b.rect.minY),
                          width: mix(a.rect.width, b.rect.width), height: mix(a.rect.height, b.rect.height))
        let radius = min(mix(a.radius, b.radius), rect.width / 2, rect.height / 2)
        return Shape(card: End(rect: rect, radius: radius),
                     ground: unit(p * 1.5),
                     // The smaller one comes over the last third.
                     first: 1 - unit(lingers ? (p - 0.4) / 0.45 : p * 2),
                     last: unit((p - 2.0 / 3) * 3))
    }

    /// A picture in the card at its own shape: covering it, its top at the card\u{2019}s top. Bottom-left coordinates.
    static func fill(_ picture: CGSize, in card: CGSize) -> CGRect {
        guard picture.width > 0, picture.height > 0 else { return CGRect(origin: .zero, size: card) }
        let scale = max(card.width / picture.width, card.height / picture.height)
        let size = CGSize(width: picture.width * scale, height: picture.height * scale)
        return CGRect(x: (card.width - size.width) / 2, y: card.height - size.height,
                      width: size.width, height: size.height)
    }

    /// The 16 by 9 picture in the middle of its view, as `ProgramPicture` lays it.
    static func board(in area: CGRect) -> CGRect {
        let width = min(area.width, area.height * 16 / 9), height = width * 9 / 16
        return CGRect(x: area.midX - width / 2, y: area.midY - height / 2, width: width, height: height)
    }

    /// One clear window on each display the two places touch, as big as both of them there.
    static func windows(_ a: CGRect, _ b: CGRect, screens: [CGRect], room: CGFloat) -> [CGRect] {
        let both = a.union(b).insetBy(dx: -room, dy: -room)
        return screens.compactMap {
            let part = both.intersection($0)
            return part.isNull || part.isEmpty ? nil : part.integral
        }
    }

    private static func unit(_ x: Double) -> Double { min(max(x, 0), 1) }
}
