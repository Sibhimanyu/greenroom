//
//  RoomLiveMoves.swift
//  Greenroom Rooms
//
//  Moving and sizing the parts of a picture by words. A change that keeps the layout sound: parts stay inside the
//  picture with the layout editor\u{2019}s margins (`RoomLayoutWish`), what shares an edge moves together so columns stay
//  columns and the gap stays, a part that floats over another snaps as a drag does (`ShotEditorRules`, what
//  `RoomLayoutEditRules` drags with), and a circle stays round. Unchanged parts mean it can go no further. Pure.
//

import CoreGraphics
import Foundation

enum RoomLiveMoves {
    static let mx = RoomLayoutWish.marginX, my = RoomLayoutWish.marginY
    /// No part is pushed narrower or lower than this.
    static let smallest = 0.14
    private static let near = 0.004
    /// Edges this close to a gap apart are one divider: not every layout was made with the editor\u{2019}s margin.
    private static let joined = 0.012

    /// `command` done to these parts. Nil: it is not one of these, or that part is not there.
    static func apply(_ command: RoomSpokenCommand, to parts: [RoomLayoutPart]) -> [RoomLayoutPart]? {
        // A part that is all there is, and fills the picture: moved or made smaller it would only leave bare ground.
        if parts.count == 1, parts[0].rect.w > 0.9, parts[0].rect.h > 0.9 {
            switch command {
            case .move, .size, .place: return command.spot?.role == parts[0].known ? parts : nil
            default: break
            }
        }
        var way: RoomLiveDirection? = nil
        if case .move(_, _, let to, _) = command { way = to }
        return changed(command, parts).map { tucked($0, way) }
    }

    /// A small part standing across two others goes into one of them: the way it was moved, else the one it is most on.
    private static func tucked(_ parts: [RoomLayoutPart], _ way: RoomLiveDirection?) -> [RoomLayoutPart] {
        var out = parts
        for i in parts.indices where floats(parts, i) {
            let r = parts[i].rect
            func shared(_ j: Int) -> Double {
                let meet = cg(r).intersection(cg(parts[j].rect))
                return meet.isNull ? 0 : meet.width * meet.height
            }
            let under = parts.indices.filter { $0 != i && !floats(parts, $0) && shared($0) > near * near }
            guard under.count > 1 else { continue }
            let room = under.filter { parts[$0].rect.w >= r.w && parts[$0].rect.h >= r.h }
            let host: Int? = way == .left ? room.min { parts[$0].rect.x < parts[$1].rect.x }
                : way == .right ? room.max { parts[$0].rect.x < parts[$1].rect.x }
                : room.max { shared($0) < shared($1) }
            guard let host else { continue }
            let h = parts[host].rect, pad = (x: min(mx, (h.w - r.w) / 2), y: min(my, (h.h - r.h) / 2))
            if r.x < h.x || r.maxX > h.maxX { out[i].rect.x = min(max(r.x, h.x + pad.x), h.maxX - pad.x - r.w) }
            if r.y < h.y || r.maxY > h.maxY { out[i].rect.y = min(max(r.y, h.y + pad.y), h.maxY - pad.y - r.h) }
        }
        return out
    }

    private static func changed(_ command: RoomSpokenCommand, _ parts: [RoomLayoutPart]) -> [RoomLayoutPart]? {
        func at(_ role: RoomLayoutRole) -> Int? { parts.firstIndex { $0.known == role } }
        var out = parts
        switch command {
        case .move(_, let role, let way, let share):
            guard let i = at(role) else { return nil }
            return move(parts, i, way, share)
        case .size(_, let role, let bigger, let share):
            guard let i = at(role) else { return nil }
            return size(parts, i, bigger: bigger, share)
        case .swap(_, let a, let b):
            guard let i = at(a), let j = at(b), i != j else { return nil }
            out[i].rect = parts[j].rect
            out[j].rect = parts[i].rect
            out[i].shape = parts[j].shape
            out[j].shape = parts[i].shape
            if out[i].shape == LayerShape.cutout.rawValue && !a.isOwnCamera { out[i].shape = LayerShape.rounded.rawValue }
            if out[j].shape == LayerShape.cutout.rawValue && !b.isOwnCamera { out[j].shape = LayerShape.rounded.rawValue }
            return out
        case .mirror:
            for i in out.indices { out[i].rect.x = 1 - out[i].rect.x - out[i].rect.w }
            return out
        case .place(_, let role, let place):
            guard let i = at(role) else { return nil }
            return put(parts, i, place)
        case .shape(_, let role, let shape):
            guard let i = at(role), role.shapes.contains(shape) else { return nil }
            out[i].shape = shape.rawValue
            if shape == .circle {
                // Round in pixels: as wide as it is high on a 16:9 picture.
                let r = out[i].rect
                let h = min(r.h, r.w * 16 / 9), w = h * 9 / 16
                out[i].rect = UnitRect(x: r.x + (r.w - w) / 2, y: r.y + (r.h - h) / 2, w: w, h: h)
            }
            return out
        case .front(_, let role):
            guard let i = at(role) else { return nil }
            out.append(out.remove(at: i))
            return out
        default: return nil
        }
    }

    // MARK: What a part is

    /// It lies over another part.
    static func floats(_ parts: [RoomLayoutPart], _ i: Int) -> Bool {
        let a = cg(parts[i].rect)
        return parts.indices.contains { j in
            guard j != i else { return false }
            let meet = a.intersection(cg(parts[j].rect))
            return !meet.isNull && meet.width > near && meet.height > near && parts[i].rect.w * parts[i].rect.h
                <= parts[j].rect.w * parts[j].rect.h
        }
    }

    private static func cg(_ r: UnitRect) -> CGRect { CGRect(x: r.x, y: r.y, width: r.w, height: r.h) }

    // MARK: Edges that move together

    private enum Axis { case x, y }

    private static func low(_ r: UnitRect, _ a: Axis) -> Double { a == .x ? r.x : r.y }
    private static func high(_ r: UnitRect, _ a: Axis) -> Double { a == .x ? r.maxX : r.maxY }
    private static func gap(_ a: Axis) -> Double { a == .x ? mx : my }
    private static func set(_ r: inout UnitRect, _ a: Axis, low: Double, high: Double) {
        if a == .x { r.x = low; r.w = high - low } else { r.y = low; r.h = high - low }
    }

    /// Moves the divider along the far side of part `i` (`far`), or its near side, by `by`; every part that ends or
    /// begins on that line goes with it. Held so nothing gets smaller than `smallest`.
    private static func divider(_ parts: [RoomLayoutPart], _ i: Int, _ axis: Axis, far: Bool, by: Double) -> [RoomLayoutPart] {
        let line = far ? high(parts[i].rect, axis) : low(parts[i].rect, axis)
        let other = far ? line + gap(axis) : line - gap(axis)
        let solid = parts.indices.filter { !floats(parts, $0) }
        let ending = solid.filter { abs(high(parts[$0].rect, axis) - (far ? line : other)) < (far ? near : joined) }
        let starting = solid.filter { abs(low(parts[$0].rect, axis) - (far ? other : line)) < (far ? joined : near) }
        guard !ending.isEmpty, !starting.isEmpty else { return parts }
        var d = by
        for j in ending { d = max(d, smallest - (high(parts[j].rect, axis) - low(parts[j].rect, axis))) }
        for j in starting { d = min(d, (high(parts[j].rect, axis) - low(parts[j].rect, axis)) - smallest) }
        var out = parts
        for j in ending { set(&out[j].rect, axis, low: low(parts[j].rect, axis), high: high(parts[j].rect, axis) + d) }
        for j in starting { set(&out[j].rect, axis, low: low(parts[j].rect, axis) + d, high: high(parts[j].rect, axis)) }
        return out
    }

    private static func hasNeighbour(_ parts: [RoomLayoutPart], _ i: Int, _ axis: Axis, far: Bool) -> Bool {
        divider(parts, i, axis, far: far, by: 0.001) != parts || divider(parts, i, axis, far: far, by: -0.001) != parts
    }

    // MARK: Move and size

    private static func move(_ parts: [RoomLayoutPart], _ i: Int, _ way: RoomLiveDirection, _ share: Double) -> [RoomLayoutPart] {
        let axis: Axis = way == .left || way == .right ? .x : .y
        let forward = way == .right || way == .down
        // The same distance on the screen in both directions.
        let d = (axis == .x ? share : share * 16 / 9) * (forward ? 1 : -1)
        let margin = axis == .x ? mx : my
        var out = parts
        if floats(parts, i) {
            let r = parts[i].rect
            let wanted = CGPoint(x: axis == .x ? r.x + d : r.x, y: axis == .y ? r.y + d : r.y)
            let others = parts.indices.filter { $0 != i }.map { parts[$0].rect }
            // Only a near miss sticks: a small nudge is never swallowed.
            var made = ShotEditorRules.snapMove(r, toOrigin: wanted, neighbours: others, threshold: share / 4).rect
            made.x = min(max(made.x, mx), 1 - mx - made.w)
            made.y = min(max(made.y, my), 1 - my - made.h)
            out[i].rect = made
            return out
        }
        // A neighbour that way is pushed; then what was behind stays put and leaves ground to be seen.
        let block = Set(parts.indices.filter { j in
            !floats(parts, j) && abs(low(parts[j].rect, axis) - low(parts[i].rect, axis)) < near
                && abs(high(parts[j].rect, axis) - high(parts[i].rect, axis)) < near
        })
        if hasNeighbour(parts, i, axis, far: forward) {
            out = divider(parts, i, axis, far: forward, by: d)
            let went = (forward ? high(out[i].rect, axis) : low(out[i].rect, axis))
                - (forward ? high(parts[i].rect, axis) : low(parts[i].rect, axis))
            for j in block {
                let r = out[j].rect
                // The trailing side follows, so the part keeps its size.
                if forward { set(&out[j].rect, axis, low: low(r, axis) + went, high: high(r, axis)) }
                else { set(&out[j].rect, axis, low: low(r, axis), high: high(r, axis) + went) }
            }
            return out
        }
        // Nothing that way: slide into what room there is to the edge.
        let free = forward ? 1 - margin - high(parts[i].rect, axis) : low(parts[i].rect, axis) - margin
        guard free > near else { return parts }
        let go = forward ? min(d, free) : max(d, -free)
        for j in block {
            set(&out[j].rect, axis, low: low(out[j].rect, axis) + go, high: high(out[j].rect, axis) + go)
        }
        return out
    }

    private static func size(_ parts: [RoomLayoutPart], _ i: Int, bigger: Bool, _ share: Double) -> [RoomLayoutPart] {
        var out = parts
        let r = parts[i].rect
        if floats(parts, i) || parts.count == 1 {
            // Both sides together, so a camera keeps its shape; anchored at the corner it sits in.
            let most = min((1 - 2 * mx) / r.w, (1 - 2 * my) / r.h), least = smallest / max(r.w, r.h)
            let by = min(max((r.w + (bigger ? share : -share)) / r.w, min(least, 1)), max(most, 1))
            guard abs(by - 1) > near else { return parts }
            let w = r.w * by, h = r.h * by
            let cx = r.x + r.w / 2, cy = r.y + r.h / 2
            var x = cx < 0.45 ? r.x : cx > 0.55 ? r.maxX - w : cx - w / 2
            var y = cy < 0.45 ? r.y : cy > 0.55 ? r.maxY - h : cy - h / 2
            x = min(max(x, mx), 1 - mx - w)
            y = min(max(y, my), 1 - my - h)
            out[i].rect = UnitRect(x: x, y: y, w: w, h: h)
            return out
        }
        let sign: Double = bigger ? 1 : -1
        // Width where there is a column beside it, else height; a stacked part takes both.
        var moved = false
        for axis in [Axis.x, .y] {
            let d = (axis == .x ? share : share * 16 / 9) * sign
            for far in [true, false] {
                let before = out
                out = divider(out, i, axis, far: far, by: far ? d : -d)
                if out != before { moved = true; break }
            }
            // A full-height column is bigger by its width alone.
            if moved && axis == .x && r.h > 1 - 3 * my { break }
        }
        return moved ? out : parts
    }

    // MARK: Places

    private static func put(_ parts: [RoomLayoutPart], _ i: Int, _ place: RoomLivePlace) -> [RoomLayoutPart] {
        var out = parts
        let part = parts[i]
        var rest = parts
        rest.remove(at: i)
        let full = UnitRect(x: mx, y: my, w: 1 - 2 * mx, h: 1 - 2 * my)
        switch place {
        case .left, .right:
            let wantsLeft = place == .left
            let isLeft = part.rect.x + part.rect.w / 2 < 0.5
            if floats(parts, i) {
                out[i].rect.x = wantsLeft ? mx * 2 : 1 - mx * 2 - part.rect.w
                return out
            }
            if isLeft == wantsLeft { return parts }
            for j in out.indices where !floats(parts, j) { out[j].rect.x = 1 - out[j].rect.x - out[j].rect.w }
            return out
        case .top, .bottom:
            let wantsTop = place == .top
            if floats(parts, i) {
                out[i].rect.y = wantsTop ? my * 2 : 1 - my * 2 - part.rect.h
                return out
            }
            let column = parts.indices.filter { abs(parts[$0].rect.x - part.rect.x) < near && abs(parts[$0].rect.w - part.rect.w) < near }
            if column.count < 2 || (part.rect.y + part.rect.h / 2 < 0.5) == wantsTop { return parts }
            for j in column { out[j].rect.y = 1 - out[j].rect.y - out[j].rect.h }
            return out
        case .topLeft, .topRight, .bottomLeft, .bottomRight, .middle:
            let box = place == .middle ? 0.45 : 0.24
            let h = box, w = part.drawnShape == .circle ? box * 9 / 16 : box
            let inset = (x: mx * 2.5, y: my * 2.5)
            let x = place == .middle ? (1 - w) / 2 : place == .topLeft || place == .bottomLeft ? inset.x : 1 - inset.x - w
            let y = place == .middle ? (1 - h) / 2 : place == .topLeft || place == .topRight ? inset.y : 1 - inset.y - h
            var floated = part
            floated.rect = UnitRect(x: x, y: y, w: w, h: h)
            // What it leaves behind closes over its place.
            return floats(parts, i) ? rest + [floated] : closed(rest, over: part.rect) + [floated]
        case .full:
            var whole = part
            whole.rect = full
            whole.shape = LayerShape.rounded.rawValue
            var over = rest
            for (n, j) in over.indices.enumerated() {
                over[j].rect = UnitRect(x: 1 - mx * 2.5 - 0.22, y: 1 - my * 2.5 - 0.22 - Double(n) * (0.22 + my), w: 0.22, h: 0.22)
            }
            return [whole] + over
        }
    }

    /// The parts beside a hole grow into it: column mates first, else the column to the side.
    static func closed(_ parts: [RoomLayoutPart], over hole: UnitRect) -> [RoomLayoutPart] {
        var out = parts
        let column = parts.indices.filter { abs(parts[$0].rect.x - hole.x) < near && abs(parts[$0].rect.w - hole.w) < near }
        if !column.isEmpty {
            let low = min(hole.y, column.map { parts[$0].rect.y }.min()!)
            let high = max(hole.maxY, column.map { parts[$0].rect.maxY }.max()!)
            let total = column.reduce(0) { $0 + parts[$1].rect.h }
            let spare = high - low - my * Double(column.count - 1)
            var y = low
            for j in column.sorted(by: { parts[$0].rect.y < parts[$1].rect.y }) {
                let h = parts[j].rect.h / total * spare
                out[j].rect.y = y
                out[j].rect.h = h
                y += h + my
            }
            return out
        }
        for j in out.indices {
            let r = out[j].rect
            if abs(r.maxX + mx - hole.x) < 0.02 { out[j].rect.w = hole.maxX - r.x }
            else if abs(hole.maxX + mx - r.x) < 0.02 { out[j].rect.w = r.maxX - hole.x; out[j].rect.x = hole.x }
        }
        return out
    }

    // MARK: The usual arrangement

    /// The order parts stand in, first at the left: the screen, then words, then people.
    private static let order: [RoomLayoutRole] = [.screen, .picture, .everyone, .talking, .next, .list, .chat, .question, .code, .me, .second]

    /// These parts as the room would lay them: the first large at the left, the rest stacked beside it.
    static func arranged(_ roles: [RoomLayoutRole], id: String) -> [RoomLayoutPart] {
        let sorted = order.filter(roles.contains)
        guard let first = sorted.first else { return [] }
        let full = UnitRect(x: mx, y: my, w: 1 - 2 * mx, h: 1 - 2 * my)
        func part(_ role: RoomLayoutRole, _ rect: UnitRect) -> RoomLayoutPart {
            RoomLayoutPart(id: "\(id).\(role.rawValue)", role: role, rect: rect)
        }
        let rest = Array(sorted.dropFirst())
        if rest.isEmpty { return [part(first, full)] }
        let side = 0.27
        let main = UnitRect(x: mx, y: my, w: full.w - side - mx, h: full.h)
        // Words take more of the column than a face does.
        let weight: (RoomLayoutRole) -> Double = { $0 == .list || $0 == .chat || $0 == .question ? 1.7 : $0 == .code ? 0.9 : 1 }
        let total = rest.reduce(0) { $0 + weight($1) }, spare = full.h - my * Double(rest.count - 1)
        var y = my
        return [part(first, main)] + rest.map { role in
            let h = weight(role) / total * spare
            defer { y += h + my }
            return part(role, UnitRect(x: main.maxX + mx, y: y, w: side, h: h))
        }
    }
}
