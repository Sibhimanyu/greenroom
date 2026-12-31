//
//  RoomLayoutWish.swift
//  Greenroom Rooms
//
//  A layout of your own said in words, not numbers: parts from the back, each with who, where, how big and what
//  shape. It becomes a `RoomOwnLayout` with even margins, and parts overlap only where that was asked for. Foundation
//  and CoreGraphics only.
//

import Foundation

struct RoomLayoutWish: Codable, Equatable {
    enum Who: String, Codable, CaseIterable {
        /// person1 is the active speaker, person2 the second speaker, everyone the participants.
        case screen, me, second, person1, person2, everyone, picture, chat, question

        var role: RoomLayoutRole {
            switch self {
            case .screen: return .screen
            case .me: return .me
            case .second: return .second
            case .person1: return .talking
            case .person2: return .next
            case .everyone: return .everyone
            case .picture: return .picture
            case .chat: return .chat
            case .question: return .question
            }
        }
    }

    enum Place: String, Codable, CaseIterable {
        case full, left, right, top, bottom, topLeft, topRight, bottomLeft, bottomRight, centre
        /// Whatever the parts at the sides leave.
        case beside
    }

    enum Size: String, Codable, CaseIterable {
        case small, medium, large, half

        /// The share of the picture a side takes.
        var strip: Double { [Size.small: 0.25, .medium: 0.35, .large: 0.65, .half: 0.5][self] ?? 0.35 }
        /// A box in a corner or the centre: the same share both ways, so it keeps the picture\u{2019}s shape.
        var box: Double { [Size.small: 0.22, .medium: 0.3, .large: 0.45, .half: 0.5][self] ?? 0.3 }
    }

    enum Shape: String, Codable, CaseIterable {
        case square, rounded, circle, cutout
        var layer: LayerShape { self == .square ? .rectangle : LayerShape(rawValue: rawValue) ?? .rounded }
    }

    struct Part: Codable, Equatable {
        var who: Who
        var at: Place
        var size: Size? = nil
        var shape: Shape? = nil
        /// A room picture\u{2019}s key, for a picture.
        var picture: String? = nil
    }

    /// Back to front.
    var parts: [Part]

    /// The same distance in points from each edge of the 16:9 picture, and between neighbours.
    static let marginX = 0.015
    static let marginY = marginX * 16 / 9

    private struct Edges {
        var left = marginX, top = marginY, right = 1 - marginX, bottom = 1 - marginY
        var rect: UnitRect { UnitRect(x: left, y: top, w: right - left, h: bottom - top) }
    }

    func layout(name: String, id: String) -> Result<RoomOwnLayout, RoomChangeUnread> {
        func no(_ reason: String) -> Result<RoomOwnLayout, RoomChangeUnread> { .failure(.init(reason: reason)) }
        guard !parts.isEmpty else { return no("A layout needs at least one part") }
        if Set(parts.map(\.who)).count != parts.count { return no("Each can be in a layout once") }
        for part in parts {
            if part.shape == .cutout && !part.who.role.isOwnCamera { return no("Only your own cameras can be cut out") }
            if part.who == .picture && part.picture == nil { return no("Say which picture") }
        }

        var rects = [UnitRect?](repeating: nil, count: parts.count)
        var left = Edges()
        // Sides first, in the order said; "beside" takes what they leave.
        let whole = Edges().rect
        for (i, part) in parts.enumerated() {
            let share = (part.size ?? .half).strip
            let w = (whole.w - Self.marginX) * share, h = (whole.h - Self.marginY) * share
            let room = left.rect
            switch part.at {
            case .left:
                let take = min(w, room.w)
                rects[i] = UnitRect(x: left.left, y: room.y, w: take, h: room.h)
                left.left += take + Self.marginX
            case .right:
                let take = min(w, room.w)
                rects[i] = UnitRect(x: left.right - take, y: room.y, w: take, h: room.h)
                left.right -= take + Self.marginX
            case .top:
                let take = min(h, room.h)
                rects[i] = UnitRect(x: room.x, y: left.top, w: room.w, h: take)
                left.top += take + Self.marginY
            case .bottom:
                let take = min(h, room.h)
                rects[i] = UnitRect(x: room.x, y: left.bottom - take, w: room.w, h: take)
                left.bottom -= take + Self.marginY
            default: continue
            }
            if let made = rects[i], made.w < 0.1 || made.h < 0.1 { return no("There is not room for all of those side by side") }
        }
        var taken: Set<Place> = []
        for (i, part) in parts.enumerated() where rects[i] == nil {
            if !taken.insert(part.at).inserted { return no("Two parts cannot be in the same place") }
            let box = (part.size ?? .small).box
            let x = Self.marginX, y = Self.marginY, far = 1 - box - x, low = 1 - box - y
            switch part.at {
            case .full: rects[i] = UnitRect.full
            case .beside:
                let room = left.rect
                if room.w < 0.1 || room.h < 0.1 { return no("Nothing is left beside the others") }
                rects[i] = room
            case .topLeft: rects[i] = UnitRect(x: x, y: y, w: box, h: box)
            case .topRight: rects[i] = UnitRect(x: far, y: y, w: box, h: box)
            case .bottomLeft: rects[i] = UnitRect(x: x, y: low, w: box, h: box)
            case .bottomRight: rects[i] = UnitRect(x: far, y: low, w: box, h: box)
            case .centre: rects[i] = UnitRect(x: (1 - box) / 2, y: (1 - box) / 2, w: box, h: box)
            case .left, .right, .top, .bottom: break
            }
        }

        let made = parts.enumerated().compactMap { i, part -> RoomLayoutPart? in
            guard let rect = rects[i] else { return nil }
            let usual: LayerShape = part.at == .full ? .rectangle : .rounded
            return RoomLayoutPart(id: "\(id).\(i)", role: part.who.role, rect: rect,
                                  // Chat and a question are square or rounded: a "chat bubble" is rounded.
                                  shape: part.shape == .circle && (part.who == .chat || part.who == .question) ? .rounded : part.shape?.layer ?? usual,
                                  picture: part.picture)
        }
        return .success(RoomOwnLayout(id: id, name: name, parts: made))
    }
}
