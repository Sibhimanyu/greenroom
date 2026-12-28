//
//  LabScreenRules.swift
//
//  Cutting a screen recording into screens and visits (docs/specs/lab.md R51), from a stream of small grey pictures.
//  `LabScreenAnalyzer` reads the video and feeds `LabScreenBuilder` one picture every `sampleMs`; nothing here touches
//  a file. How it decides:
//
//    same screen   the picture is compared tile by tile; a screen is left only when a large share of the tiles that
//                  have anything in them changed (a pointer, caret, hover, spinner or menu changes few). A dimmed
//                  backdrop is allowed for. Tiles that keep changing on their own (a video) are left out.
//    settled       nothing is named until the picture has held still, so transitions belong to the screen before.
//    scrolling     a vertical shift between pictures is followed and added up; past `scrollStep` of the height from
//                  every known position of the page it is its own screen, `scrollOf` the page.
//    moving        a picture that never settles (full-screen video) is one "moving" screen, not hundreds.
//
//  Foundation only; tested in Lab/Tests/LabScreenRulesTests.swift.
//
import Foundation

/// A small grey picture, row by row from the top.
struct LabLumaGrid: Equatable {
    var width: Int
    var height: Int
    var pixels: [UInt8]

    init(width: Int, height: Int, pixels: [UInt8]) {
        self.width = width; self.height = height; self.pixels = pixels
    }

    /// Each cell the mean of an `fx` by `fy` box; a partial box at the right or bottom edge is dropped.
    func shrunk(_ fx: Int, _ fy: Int) -> LabLumaGrid {
        let w = width / fx, h = height / fy
        var out = [UInt8](repeating: 0, count: w * h)
        pixels.withUnsafeBufferPointer { p in
            for y in 0..<h {
                for x in 0..<w {
                    var sum = 0
                    for dy in 0..<fy {
                        let row = (y * fy + dy) * width + x * fx
                        for dx in 0..<fx { sum += Int(p[row + dx]) }
                    }
                    out[y * w + x] = UInt8(sum / (fx * fy))
                }
            }
        }
        return LabLumaGrid(width: w, height: h, pixels: out)
    }
}

enum LabScreenRules {
    /// The pictures the analyser hands over: this wide, the height following the screen's shape.
    static let fineWidth = 480
    /// How often the builder wants one.
    static let sampleMs = 200
    /// A visit shorter than this is a transition and goes to its neighbour.
    static let minVisitMs = 700
    /// Scrolled further than this share of the height from a known position, a page is a screen of its own.
    static let scrollStep = 0.15
    static let maxScreens = 60

    /// Grey levels two cells must differ by to count as changed.
    static let cellTolerance = 12
    /// The side of a tile, in cells of the screen grid.
    static let tile = 5
    /// Changed tiles over tiles with something in them: above this it is another screen.
    static let differentShare = 0.4
    /// Or this much of the whole picture changed.
    static let differentArea = 0.45
    /// Two pictures in a row this alike are still.
    static let quietShare = 0.08
    /// Samples in a row that must be still before a new screen is named (and, out of a moving screen, ten times as long).
    static let settleSamples = 2
    static let movingSettleSamples = 10
    /// Never still for this long, and not scrolling: a moving screen.
    static let movingAfterMs = 4_000

    /// How much of one picture changed: `share` of the tiles with anything in them, `area` of all tiles.
    struct Change: Equatable {
        var share: Double
        var area: Double
        var isDifferent: Bool { share > LabScreenRules.differentShare || area > LabScreenRules.differentArea }
    }

    /// A screen grid with which tiles have anything in them.
    struct Look {
        var grid: LabLumaGrid
        var inked: [Bool]

        var columns: Int { (grid.width + LabScreenRules.tile - 1) / LabScreenRules.tile }
        var rows: Int { (grid.height + LabScreenRules.tile - 1) / LabScreenRules.tile }

        init(_ grid: LabLumaGrid) {
            self.grid = grid
            let t = LabScreenRules.tile
            let columns = (grid.width + t - 1) / t, rows = (grid.height + t - 1) / t
            var edges = [Int](repeating: 0, count: columns * rows)
            let w = grid.width, h = grid.height
            grid.pixels.withUnsafeBufferPointer { p in
                for y in 0..<max(0, h - 1) {
                    for x in 0..<max(0, w - 1) {
                        let i = y * w + x, v = Int(p[i])
                        if abs(v - Int(p[i + 1])) > 8 || abs(v - Int(p[i + w])) > 8 { edges[(y / t) * columns + x / t] += 1 }
                    }
                }
            }
            inked = edges.map { $0 >= 2 }
        }
    }

    /// `b` against `a`, not counting the tiles in `ignore`. A backdrop dimmed (or lit again) behind a dialog is
    /// taken as unchanged where it is only dimmer.
    static func change(_ a: Look, _ b: Look, ignore: [Bool]? = nil) -> Change {
        guard a.grid.width == b.grid.width, a.grid.height == b.grid.height else { return Change(share: 1, area: 1) }
        let gain = dimming(a.grid, b.grid)
        let t = tile, w = a.grid.width, h = a.grid.height, columns = a.columns
        var differing = [Int](repeating: 0, count: a.inked.count)
        a.grid.pixels.withUnsafeBufferPointer { p in
            b.grid.pixels.withUnsafeBufferPointer { q in
                for y in 0..<h {
                    for x in 0..<w {
                        let i = y * w + x
                        let was = Int(p[i]), now = Int(q[i])
                        if abs(now - was) <= cellTolerance { continue }
                        if gain != 1, abs(now - min(255, Int(Double(was) * gain))) <= cellTolerance { continue }
                        differing[(y / t) * columns + x / t] += 1
                    }
                }
            }
        }
        var changed = 0, active = 0, total = 0
        for i in differing.indices {
            if let ignore, ignore[i] { continue }
            total += 1
            let moved = differing[i] >= 2
            if moved { changed += 1 }
            if moved || a.inked[i] || b.inked[i] { active += 1 }
        }
        // A few changed tiles on an all but blank picture are not another screen.
        let floor = max(active, total / 10, 1)
        return Change(share: Double(changed) / Double(floor), area: Double(changed) / Double(max(total, 1)))
    }

    /// The one factor the whole of `a` was multiplied by to give most of `b`, else 1.
    static func dimming(_ a: LabLumaGrid, _ b: LabLumaGrid) -> Double {
        var ratios: [Double] = []
        for i in stride(from: 0, to: a.pixels.count, by: 7) where a.pixels[i] > 60 {
            ratios.append(Double(b.pixels[i]) / Double(a.pixels[i]))
        }
        guard ratios.count > 20 else { return 1 }
        ratios.sort()
        let k = ratios[ratios.count / 2]
        guard k < 0.93 || k > 1.07, k > 0.25, k < 4 else { return 1 }
        // Only when it really is one factor: most of the bright cells near it.
        let near = ratios.filter { abs($0 - k) < 0.04 }.count
        return Double(near) > Double(ratios.count) * 0.6 ? k : 1
    }

    /// How many rows `now` is scrolled from `was` (positive: further down the page), or nil when a vertical shift does
    /// not explain the difference. Cells that stayed put (a fixed header or sidebar, blank paper) do not vote.
    /// Both grids are full height (`fineWidth / 5` wide).
    static func shift(from was: LabLumaGrid, to now: LabLumaGrid) -> Int? {
        let w = now.width, h = now.height
        guard was.width == w, was.height == h, h > 20 else { return nil }
        let tolerance = 18
        var moved: [(x: Int, y: Int, v: Int)] = []
        var inked = 0
        now.pixels.withUnsafeBufferPointer { q in
            was.pixels.withUnsafeBufferPointer { p in
                for y in 0..<(h - 1) {
                    for x in 0..<(w - 1) {
                        let i = y * w + x, v = Int(q[i])
                        guard abs(v - Int(q[i + 1])) > 12 || abs(v - Int(q[i + w])) > 12 else { continue }
                        inked += 1
                        if abs(v - Int(p[i])) > tolerance { moved.append((x, y, v)) }
                    }
                }
            }
        }
        let needed = max(120, inked / 4)
        guard moved.count >= needed else { return nil }
        let reach = h * 4 / 5
        func score(_ dy: Int, every: Int) -> (matched: Int, seen: Int) {
            var matched = 0, seen = 0
            was.pixels.withUnsafeBufferPointer { p in
                var i = 0
                while i < moved.count {
                    let c = moved[i]
                    i += every
                    let y = c.y + dy
                    if y < 0 || y >= h { continue }
                    seen += 1
                    // A row either side: the page moves by pixels, not by whole cells.
                    if abs(c.v - Int(p[y * w + c.x])) <= tolerance { matched += 1 }
                    else if y > 0, abs(c.v - Int(p[(y - 1) * w + c.x])) <= tolerance { matched += 1 }
                    else if y + 1 < h, abs(c.v - Int(p[(y + 1) * w + c.x])) <= tolerance { matched += 1 }
                }
            }
            return (matched, seen)
        }
        let every = max(1, moved.count / 500)
        var candidates: [(dy: Int, ratio: Double)] = []
        for dy in -reach...reach where abs(dy) >= 3 {
            let s = score(dy, every: every)
            guard s.seen >= 30 else { continue }
            candidates.append((dy, Double(s.matched) / Double(s.seen)))
        }
        var best: (dy: Int, ratio: Double)?
        for c in candidates.sorted(by: { $0.ratio > $1.ratio }).prefix(8) {
            // Of the rows either side of the true shift, the one that matches exactly most often.
            let s = score(c.dy, every: 1)
            guard s.seen >= needed / 2, s.matched >= 80 else { continue }
            var exact = 0
            for m in moved where m.y + c.dy >= 0 && m.y + c.dy < h {
                if abs(m.v - Int(was.pixels[(m.y + c.dy) * w + m.x])) <= tolerance { exact += 1 }
            }
            let ratio = (Double(s.matched) + Double(exact)) / 2 / Double(s.seen)
            if best == nil || ratio > best!.ratio || (ratio == best!.ratio && abs(c.dy) < abs(best!.dy)) { best = (c.dy, ratio) }
        }
        guard let best, best.ratio >= 0.6 else { return nil }
        return best.dy
    }
}

/// Feed it one picture after another, then `finish`. Holds one or two small pictures per screen, never the video.
struct LabScreenBuilder {
    private struct Known {
        var id: Int
        var scrollOf: Int?
        /// Rows down its page.
        var offset: Int
        var stillMs: Int
        var first: LabScreenRules.Look
        var latest: LabScreenRules.Look
        var tall: LabLumaGrid
        var moving = false

        var page: Int { scrollOf ?? id }
    }

    private var known: [Known] = []
    private var visits: [LabScreenVisit] = []
    private var current = -1
    private var offset = 0
    private var previous: (look: LabScreenRules.Look, tall: LabLumaGrid)?
    /// Since when the picture has not been the current screen.
    private var pendingSince: Int?
    private var unsettledSince: Int?
    private var quiet = 0
    private var quietSince = 0
    /// Rows scrolled since the current screen, and whether something other than a scroll got in the way.
    private var scrolled = 0
    private var broken = false
    private var heat: [Float] = []
    private var lastMs = 0

    /// `grid` is the fine picture (`fineWidth` wide), `ms` into the take.
    mutating func add(_ grid: LabLumaGrid, atMs ms: Int) {
        let look = LabScreenRules.Look(grid.shrunk(3, 3))
        let tall = grid.shrunk(5, 1)
        lastMs = ms
        defer { previous = (look, tall) }
        guard let previous else {
            heat = [Float](repeating: 0, count: look.inked.count)
            current = newScreen(look, tall, scrollOf: nil, offset: 0, at: ms)
            visits.append(LabScreenVisit(screen: known[current].id, startMs: ms, endMs: ms))
            return
        }
        // Against the picture before: a scroll, stillness, or something else.
        var mask = volatileTiles()
        let step = LabScreenRules.change(previous.look, look, ignore: mask)
        var dy: Int?
        if step.area > 0.01 { dy = LabScreenRules.shift(from: previous.tall, to: tall) }
        if let dy {
            scrolled += dy
            quiet = 0
        } else {
            if step.area < 0.35 { warm(previous.look.grid, look.grid); mask = volatileTiles() }
            if LabScreenRules.change(previous.look, look, ignore: mask).share <= LabScreenRules.quietShare {
                if quiet == 0 { quietSince = ms }
                quiet += 1
            } else {
                quiet = 0
                if step.isDifferent { broken = true }
            }
        }
        if quiet > 0 { unsettledSince = nil } else if dy != nil { unsettledSince = nil } else if unsettledSince == nil { unsettledSince = ms }

        let screen = known[current]
        let same = !screen.moving && (!LabScreenRules.change(screen.first, look, ignore: mask).isDifferent
            || !LabScreenRules.change(screen.latest, look, ignore: mask).isDifferent)
        if same, scrolled == 0 {
            pendingSince = nil
            broken = false
            if quiet > 0 { known[current].latest = look; known[current].tall = tall }
            return
        }
        if pendingSince == nil { pendingSince = ms }
        let wanted = screen.moving ? LabScreenRules.movingSettleSamples : LabScreenRules.settleSamples
        if quiet >= wanted {
            settle(look, tall, at: ms, mask: mask)
        } else if !screen.moving, let since = unsettledSince, ms - since >= LabScreenRules.movingAfterMs {
            let moving = known.firstIndex { $0.moving } ?? {
                let i = newScreen(look, tall, scrollOf: nil, offset: 0, at: ms)
                known[i].moving = true
                return i
            }()
            switchTo(moving, at: since)
            offset = 0
        }
    }

    /// The picture has settled and is not where we were: name it.
    private mutating func settle(_ look: LabScreenRules.Look, _ tall: LabLumaGrid, at ms: Int, mask: [Bool]?) {
        let here = known[current]
        // Out of a moving screen "since it differed" says nothing: everything differed. Since it held still.
        let from = here.moving ? quietSince : pendingSince ?? ms
        var found: Int?
        var at = 0
        if !here.moving, !broken, scrolled != 0 {
            at = offset + scrolled
            found = place(onPage: here.page, at: at, look, tall, ms)
        } else if let i = bestMatch(look, within: true) {
            found = i
            at = known[i].offset
        } else {
            // Not a screen seen before: perhaps a screen seen before, scrolled (back to a page where it was left).
            for i in recentScreens() {
                guard let dy = LabScreenRules.shift(from: known[i].tall, to: tall) else { continue }
                at = known[i].offset + dy
                found = place(onPage: known[i].page, at: at, look, tall, ms)
                break
            }
        }
        let i: Int
        if let found { i = found }
        else if known.count >= LabScreenRules.maxScreens { i = bestMatch(look, within: false) ?? current; at = known[i].offset }
        else { i = newScreen(look, tall, scrollOf: nil, offset: 0, at: ms); at = 0 }
        if i != current { switchTo(i, at: from) }
        known[i].latest = look
        known[i].tall = tall
        offset = at
        scrolled = 0
        broken = false
        pendingSince = nil
    }

    /// The screen of `page` nearest `at`, or a new scrolled part of it.
    private mutating func place(onPage page: Int, at: Int, _ look: LabScreenRules.Look, _ tall: LabLumaGrid, _ ms: Int) -> Int? {
        let limit = Int((Double(tall.height) * LabScreenRules.scrollStep).rounded())
        let near = known.indices.filter { !known[$0].moving && known[$0].page == page && abs(known[$0].offset - at) <= limit }
            .min { abs(known[$0].offset - at) < abs(known[$1].offset - at) }
        if let near { return near }
        guard known.count < LabScreenRules.maxScreens else { return nil }
        return newScreen(look, tall, scrollOf: page, offset: at, at: ms)
    }

    /// The known screen most like `look`; with `within`, only one that is the same screen.
    private func bestMatch(_ look: LabScreenRules.Look, within: Bool) -> Int? {
        var best: (i: Int, share: Double)?
        for i in known.indices where !known[i].moving {
            for reference in [known[i].first, known[i].latest] {
                let c = LabScreenRules.change(reference, look)
                if within, c.isDifferent { continue }
                if best == nil || c.share < best!.share { best = (i, c.share) }
            }
        }
        return best?.i
    }

    private func recentScreens() -> [Int] {
        var out: [Int] = []
        for visit in visits.reversed() {
            guard let i = known.firstIndex(where: { $0.id == visit.screen }), !known[i].moving, !out.contains(i) else { continue }
            out.append(i)
            if out.count == 3 { break }
        }
        return out
    }

    private mutating func newScreen(_ look: LabScreenRules.Look, _ tall: LabLumaGrid, scrollOf: Int?, offset: Int, at ms: Int) -> Int {
        known.append(Known(id: (known.last?.id ?? 0) + 1, scrollOf: scrollOf, offset: offset, stillMs: ms, first: look, latest: look, tall: tall))
        return known.count - 1
    }

    private mutating func switchTo(_ i: Int, at ms: Int) {
        let at = max(ms, visits.last?.startMs ?? ms)
        if !visits.isEmpty { visits[visits.count - 1].endMs = at }
        visits.append(LabScreenVisit(screen: known[i].id, startMs: at, endMs: at))
        current = i
        heat = [Float](repeating: 0, count: heat.count)
        scrolled = 0
        broken = false
        pendingSince = nil
        unsettledSince = nil
    }

    // MARK: Parts that move on their own

    private mutating func warm(_ a: LabLumaGrid, _ b: LabLumaGrid) {
        guard a.width == b.width, a.height == b.height else { return }
        let t = LabScreenRules.tile, columns = (a.width + t - 1) / t
        var differing = [Int](repeating: 0, count: heat.count)
        for y in 0..<a.height {
            for x in 0..<a.width where abs(Int(a.pixels[y * a.width + x]) - Int(b.pixels[y * a.width + x])) > LabScreenRules.cellTolerance {
                differing[(y / t) * columns + x / t] += 1
            }
        }
        for i in heat.indices { heat[i] = heat[i] * 0.85 + (differing[i] >= 2 ? 1 : 0) }
    }

    /// Tiles that changed in at least three of the last few samples.
    private func volatileTiles() -> [Bool]? {
        guard heat.contains(where: { $0 > 2.2 }) else { return nil }
        return heat.map { $0 > 2.2 }
    }

    // MARK: The end

    /// Screens and visits, the visits ending at `endMs`. Short visits are folded into a neighbour, screens nothing is
    /// left of are dropped, and ids are renumbered in the order first seen.
    func finish(endMs: Int) -> (screens: [LabScreen], visits: [LabScreenVisit]) {
        guard !visits.isEmpty else { return ([], []) }
        var all = visits
        all[all.count - 1].endMs = max(endMs, lastMs, all[all.count - 1].startMs)
        var kept: [LabScreenVisit] = []
        var carried: Int?
        for var v in all {
            if let c = carried { v.startMs = c; carried = nil }
            if v.endMs - v.startMs < LabScreenRules.minVisitMs {
                if kept.isEmpty { carried = v.startMs } else { kept[kept.count - 1].endMs = v.endMs }
            } else if kept.last?.screen == v.screen {
                kept[kept.count - 1].endMs = v.endMs
            } else {
                kept.append(v)
            }
        }
        // A take shorter than one visit is still one screen.
        if kept.isEmpty, let last = all.last { kept = [LabScreenVisit(screen: last.screen, startMs: carried ?? last.startMs, endMs: last.endMs)] }

        var numbers: [Int: Int] = [:]   // id while reading -> id in the file
        var order: [Known] = []
        for v in kept where numbers[v.screen] == nil {
            guard let k = known.first(where: { $0.id == v.screen }) else { continue }
            order.append(k)
            numbers[k.id] = order.count
        }
        // A page's scrolled parts point at it; when the page itself was folded away, at the first part that stayed.
        let screens = order.map { k in
            let root = numbers[k.page] ?? order.firstIndex { $0.page == k.page }.map { $0 + 1 }
            let id = numbers[k.id] ?? 0
            return LabScreen(id: id, scrollOf: root == id ? nil : root, stillMs: k.stillMs)
        }
        let renamed = kept.map { LabScreenVisit(screen: numbers[$0.screen] ?? 1, startMs: $0.startMs, endMs: $0.endMs) }
        return (screens, renamed)
    }
}
