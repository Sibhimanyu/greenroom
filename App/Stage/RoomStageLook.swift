//
//  RoomStageLook.swift
//  Greenroom Rooms
//
//  The approved look of a room\u{2019}s own picture (DESIGN.md, "Greenroom Rooms"; plans/rooms/look/): rounded tiles on
//  sand, a shared screen large with people in a column beside it, and tiles that move when somebody comes or goes.
//  The program applies it as it resolves a shot, so the live picture, the guests\u{2019} video, the recording and its
//  recorded layout all have these places. Only a room has a `RoomLook`; without one nothing here runs.
//

import CoreGraphics
import Foundation

enum RoomStageLook {
    private static let canvas = DirectorRules.programSize
    /// The drawings\u{2019} margin, gap and corner, scaled to 1920 by 1080.
    static let margin: CGFloat = 40
    static let gap: CGFloat = 24
    static let corner: CGFloat = 32
    static let columnWidth: CGFloat = 360
    /// The name pill: its height, its letters, how far in from the tile\u{2019}s corner.
    static let pillHeight: CGFloat = 46
    static let pillText: CGFloat = 26
    static let pillInset: CGFloat = 16
    static let talkingEdge: CGFloat = 5
    /// How long a change takes, all of it; and a card\u{2019}s fade.
    static let seconds: TimeInterval = 0.6

    static func isScreen(_ source: ProgramSource) -> Bool { source == .share || source == .ownerScreen }

    // MARK: Places

    /// `count` tiles of 16 by 9, as large as fit, the last row in the middle.
    static func grid(_ count: Int) -> [CGRect] {
        grid(count, in: CGRect(x: margin, y: margin, width: canvas.width - 2 * margin, height: canvas.height - 2 * margin))
    }

    /// The same, inside `area`.
    static func grid(_ count: Int, in area: CGRect) -> [CGRect] {
        guard count > 0 else { return [] }
        let width = area.width, height = area.height
        func tile(_ columns: Int) -> CGFloat {
            let rows = (count + columns - 1) / columns
            let across = (width - CGFloat(columns - 1) * gap) / CGFloat(columns)
            let down = (height - CGFloat(rows - 1) * gap) / CGFloat(rows)
            return min(across, down * 16 / 9)
        }
        let columns = (1...count).reduce(1) { tile($1) > tile($0) + 0.5 ? $1 : $0 }
        let rows = (count + columns - 1) / columns
        let w = tile(columns), h = w * 9 / 16
        let top = area.midY - (CGFloat(rows) * h + CGFloat(rows - 1) * gap) / 2
        return (0..<count).map { index in
            let row = index / columns
            let inRow = row == rows - 1 ? count - row * columns : columns
            let left = area.midX - (CGFloat(inRow) * w + CGFloat(inRow - 1) * gap) / 2
            return CGRect(x: left + CGFloat(index - row * columns) * (w + gap), y: top + CGFloat(row) * (h + gap), width: w, height: h)
        }
    }

    /// How many tiles the column beside a screen holds.
    static var columnSlots: Int { Int((canvas.height - 2 * margin + gap) / (columnWidth * 9 / 16 + gap)) }

    static var screenArea: CGRect {
        CGRect(x: margin, y: margin, width: canvas.width - 2 * margin - gap - columnWidth, height: canvas.height - 2 * margin)
    }

    /// The column\u{2019}s tiles; a fifth makes them all a little smaller.
    static func column(_ count: Int) -> [CGRect] {
        let room = canvas.height - 2 * margin - CGFloat(max(count - 1, 0)) * gap
        let h = min(columnWidth * 9 / 16, room / CGFloat(max(count, 1)))
        let w = h * 16 / 9
        let top = (canvas.height - CGFloat(count) * h - CGFloat(max(count - 1, 0)) * gap) / 2
        return (0..<count).map {
            CGRect(x: canvas.width - margin - columnWidth + (columnWidth - w) / 2, y: top + CGFloat($0) * (h + gap), width: w, height: h)
        }
    }

    /// The corner as a box keeps it: a share of half its shorter side.
    static func radius(of rect: CGRect) -> Double {
        let side = min(rect.width, rect.height)
        return side > 0 ? Double(2 * min(corner, side * 0.12) / side) : 0
    }

    /// The picture inside its margins, and what is left of it beside the column.
    static var inside: CGRect { CGRect(x: margin, y: margin, width: canvas.width - 2 * margin, height: canvas.height - 2 * margin) }
    static var beside: CGRect { CGRect(x: margin, y: margin, width: inside.width - gap - columnWidth, height: inside.height) }
    static var columnArea: CGRect { CGRect(x: canvas.width - margin - columnWidth, y: margin, width: columnWidth, height: inside.height) }

    /// One large tile, 16 by 9, as large as fits: beside the column, or the whole picture\u{2019}s.
    static func large(beside column: Bool) -> CGRect {
        let area = column ? beside : inside
        let w = min(area.width, area.height * 16 / 9), h = w * 9 / 16
        return CGRect(x: area.midX - w / 2, y: area.midY - h / 2, width: w, height: h)
    }

    /// Two large side by side; `under`: with the small ones below them, so they stand higher.
    static func pairPlaces(under: Bool) -> [CGRect] {
        let w = (inside.width - gap) / 2, h = w * 9 / 16
        let top = inside.midY - (h + (under ? gap + underSize.height : 0)) / 2
        return (0..<2).map { CGRect(x: inside.minX + CGFloat($0) * (w + gap), y: top, width: w, height: h) }
    }

    /// The row the small tiles under the two are centred in.
    static var underArea: CGRect {
        let slots = CGFloat(RoomAuto.underSlots)
        let width = slots * underSize.width + (slots - 1) * gap
        return CGRect(x: inside.midX - width / 2, y: pairPlaces(under: true)[0].maxY + gap, width: width, height: underSize.height)
    }

    // MARK: A shot, in these places

    /// The pictures a resolved shot shows, put where the look puts them. Who is shown is the shot\u{2019}s; where is ours.
    static func arrange(_ shot: ResolvedShot, _ sources: DirectorSources) -> ResolvedShot {
        guard !shot.fellBackToStage else { return shot }
        var screen: ResolvedBox?
        var people: [ResolvedBox] = []
        var seen: Set<String> = []
        func add(_ box: ResolvedBox, _ source: ProgramSource) {
            guard seen.insert("\(source)").inserted else { return }
            people.append(ResolvedBox(id: box.sources.count > 1 ? "\(box.id)-\(source)" : box.id, role: box.role, sources: [source],
                                      rect: box.rect, radius: 0, border: false, fit: .fill, nameChip: false))
        }
        for box in shot.boxes where !box.role.isOverlay {
            if let source = box.sources.first, isScreen(source) {
                if screen == nil { screen = box }
                continue
            }
            box.sources.forEach { add(box, $0) }
            // A full grid leaves some out; they are counted, not lost.
            if box.role == .everyoneGrid { (sources.everyone ?? sources.people).forEach { add(box, .person($0)) } }
        }
        let slots = screen == nil ? DirectorRules.maxGridCells : columnSlots
        var shown = people
        var more = 0
        if people.count > slots {
            // Beside a screen the count has a tile of its own; in the grid it sits on the last tile.
            let kept = screen == nil ? slots : slots - 1
            shown = Array(people.prefix(kept))
            more = people.count - kept
            // Whoever is speaking is never among those only counted.
            if let speaker = sources.speaker.map(DirectorRules.personSource),
               let hidden = people.dropFirst(kept).first(where: { $0.sources.first == speaker }) {
                shown[kept - 1] = hidden
            }
        }
        let alone = people.count == 1
        let rects: [CGRect]
        if screen != nil {
            rects = column(shown.count + (more > 0 ? 1 : 0))
        } else if alone, let source = shown.first?.sources.first, !hasFace(source, sources) {
            rects = [CGRect(origin: .zero, size: canvas)]   // your camera alone fills the picture
        } else {
            rects = grid(shown.count)
        }
        var boxes: [ResolvedBox] = []
        if let screen {
            let area = people.isEmpty ? CGRect(x: margin, y: margin, width: canvas.width - 2 * margin, height: canvas.height - 2 * margin)
                : screenArea
            boxes.append(ResolvedBox(id: screen.id, role: screen.role, sources: screen.sources, rect: area,
                                     radius: radius(of: area), border: false, fit: .fit, nameChip: false))
        }
        for (index, box) in shown.enumerated() {
            let rect = rects[index]
            let full = rect.size == canvas
            boxes.append(ResolvedBox(id: box.id, role: box.role, sources: box.sources, rect: rect,
                                     radius: full ? 0 : radius(of: rect), border: false, fit: .fill, nameChip: !alone,
                                     more: screen == nil && index == shown.count - 1 ? more : 0))
        }
        if screen != nil, more > 0, let rect = rects.last {
            boxes.append(ResolvedBox(id: "room-more", role: .everyoneGrid, sources: [], rect: rect, radius: radius(of: rect),
                                     border: false, fit: .fill, nameChip: false, more: more))
        }
        boxes += shot.boxes.filter(\.role.isOverlay)
        return ResolvedShot(background: shot.background, boxes: boxes, fellBackToStage: false)
    }

    // MARK: Auto\u{2019}s pictures (`RoomAuto`)

    /// The places of the small tiles under two large ones.
    static let underSize = CGSize(width: 320, height: 180)

    /// Who `RoomAuto` picked, put in their places. The overlay boxes are the shot\u{2019}s.
    static func place(_ picture: RoomShowing, _ sources: DirectorSources, over shot: ResolvedShot) -> ResolvedShot {
        let whole = CGRect(origin: .zero, size: canvas)
        func source(_ id: UInt32) -> ProgramSource { DirectorRules.personSource(id) }
        func box(_ id: UInt32, _ rect: CGRect, name: Bool = true, more: Int = 0) -> ResolvedBox {
            let full = rect.size == canvas
            return ResolvedBox(id: "room-\(id)", role: .everyoneGrid, sources: [source(id)], rect: rect,
                               radius: full ? 0 : radius(of: rect), border: false, fit: .fill, nameChip: name && !full, more: more)
        }
        let left = beside
        // Those with no place are counted on the last small tile.
        func unseen(_ id: UInt32) -> Int { id == picture.side.last ? picture.more : 0 }
        var boxes: [ResolvedBox] = []
        switch picture.kind {
        case .own:
            if let layout = picture.layout { boxes = ownBoxes(layout, picture, sources) }
        case .screen:
            let area = picture.side.isEmpty ? inside : left
            let screen: ProgramSource = sources.shareOn ? .share : .ownerScreen
            boxes.append(ResolvedBox(id: "room-screen", role: .share, sources: [screen], rect: area, radius: radius(of: area),
                                     border: false, fit: .fit, nameChip: false))
            for (id, rect) in zip(picture.side, column(picture.side.count)) { boxes.append(box(id, rect, more: unseen(id))) }
        case .full:
            if let id = picture.main.first {
                // A camera fills the picture; a tile of initials stands on the sand.
                boxes.append(box(id, hasFace(source(id), sources) ? grid(1)[0] : whole, name: hasFace(source(id), sources)))
            }
        case .grid:
            var rects = grid(picture.main.count)
            if !picture.side.isEmpty {
                // Room for the column: the same grid, made to fit beside it.
                let scale = left.width / inside.width
                rects = rects.map {
                    CGRect(x: left.midX + ($0.minX - inside.midX) * scale, y: left.midY + ($0.minY - inside.midY) * scale,
                           width: $0.width * scale, height: $0.height * scale)
                }
            }
            for (index, id) in picture.main.enumerated() {
                boxes.append(box(id, rects[index], more: index == picture.main.count - 1 ? picture.more : 0))
            }
            for (id, rect) in zip(picture.side, column(picture.side.count)) { boxes.append(box(id, rect)) }
        case .large:
            guard let main = picture.main.first else { break }
            boxes.append(box(main, large(beside: !picture.side.isEmpty)))
            for (id, rect) in zip(picture.side, column(picture.side.count)) { boxes.append(box(id, rect, more: unseen(id))) }
        case .pair:
            let two = pairPlaces(under: !picture.side.isEmpty)
            for (id, rect) in zip(picture.main, two) { boxes.append(box(id, rect)) }
            let across = CGFloat(picture.side.count) * (underSize.width + gap) - gap
            for (index, id) in picture.side.enumerated() {
                boxes.append(box(id, CGRect(x: inside.midX - across / 2 + CGFloat(index) * (underSize.width + gap), y: two[0].maxY + gap,
                                            width: underSize.width, height: underSize.height), more: unseen(id)))
            }
        }
        boxes += shot.boxes.filter(\.role.isOverlay)
        return ResolvedShot(background: shot.background, boxes: boxes, fellBackToStage: false,
                            ground: picture.kind == .own ? RoomGround.colour(picture.layout?.ground) : nil)
    }

    /// How far a card on the right stays from the edge, so it is not over the column of people.
    static func rightInset(_ shot: ResolvedShot) -> CGFloat {
        // An own layout has no column.
        if shot.boxes.contains(where: { $0.id.hasPrefix(ownBox) }) { return 0 }
        let screen = shot.boxes.contains { $0.sources.first.map(isScreen) == true }
        let people = shot.boxes.contains { !$0.role.isOverlay && $0.sources.first.map(isScreen) != true }
        return screen && people ? columnWidth + gap : 0
    }

    private static func hasFace(_ source: ProgramSource, _ sources: DirectorSources) -> Bool {
        switch source {
        case .person(let id): return sources.faces[id] != nil
        case .ownerCamera, .camera1, .stage: return sources.faces[SpeakerDwell.owner] != nil
        default: return false
        }
    }

    // MARK: Changes

    /// Who a box is, from one arrangement to the next: the same person stays the same box whatever design holds them.
    private static func key(_ box: ResolvedBox) -> String {
        if box.picture != nil || box.label != nil { return box.id }
        guard let source = box.sources.first else { return box.role.isOverlay ? "\(box.role)" : "more" }
        switch source {
        case .ownerCamera, .camera1, .stage: return "you"
        case .share, .ownerScreen: return "screen"
        case .camera2: return "\(ProgramSource.person(RoomSecondTile.id))"
        default: return "\(source)"
        }
    }

    /// Moves the picture from one arrangement to the next, in order: who goes fades out first, who stays glides to the
    /// new place, who comes fades in, growing, once the place is free. One replacing another in the same place is a
    /// crossfade. Two that have to pass each other: the one getting smaller goes under, seen through, until they are apart.
    struct Motion {
        private var from: [ResolvedBox] = []
        private var target: [ResolvedBox]?
        private var shown: [ResolvedBox] = []
        private var began: TimeInterval = 0
        private var plan = Plan()

        /// Times as shares of the whole move.
        private struct Plan {
            var crossfade = false
            var goneBy = 0.0
            var moves = (start: 0.0, end: 1.0)
            var comes: [String: Double] = [:]
            var under: Set<String> = []
        }

        private static let comeSeconds = 0.14 / RoomStageLook.seconds
        private static let stagger = 0.08 / RoomStageLook.seconds

        mutating func step(_ shot: ResolvedShot, now: TimeInterval) -> ResolvedShot {
            if target == nil {
                from = shot.boxes
                began = now - RoomStageLook.seconds
            } else if target != shot.boxes {
                // From where things are, also in the middle of a move. One not seen yet has not come.
                from = shown.filter { $0.opacity > 0.01 }
                began = now
                plan = Self.plan(from, shot.boxes)
            }
            target = shot.boxes
            let done = min(max((now - began) / RoomStageLook.seconds, 0), 1)
            if done >= 1 {
                shown = shot.boxes
                return shot
            }
            shown = Self.frame(plan, from, shot.boxes, at: done)
            return ResolvedShot(background: shot.background, boxes: shown, fellBackToStage: shot.fellBackToStage,
                                ground: shot.ground)
        }

        private static func byKey(_ boxes: [ResolvedBox]) -> [String: ResolvedBox] {
            Dictionary(boxes.map { (RoomStageLook.key($0), $0) }, uniquingKeysWith: { a, _ in a })
        }

        private static func between(_ a: CGRect, _ b: CGRect, _ t: Double) -> CGRect {
            func mix(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x + (y - x) * CGFloat(t) }
            return CGRect(x: mix(a.minX, b.minX), y: mix(a.minY, b.minY), width: mix(a.width, b.width), height: mix(a.height, b.height))
        }

        private static func meet(_ a: CGRect, _ b: CGRect) -> Bool { a.insetBy(dx: 0.5, dy: 0.5).intersects(b) }

        private static func plan(_ from: [ResolvedBox], _ to: [ResolvedBox]) -> Plan {
            let old = byKey(from), new = byKey(to)
            let stay = to.filter { old[RoomStageLook.key($0)] != nil && !$0.role.isOverlay }
            let comes = to.filter { old[RoomStageLook.key($0)] == nil && !$0.role.isOverlay }
            let goes = from.contains { new[RoomStageLook.key($0)] == nil && !$0.role.isOverlay }
            let moving = stay.contains { old[RoomStageLook.key($0)]!.rect != $0.rect }
            var plan = Plan()
            if !moving {
                plan.crossfade = true
                return plan
            }
            if goes {
                plan.goneBy = 0.25
                plan.moves = (0.2, comes.isEmpty ? 1 : 0.75)
            } else if !comes.isEmpty {
                plan.moves = (0, 0.65)
            }
            // Two staying tiles whose paths cross.
            for (index, a) in stay.enumerated() {
                for b in stay[(index + 1)...] {
                    let (wasA, wasB) = (old[RoomStageLook.key(a)]!.rect, old[RoomStageLook.key(b)]!.rect)
                    guard (1..<40).contains(where: {
                        meet(between(wasA, a.rect, Double($0) / 40), between(wasB, b.rect, Double($0) / 40))
                    }) else { continue }
                    plan.under.insert(RoomStageLook.key(a.rect.width * a.rect.height < b.rect.width * b.rect.height ? a : b))
                }
            }
            // A newcomer waits until no moving tile is on its place.
            for (index, box) in comes.enumerated() {
                var free = plan.moves.start
                for step in 0...100 {
                    let t = plan.moves.start + (plan.moves.end - plan.moves.start) * Double(step) / 100
                    let eased = RoomStageLook.ease(Double(step) / 100)
                    if stay.contains(where: { meet(between(old[RoomStageLook.key($0)]!.rect, $0.rect, eased), box.rect) }) { free = t }
                }
                plan.comes[RoomStageLook.key(box)] = min(max(free + 0.01, plan.goneBy) + Double(index) * stagger, 1 - comeSeconds)
            }
            return plan
        }

        private static func frame(_ plan: Plan, _ from: [ResolvedBox], _ to: [ResolvedBox], at done: Double) -> [ResolvedBox] {
            let old = byKey(from)
            let staying = Set(to.map(RoomStageLook.key))
            let t = RoomStageLook.ease(min(max((done - plan.moves.start) / (plan.moves.end - plan.moves.start), 0), 1))
            var boxes = from.filter { !staying.contains(RoomStageLook.key($0)) }.compactMap { box -> ResolvedBox? in
                let left = plan.crossfade ? 1 - RoomStageLook.ease(done) : max(0, 1 - done / max(plan.goneBy, 0.25))
                guard left > 0.001 else { return nil }
                var gone = box
                gone.opacity = box.opacity * left
                return gone
            }
            var under: [ResolvedBox] = []
            var over: [ResolvedBox] = []
            for box in to {
                let key = RoomStageLook.key(box)
                guard let was = old[key] else {
                    var come = box
                    let start = plan.comes[key] ?? 0
                    let a = plan.crossfade ? RoomStageLook.ease(done)
                        : RoomStageLook.ease(min(max((done - start) / max(comeSeconds, 1 - start), 0), 1))
                    come.opacity = a
                    if !plan.crossfade {
                        let size = 0.94 + 0.06 * a
                        come.rect = box.rect.insetBy(dx: box.rect.width * (1 - size) / 2, dy: box.rect.height * (1 - size) / 2)
                        come.sizedAs = box.sources.contains(where: RoomStageLook.isScreen) ? nil : box.rect.size
                    }
                    over.append(come)
                    continue
                }
                var moved = box
                if was.rect != box.rect {
                    moved.rect = between(was.rect, box.rect, t)
                    moved.radius = was.radius + (box.radius - was.radius) * t
                    // The screen is drawn where it is: its picture has its own shape.
                    moved.sizedAs = box.sources.contains(where: RoomStageLook.isScreen) ? nil : box.rect.size
                }
                moved.opacity = was.opacity + (1 - was.opacity) * RoomStageLook.ease(done)
                if plan.under.contains(key) {
                    let part = min(max((done - plan.moves.start) / (plan.moves.end - plan.moves.start), 0), 1)
                    moved.opacity *= 1 - 0.6 * min(1, min(part, 1 - part) * 8)
                    under.append(moved)
                } else {
                    over.append(moved)
                }
            }
            boxes += under + over
            return boxes
        }
    }

    /// The design\u{2019}s in-and-out curve, (.7, 0, .15, 1).
    static func ease(_ x: Double) -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        func bezier(_ t: Double, _ a: Double, _ b: Double) -> Double {
            let u = 1 - t
            return 3 * u * u * t * a + 3 * u * t * t * b + t * t * t
        }
        var low = 0.0, high = 1.0
        for _ in 0..<20 {
            let middle = (low + high) / 2
            if bezier(middle, 0.7, 0.15) < x { low = middle } else { high = middle }
        }
        return bezier((low + high) / 2, 0, 1)
    }
}
