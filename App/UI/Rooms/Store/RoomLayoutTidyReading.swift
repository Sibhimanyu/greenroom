//
//  RoomLayoutTidyReading.swift
//  Greenroom Rooms
//
//  What "Tidy up" knows of a part (the shape it keeps, the smallest it is readable at) and how it reads an
//  arrangement, so that two can be compared. Pure: the tests compile this file as it is.
//

import CoreGraphics
import Foundation

extension RoomLayoutTidy {
    // MARK: A part to place

    struct Item {
        let part: RoomLayoutPart
        let role: RoomLayoutRole
        /// Width over height it wants.
        let aspect: Double
        /// Words and many people take the shape of their place, within these; a picture keeps its own.
        let range: ClosedRange<Double>?
        /// The smallest it is still readable at, in page pixels.
        let least: CGSize

        /// A panel of yours (`RoomPartShape`).
        let isTall: Bool

        init(_ part: RoomLayoutPart, shapes: RoomSourceShapes, mine: Bool = false) {
            self.part = part
            role = part.known ?? .picture
            isTall = RoomPartShape.isTall(part.known, mine: mine)
            let round = part.drawnShape == .circle
            if isTall {
                // Alone it may be as wide as its screen.
                (aspect, range, least) = (0.6, 0.3...3.6, CGSize(width: 340, height: 260))
                return
            }
            switch role {
            case .everyone: (aspect, range, least) = (16.0 / 9, 0.55...3.6, CGSize(width: 360, height: 200))
            case .chat, .list: (aspect, range, least) = (0.75, 0.45...1.9, CGSize(width: 420, height: 260))
            case .question: (aspect, range, least) = (2.2, 0.8...6, CGSize(width: 420, height: 150))
            case .code: (aspect, range, least) = (0.8, 0.65...1.25, CGSize(width: 260, height: 260))
            default:
                let own = round ? 1 : shapes.shape(of: part) ?? (role.isOwnCamera ? shapes.camera : nil) ?? RoomSourceShapes.usual
                aspect = own
                range = nil
                let short: CGFloat = round ? 150 : 124, long: CGFloat = round ? 150 : 210
                least = own >= 1 ? CGSize(width: long, height: short) : CGSize(width: short, height: long)
            }
        }

        var isWords: Bool { role.isPanel }
        var isFace: Bool { role == .me || role == .second || role == .talking || role == .next }

        /// The largest box of its shape in `slot`, in the middle of it.
        func fit(_ slot: CGRect) -> CGRect {
            guard slot.width > 0, slot.height > 0 else { return CGRect(origin: slot.origin, size: .zero) }
            let slotted = Double(slot.width / slot.height)
            let shape = range.map { min(max(slotted, $0.lowerBound), $0.upperBound) } ?? aspect
            let w = min(slot.width, slot.height * shape), h = w / shape
            return CGRect(x: slot.midX - w / 2, y: slot.midY - h / 2, width: w, height: h)
        }
    }

    // MARK: The reading

    /// How each pair lies: left, level or right; above, level or below; alike, bigger or much bigger; or a corner of it.
    struct Reading {
        struct Pair {
            var x = 0, y = 0, size = 0
            /// +1: the first is a corner inset of the second; -1 the other way round.
            var inset = 0
        }
        var pairs: [Pair] = []
        /// Which third of the page each part's middle is in.
        var places: [(x: Int, y: Int)] = []

        init(_ rects: [CGRect], page: CGSize) {
            func third(_ at: CGFloat, _ all: CGFloat) -> Int { at < all * 0.4 ? -1 : at > all * 0.6 ? 1 : 0 }
            places = rects.map { (third($0.midX, page.width), third($0.midY, page.height)) }
            for i in rects.indices {
                for j in rects.indices where j > i {
                    let a = rects[i], b = rects[j]
                    let areaA = Double(a.width * a.height), areaB = Double(b.width * b.height)
                    var pair = Pair()
                    func way(_ d: CGFloat, _ reach: CGFloat) -> Int { d < -reach * 0.4 ? -1 : d > reach * 0.4 ? 1 : 0 }
                    pair.x = way(a.midX - b.midX, (a.width + b.width) / 2)
                    pair.y = way(a.midY - b.midY, (a.height + b.height) / 2)
                    let times = max(areaA, areaB) / max(min(areaA, areaB), 1)
                    pair.size = (times < 1.6 ? 0 : times < 5 ? 1 : 2) * (areaA < areaB ? -1 : 1)
                    let shared = a.intersection(b)
                    let over = shared.isNull ? 0 : Double(shared.width * shared.height)
                    if over > min(areaA, areaB) * 0.35 && min(areaA, areaB) < max(areaA, areaB) * 0.45 {
                        pair.inset = areaA < areaB ? 1 : -1
                        // The corner, from the small one to the big one's middle.
                        let small = areaA < areaB ? a : b, big = areaA < areaB ? b : a
                        pair.x = small.midX < big.midX ? -1 : 1
                        pair.y = small.midY < big.midY ? -1 : 1
                    }
                    pairs.append(pair)
                }
            }
        }

        /// 0...1: how much of this arrangement `other` keeps.
        func nearness(to other: Reading) -> Double {
            func axis(_ a: Int, _ b: Int) -> Double { a == b ? 1 : abs(a - b) == 1 ? 0.4 : 0 }
            var placed = 0.0
            for (a, b) in zip(places, other.places) { placed += (axis(a.x, b.x) + axis(a.y, b.y)) / 2 }
            placed /= Double(max(places.count, 1))
            guard !pairs.isEmpty else { return placed }
            var kept = 0.0
            for (a, b) in zip(pairs, other.pairs) {
                if a.inset != 0 {
                    kept += a.inset == b.inset ? 0.6 + (a.x == b.x ? 0.2 : 0) + (a.y == b.y ? 0.2 : 0) : axis(a.size, b.size) * 0.2
                } else {
                    let found = (axis(a.x, b.x) + axis(a.y, b.y)) * 0.35 + axis(a.size, b.size) * 0.3
                    kept += b.inset == 0 ? found : found * 0.4
                }
            }
            return kept / Double(pairs.count) * 0.8 + placed * 0.2
        }
    }
}
