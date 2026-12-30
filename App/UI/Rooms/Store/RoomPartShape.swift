//
//  RoomPartShape.swift
//  Greenroom Rooms
//
//  What shape each part wants on the owner\u{2019}s own screens (day 28, plans/rooms/briefs/day-28-tall-recording.md): the
//  one place that says it. The Recording panel, Participants, Chat and Questions are tall panels; the Gallery is a grid;
//  a camera, the active speaker and a shared screen are pictures. On any other screen "Recording" stays the recorded
//  picture. The ready-made layouts, Tidy up and "Describe it" all ask here. (Feedback and Reactions are side panels
//  only, not parts of a layout.) Pure: the tests compile this file as it is.
//

import CoreGraphics
import Foundation

enum RoomPartShape: Equatable {
    /// Width over height it keeps.
    case picture(Double)
    /// A panel: a column, never wider than high unless it is alone.
    case tall
    /// Takes the shape of its place.
    case grid

    /// The narrowest a tall part is on a real display, in points.
    static let leastPoints: CGFloat = 340

    /// `mine`: one of the owner\u{2019}s own screens. The kind of screen decides, never the part\u{2019}s name.
    static func of(_ role: RoomLayoutRole, mine: Bool, ratio: Double = 16.0 / 9) -> RoomPartShape {
        switch role {
        case .screen: return mine ? .tall : .picture(ratio)
        case .list, .chat, .question: return mine ? .tall : .grid
        case .everyone, .code: return .grid
        case .me, .second, .talking, .next, .picture: return .picture(ratio)
        }
    }

    static func isTall(_ role: RoomLayoutRole?, mine: Bool) -> Bool { role.map { of($0, mine: mine) == .tall } ?? false }

    /// The least and best width of a part of yours, as shares of the screen\u{2019}s width: of a 16:9 screen, or an upright
    /// one. The least on a 16:9 screen is `leastPoints` of a 1440 point display.
    static func share(_ role: RoomLayoutRole, upright: Bool) -> (least: Double, best: Double) {
        switch of(role, mine: true) {
        case .tall: return upright ? (0.45, 1) : (0.24, role == .screen ? 1.0 / 3 : 0.24)
        case .grid: return upright ? (0.5, 1) : (0.25, 2.0 / 3)
        case .picture: return upright ? (0.45, 1) : (0.2, 2.0 / 3)
        }
    }

    // MARK: Columns

    /// Columns side by side in `area`, the parts of one column sharing its height equally. A nil width takes what the
    /// others leave; with none, the columns stand in the middle.
    static func columns(_ columns: [[Int]], widths: [CGFloat?], in area: CGRect, gapX: CGFloat, gapY: CGFloat) -> [Int: CGRect] {
        guard !columns.isEmpty else { return [:] }
        let fixed = widths.compactMap { $0 }.reduce(0, +) + gapX * CGFloat(columns.count - 1)
        let free = widths.filter { $0 == nil }.count
        let each = free > 0 ? max(area.width - fixed, 0) / CGFloat(free) : 0
        var x = free > 0 ? area.minX : area.midX - fixed / 2
        var out: [Int: CGRect] = [:]
        for (column, width) in zip(columns, widths) {
            let w = width ?? each
            let h = (area.height - gapY * CGFloat(column.count - 1)) / CGFloat(max(column.count, 1))
            for (n, index) in column.enumerated() {
                out[index] = CGRect(x: x, y: area.minY + CGFloat(n) * (h + gapY), width: w, height: h)
            }
            x += w + gapX
        }
        return out
    }

    // MARK: A screen of yours, as said

    /// These parts on a screen of yours of this shape, with the places and sizes said of them. `was`: where they are
    /// now, whose order from left to right is kept where nothing was said.
    static func myScreen(_ items: [RoomSpokenPicture.Item], shape: CGFloat = 16.0 / 9,
                         was: [RoomLayoutPart] = []) -> [RoomLayoutPart] {
        let mx = RoomLayoutWish.marginX, my = RoomLayoutWish.marginY
        let area = CGRect(x: mx, y: my, width: 1 - 2 * mx, height: 1 - 2 * my)
        let all = Array(items.indices)
        func made(_ places: [Int: CGRect]) -> [RoomLayoutPart] {
            all.compactMap { i in
                places[i].map {
                    RoomLayoutPart(id: "display.\(items[i].role)", role: items[i].role,
                                   rect: UnitRect(x: $0.minX, y: $0.minY, w: $0.width, h: $0.height))
                }
            }
        }
        guard items.count > 1 else { return made(all.isEmpty ? [:] : [0: area]) }
        func tall(_ i: Int) -> Bool { isTall(items[i].role, mine: true) }
        func usual(_ i: Int) -> Double { items[i].role == .screen ? 0.2 : tall(i) ? 0.8 : 0.5 }
        /// How far left it belongs: what was said, else where it is, else the usual place of its kind.
        func across(_ i: Int) -> Double {
            switch items[i].across {
            case .left: return -1
            case .right: return 2
            case .middle: return 0.5
            default: break
            }
            if let r = was.first(where: { $0.known == items[i].role })?.rect, r.w > 0, r.w < 0.9 { return r.x + r.w / 2 }
            return usual(i)
        }
        func up(_ i: Int) -> Int { items[i].up == .top ? -1 : items[i].up == .bottom ? 1 : 0 }

        if shape < 1 {
            // Upright: one on top, the rest under it, two beside each other.
            let order = all.sorted { (up($0), usual($0), $0) < (up($1), usual($1), $1) }
            let top = order[0], rest = Array(order.dropFirst())
            let high = tall(top) ? (items[top].size == .big || items[top].size == .half ? 0.65 : 0.57) : 0.4
            let h = area.height * CGFloat(high)
            var places = [top: CGRect(x: area.minX, y: area.minY, width: area.width, height: h)]
            let under = CGRect(x: area.minX, y: area.minY + h + my, width: area.width, height: area.height - h - my)
            let half = (rest.count + 1) / 2
            let beside = rest.count == 1 ? [rest] : [Array(rest.prefix(half)), Array(rest.suffix(rest.count - half))]
            places.merge(columns(beside, widths: beside.map { _ in nil }, in: under, gapX: mx, gapY: my)) { a, _ in a }
            return made(places)
        }

        let order = all.sorted { (across($0), usual($0), $0) < (across($1), usual($1), $1) }
        var talls = order.filter(tall).map { [$0] }
        // More than two: two that are not the recording share a column.
        if talls.count > 2 {
            let free = talls.indices.filter { items[talls[$0][0]].role != .screen }
            if free.count > 1 {
                let a = free[0], b = free[1]
                talls[a] = (talls[a] + talls[b]).sorted { (up($0), $0) < (up($1), $1) }
                talls.remove(at: b)
            }
        }
        let others = order.filter { !tall($0) }
        var groups = talls
        if !others.isEmpty {
            let middle = others.map(across).reduce(0, +) / Double(others.count)
            let at = talls.firstIndex { across($0[0]) > middle } ?? talls.count
            groups.insert(others, at: at)
        }
        func wanted(_ group: [Int]) -> Double {
            let role = group.contains { items[$0].role == .screen } ? .screen : items[group[0]].role
            let (least, best) = share(role, upright: false)
            switch group.compactMap({ items[$0].size }).first {
            case .small: return least
            case .big: return best * 1.35
            case .half: return 0.48
            case nil: return best
            }
        }
        /// Never wider than high.
        func widest(_ group: [Int]) -> CGFloat { (area.height - my * CGFloat(group.count - 1)) / CGFloat(group.count) / shape }
        var widths: [CGFloat?]
        if others.isEmpty {
            // Panels alone share the width: the one told to fill, else all of them as they are best.
            let room = area.width - mx * CGFloat(groups.count - 1)
            let fills = groups.firstIndex { $0.contains { items[$0].fill } }
            let total = groups.reduce(0) { $0 + wanted($1) }
            widths = groups.enumerated().map { n, group in
                if let fills {
                    let taken = groups.enumerated().filter { $0.offset != fills }.reduce(0) { $0 + CGFloat(wanted($1.element)) }
                    return min(widest(group), n == fills ? room - taken : CGFloat(wanted(group)))
                }
                let sized = group.contains { items[$0].size != nil }
                return min(widest(group), sized ? CGFloat(wanted(group)) : room * CGFloat(wanted(group) / total))
            }
        } else {
            widths = groups.map { group in tall(group[0]) ? min(widest(group), CGFloat(wanted(group))) : nil }
        }
        return made(columns(groups, widths: widths, in: area, gapX: mx, gapY: my))
    }

    /// Parts that were moved or sized: none of the panels is left wider than high beside something else.
    static func settled(_ parts: [RoomLayoutPart], shape: CGFloat = 16.0 / 9) -> [RoomLayoutPart] {
        guard parts.count > 1, shape >= 1 else { return parts }
        return parts.map { part in
            guard isTall(part.known, mine: true), part.rect.w > part.rect.h / Double(shape) + 0.001 else { return part }
            var out = part
            out.rect.w = part.rect.h / Double(shape)
            let centre = part.rect.x + part.rect.w / 2
            // It stays against the side it was on.
            out.rect.x = centre > 0.55 ? part.rect.maxX - out.rect.w : centre < 0.45 ? part.rect.x : centre - out.rect.w / 2
            return out
        }
    }
}
