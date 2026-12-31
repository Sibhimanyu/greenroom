//
//  RoomFacesRules.swift
//  Greenroom Rooms
//
//  The Faces window (day 26): whose face is in it and in what order, how many fit, where it goes and what the room
//  remembers. Who is talking is the room's own Auto rule (`RoomAuto`), fed in from outside. Pure.
//

import CoreGraphics
import Foundation

enum RoomFacesRules {
    /// The most faces at once.
    static let most = 6
    static let gap: CGFloat = 8
    /// The page's sides and foot, and its header.
    static let inset: CGFloat = 12
    static let header: CGFloat = 58
    static let margin: CGFloat = 24
    /// A face's width until you size it: in a group, alone, and as the one who is talking.
    static let face: CGFloat = 232
    static let alone: CGFloat = 320
    static let talking: CGFloat = 416
    /// The limits are a face's, never the window's. The smallest one still has room for the header over it.
    static let smallestFace: CGFloat = 192
    static let largestFace: CGFloat = 560
    static let smallest = CGSize(width: smallestFace + 2 * inset, height: header + smallestFace * 9 / 16 + inset)
    static let wide: CGFloat = 16 / 9

    /// Someone else in the call: a participant (`RoomPerson.tier`), never you or anyone's shared screen.
    static func isFace(_ person: RoomPerson) -> Bool { person.tier == .participant && person.isRemote && !person.isYou }

    /// Up while you share, someone else is in, and it was not closed. Over a whiteboard the room shows the faces.
    static func wanted(sharing: Bool, board: Bool, someone: Bool, kept: RoomFacesKept) -> Bool {
        sharing && !board && someone && kept.open != false
    }

    // MARK: The arrangement

    /// How many across until you drag it another way: stacked up to three, then two across.
    static func automatic(_ count: Int) -> Int { count <= 3 ? 1 : 2 }

    /// Every number across that `count` faces can be drawn in: a column, a grid, a row.
    static func ways(_ count: Int) -> [Int] {
        guard count > 1 else { return [1] }
        return Array(Set([1, 2, count >= 5 ? 3 : 2, count])).sorted()
    }

    static func across(_ run: String?, count: Int) -> Int {
        let count = max(1, count)
        switch run {
        case "column": return 1
        case "row": return count
        case "grid": return min(2, count)
        case "wide": return count >= 5 ? 3 : min(2, count)
        default: return automatic(count)
        }
    }

    /// What is kept for `across`: nothing while it is as it would be anyway.
    static func run(_ across: Int, count: Int) -> String? {
        if across == automatic(count) { return nil }
        if across == 1 { return "column" }
        if across == count { return "row" }
        return across == 2 ? "grid" : "wide"
    }

    static func rows(_ count: Int, across: Int) -> Int { (max(1, count) + max(1, across) - 1) / max(1, across) }

    /// 16 by 9, and 4 by 3 for a tall camera.
    static func aspect(_ picture: CGSize?) -> CGFloat {
        guard let picture, picture.height > picture.width else { return wide }
        return 4 / 3
    }

    /// The shape of every tile: the cameras' own in one column or row of one shape, else 16 by 9.
    static func shape(_ aspects: [CGFloat], across: Int) -> CGFloat {
        guard let first = aspects.first, aspects.allSatisfy({ $0 == first }),
              across == 1 || rows(aspects.count, across: across) == 1 else { return wide }
        return first
    }

    /// Where the tiles go: they fill `area` edge to edge, `across` in a row. A short last row is in the middle.
    static func places(_ count: Int, in area: CGSize, across: Int) -> [CGRect] {
        guard count > 0, area.width > 0, area.height > 0 else { return [] }
        let across = max(1, min(across, count))
        let rows = rows(count, across: across)
        let size = CGSize(width: max(0, (area.width - gap * CGFloat(across - 1)) / CGFloat(across)),
                          height: max(0, (area.height - gap * CGFloat(rows - 1)) / CGFloat(rows)))
        return (0..<count).map { index in
            let row = index / across
            let short = CGFloat(across - min(across, count - row * across)) * (size.width + gap) / 2
            return CGRect(x: short + CGFloat(index % across) * (size.width + gap),
                          y: CGFloat(row) * (size.height + gap), width: size.width, height: size.height)
        }
    }

    /// The arrangement nearest the shape of `area`: the one whose tiles are least stretched by it.
    static func nearest(_ area: CGSize, aspects: [CGFloat]) -> Int {
        let count = aspects.count
        func stretch(_ across: Int) -> CGFloat {
            guard let tile = places(count, in: area, across: across).first, tile.width > 0, tile.height > 0
            else { return .infinity }
            return abs(log(tile.width / tile.height / shape(aspects, across: across)))
        }
        return ways(count).min { stretch($0) < stretch($1) } ?? 1
    }

    // MARK: The window's place and size

    /// The page around the tiles.
    static func window(_ area: CGSize) -> CGSize {
        CGSize(width: area.width + 2 * inset, height: area.height + header + inset)
    }
    static func area(_ window: CGSize) -> CGSize {
        CGSize(width: max(0, window.width - 2 * inset), height: max(0, window.height - header - inset))
    }

    /// The widest a face can be with all of them on the screen.
    private static func fits(_ count: Int, across: Int, aspect: CGFloat, screen: CGSize) -> CGFloat {
        let rows = rows(count, across: across)
        let room = area(screen)
        return max(1, min((room.width - gap * CGFloat(across - 1)) / CGFloat(across),
                          (room.height - gap * CGFloat(rows - 1)) / CGFloat(rows) * aspect))
    }

    /// How many across and how wide a face, on this screen. An arrangement too long for it gives way to one that fits.
    static func arrange(_ kept: RoomFacesKept, screen: CGSize, aspects: [CGFloat])
        -> (across: Int, face: CGFloat, aspect: CGFloat) {
        let kept = read(kept)
        let count = max(1, aspects.count)
        func fit(_ across: Int) -> CGFloat { fits(count, across: across, aspect: shape(aspects, across: across), screen: screen) }
        var across = across(kept.one == true ? nil : kept.run, count: count)
        if fit(across) < smallestFace, let best = ways(count).max(by: { fit($0) < fit($1) }) { across = best }
        var wanted = kept.one == true ? kept.singleFace.map { CGFloat($0) } ?? talking
            : (kept.face.map { CGFloat($0) } ?? face) * (count == 1 ? alone / face : 1)
        wanted = min(max(wanted, smallestFace), largestFace)
        return (across, min(wanted, fit(across)), shape(aspects, across: across))
    }

    private static func size(_ kept: RoomFacesKept, screen: CGSize, aspects: [CGFloat]) -> CGSize {
        let a = arrange(kept, screen: screen, aspects: aspects)
        let count = max(1, aspects.count)
        let rows = rows(count, across: a.across)
        let size = window(CGSize(width: a.face * CGFloat(a.across) + gap * CGFloat(a.across - 1),
                                 height: a.face / a.aspect * CGFloat(rows) + gap * CGFloat(rows - 1)))
        return CGSize(width: min(size.width.rounded(), screen.width), height: min(size.height.rounded(), screen.height))
    }

    private static func onScreen(_ frame: CGRect, _ screen: CGRect) -> CGRect {
        CGRect(x: min(max(frame.minX, screen.minX), screen.maxX - frame.width),
               y: min(max(frame.minY, screen.minY), screen.maxY - frame.height),
               width: frame.width, height: frame.height)
    }

    /// Fitted to its faces (`aspects`, one each), hung from the kept top right corner, on the screen.
    static func frame(_ kept: RoomFacesKept, screen: CGRect, aspects: [CGFloat]) -> CGRect {
        let size = size(kept, screen: screen.size, aspects: aspects)
        var corner = CGPoint(x: screen.maxX - margin, y: screen.maxY - margin)
        if let had = kept.corner, had.count == 2 {
            corner = CGPoint(x: screen.minX + had[0] * screen.width, y: screen.minY + had[1] * screen.height)
        }
        let put = onScreen(CGRect(x: corner.x - size.width, y: corner.y - size.height, width: size.width, height: size.height),
                           screen)
        // Whole points, as a window has them: asked again once the window is there, the same frame exactly.
        return CGRect(x: put.minX.rounded(), y: put.minY.rounded(), width: put.width, height: put.height)
    }

    private static func corner(of frame: CGRect, on screen: CGRect) -> [Double] {
        [Double((frame.maxX - screen.minX) / max(screen.width, 1)),
         Double((frame.maxY - screen.minY) / max(screen.height, 1))]
    }

    /// Where it was moved to. Where it was put by the rules, perhaps pushed onto the screen, keeps the kept corner.
    static func keep(_ frame: CGRect, screen: CGRect, aspects: [CGFloat], in kept: inout RoomFacesKept) {
        let put = self.frame(kept, screen: screen, aspects: aspects)
        guard abs(put.maxX - frame.maxX) > 1 || abs(put.maxY - frame.maxY) > 1 else { return }
        kept.corner = corner(of: frame, on: screen)
    }

    /// An edge or corner was dragged from `was` to `now`: how large a face, and which way they run. The sides left
    /// alone stay where they are.
    static func dragged(from was: CGRect, to now: CGRect, screen: CGRect, aspects: [CGFloat],
                        in kept: inout RoomFacesKept) {
        let wider = abs(now.width - was.width) > 0.5
        let taller = abs(now.height - was.height) > 0.5
        guard wider || taller else { return }
        kept = read(kept)
        let count = max(1, aspects.count)
        let room = area(now.size)
        let across = nearest(room, aspects: aspects)
        let rows = rows(count, across: across)
        let byWidth = max(1, (room.width - gap * CGFloat(across - 1)) / CGFloat(across))
        let byHeight = max(1, (room.height - gap * CGFloat(rows - 1)) / CGFloat(rows) * shape(aspects, across: across))
        var face = wider && taller ? (byWidth * byHeight).squareRoot() : wider ? byWidth : byHeight
        face = min(max(face, smallestFace), largestFace,
                   fits(count, across: across, aspect: shape(aspects, across: across), screen: screen.size))
        if kept.one == true {
            kept.singleFace = Double(face)
        } else {
            kept.face = Double(count == 1 ? face * Self.face / alone : face)
            if count > 1 { kept.run = run(across, count: count) }
        }
        let size = size(kept, screen: screen.size, aspects: aspects)
        let x = wider && abs(now.minX - was.minX) < 0.5 ? now.minX : now.maxX - size.width
        let y = taller && abs(now.minY - was.minY) < 0.5 ? now.minY : now.maxY - size.height
        kept.corner = corner(of: onScreen(CGRect(origin: CGPoint(x: x, y: y), size: size), screen), on: screen)
    }

    /// A window's width and height, as kept until day 29, read as a size of face and, where it was plainly long, the
    /// way it ran.
    static func read(_ kept: RoomFacesKept) -> RoomFacesKept {
        var kept = kept
        if let had = kept.fewSize, had.count == 2, kept.face == nil {
            let room = area(CGSize(width: had[0], height: had[1]))
            let row = room.width > room.height * wide * 1.5
            kept.face = Double(min(max(row ? room.height * wide : room.width, smallestFace), largestFace))
            if row { kept.run = "row" } else if room.height > room.width * 1.5 { kept.run = "column" }
        }
        if let had = kept.singleSize, had.count == 2, kept.singleFace == nil {
            let room = area(CGSize(width: had[0], height: had[1]))
            kept.singleFace = Double(min(max(min(room.width, room.height * wide), smallestFace), largestFace))
        }
        (kept.fewSize, kept.singleSize) = (nil, nil)
        return kept
    }
}

/// The one line a press on a popped-out window's header leaves once let go, so that a button that "does nothing"
/// can be told from a press beside it. No names, no words of a person.
enum RoomHeaderPress {
    static let height: CGFloat = 58

    static func words(window: String, did: String?, at: CGPoint, size: CGSize, onButtons: Bool, pill: String,
                      out: Bool) -> String {
        if let did { return "\(window): header press did \(did)" }
        return "\(window): header press at \(Int(at.x)),\(Int(at.y)) did nothing (\(onButtons ? "on" : "not on") the pill "
            + "or Close, window \(Int(size.width))\u{00D7}\(Int(size.height)), pill \(pill)\(out ? ", shown to everyone" : ""))"
    }
}

/// Whose face is shown and where in the line. It does not jump: people shown keep their place, and only the one quiet
/// longest makes way.
struct RoomFacesOrder {
    /// The one large face stays at least this long.
    static let hold = RoomAuto.personEvery

    private(set) var shown: [String] = []
    private(set) var one: String?
    private var spoke: [String: TimeInterval] = [:]
    private var began: [String: TimeInterval] = [:]
    private var talked: Set<String> = []
    private var oneSince: TimeInterval = 0

    /// `present` in the room's order; `talking` who the room's own rule says is talking now.
    mutating func step(present: [String], talking: Set<String>, places: Int, onlyTalking: Bool,
                       now: TimeInterval) -> [String] {
        let here = Set(present)
        let talking = talking.intersection(here)
        for id in talking {
            if !talked.contains(id) { began[id] = now }
            spoke[id] = now
        }
        talked = talking
        spoke = spoke.filter { here.contains($0.key) }
        // Talking first, then who spoke last, then the room's order.
        let ranked = present.enumerated().sorted { a, b in
            let (x, y) = (spoke[a.element] ?? -.infinity, spoke[b.element] ?? -.infinity)
            if x != y { return x > y }
            return a.offset < b.offset
        }.map(\.element)
        if onlyTalking {
            step(one: ranked, talking: talking, now: now)
            return one.map { [$0] } ?? []
        }
        line(ranked, talking: talking, places: max(0, places))
        return shown
    }

    private mutating func step(one ranked: [String], talking: Set<String>, now: TimeInterval) {
        let latest = talking.max { (began[$0] ?? 0, $1) < (began[$1] ?? 0, $0) }
        var next = one.flatMap { ranked.contains($0) ? $0 : nil }
        if next == nil { next = latest ?? ranked.first }
        else if let latest, let had = next, !talking.contains(had), now - oneSince >= Self.hold { next = latest }
        // Nobody has spoken yet: the first one to do so comes up at once.
        else if let latest, let had = next, spoke[had] == nil { next = latest }
        if next != one { (one, oneSince) = (next, now) }
    }

    private mutating func line(_ ranked: [String], talking: Set<String>, places: Int) {
        var line = shown.filter(ranked.contains)
        while line.count > places {
            // The quietest longest goes; among equals, the last in the line.
            let gone = line.indices.min { (spoke[line[$0]] ?? -.infinity, -$0) < (spoke[line[$1]] ?? -.infinity, -$1) }!
            line.remove(at: gone)
        }
        for id in ranked where line.count < places && !line.contains(id) { line.append(id) }
        for id in ranked where talking.contains(id) && !line.contains(id) {
            let quiet = line.indices.filter { !talking.contains(line[$0]) }
            guard let at = quiet.min(by: { (spoke[line[$0]] ?? -.infinity, -$0) < (spoke[line[$1]] ?? -.infinity, -$1) })
            else { break }
            line[at] = id
        }
        shown = line
    }
}
