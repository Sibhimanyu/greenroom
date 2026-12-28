//
//  LabClickRules.swift
//
//  Did anything on the screen change after a click (docs/specs/lab.md R51)? Fed the fine pictures around each click, it
//  compares what follows within `answerMs` with the picture just before. The pointer is left out where it moved, and so
//  is whatever was already changing on its own. Whenever that cannot be told, the click counts as answered: a false
//  "nothing happened" is worse than a missed one. Foundation only; tested in Lab/Tests/LabClickRulesTests.swift.
//
import Foundation

struct LabClickWatcher {
    static let answerMs = 1_500
    /// The "before" picture is at least this long before the click: the two clocks are not exact.
    static let leadMs = 50
    static let settledMs = 250
    /// How far back to look for things that move on their own.
    static let ambientMs = 1_600
    /// Grey levels a cell must change by, and how many cells.
    static let cellTolerance = 16
    static let changedCells = 4
    /// The side of the square those cells must be in.
    static let block = 10

    private struct Pending {
        var click: LabPointerClick
        var before: LabLumaGrid?
        /// Cells that keep changing by themselves; nil until the first picture after the click.
        var ambient: [Bool] = []
        var answered = false
        var sawAfter = false
    }

    private var waiting: [LabPointerClick]
    private var pending: [Pending] = []
    private var recent: [(t: Int, grid: LabLumaGrid)] = []
    private var unanswered: [Int] = []
    private var lastMs = 0
    private let pointer: LabPointerTrack

    init(pointer: LabPointerTrack) {
        self.pointer = pointer
        waiting = pointer.clicks.sorted { $0.t < $1.t }
    }

    /// Whether pictures around `ms` are wanted more often than usual.
    static func isNearClick(_ ms: Int, clicks: [Int]) -> Bool {
        var low = 0, high = clicks.count
        while low < high {
            let mid = (low + high) / 2
            if clicks[mid] < ms - answerMs - 100 { low = mid + 1 } else { high = mid }
        }
        return low < clicks.count && clicks[low] - ambientMs - 100 <= ms
    }

    mutating func add(_ grid: LabLumaGrid, atMs ms: Int) {
        lastMs = ms
        while let click = waiting.first, ms > click.t - Self.leadMs {
            waiting.removeFirst()
            var p = Pending(click: click, before: recent.last?.grid)
            if let before = recent.last {
                (p.ambient, p.answered) = ambient(before: before.grid, click: click)
            } else {
                p.answered = true   // nothing to compare with
            }
            pending.append(p)
        }
        for i in pending.indices where !pending[i].answered {
            let click = pending[i].click
            guard ms > click.t, ms <= click.t + Self.answerMs, let before = pending[i].before else { continue }
            pending[i].sawAfter = true
            if changed(before, grid, ambient: pending[i].ambient, click: click, atMs: ms) { pending[i].answered = true }
        }
        while let p = pending.first, ms >= p.click.t + Self.answerMs {
            settle(p)
            pending.removeFirst()
        }
        recent.append((ms, grid))
        recent.removeAll { $0.t < ms - Self.ambientMs - Self.leadMs }
    }

    /// The times of the clicks nothing answered. A click too close to the end to tell counts as answered.
    mutating func finish() -> [Int] {
        pending = []
        waiting = []
        return unanswered
    }

    private mutating func settle(_ p: Pending) {
        if !p.answered, p.sawAfter { unanswered.append(p.click.t) }
    }

    /// Cells that changed twice or more, some time apart, in the pictures before the click (a video, a caret, a
    /// spinner; a hover changes once). And whether they make the click impossible to judge.
    private func ambient(before: LabLumaGrid, click: LabPointerClick) -> ([Bool], unsure: Bool) {
        let n = before.pixels.count
        var mask = [Bool](repeating: false, count: n)
        var lastChange = [Int](repeating: -1, count: n)
        let window = recent.filter { $0.t >= click.t - Self.ambientMs }
        guard window.count > 1 else { return (mask, false) }
        for k in 1..<window.count {
            let a = window[k - 1].grid, b = window[k].grid
            guard a.pixels.count == n, b.pixels.count == n else { continue }
            let t = window[k].t
            for i in 0..<n where abs(Int(a.pixels[i]) - Int(b.pixels[i])) > Self.cellTolerance {
                if lastChange[i] < 0 { lastChange[i] = t } else if t - lastChange[i] >= 300 { mask[i] = true }
            }
        }
        let w = before.width, h = before.height
        let areas = Self.areas(of: mask, width: w, height: h)
        mask = [Bool](repeating: false, count: n)
        let cx = Int(click.x * Double(w)), cy = Int(click.y * Double(h))
        var count = 0, near = false
        for area in areas {
            for y in area.y {
                for x in area.x { mask[y * w + x] = true }
            }
            count += area.x.count * area.y.count
            if area.x.overlaps((cx - 4)...(cx + 4)), area.y.overlaps((cy - 4)...(cy + 4)) { near = true }
        }
        // Much of the screen on the move (scrolling, video), or motion right where the click was.
        return (mask, near || Double(count) > Double(n) * 0.15)
    }

    /// The rectangles around what moves: blocks with a few moving cells, joined with their neighbours. A video is
    /// masked whole, not only where its picture happened to change just now.
    private static func areas(of mask: [Bool], width: Int, height: Int) -> [(x: Range<Int>, y: Range<Int>)] {
        let side = block, columns = (width + side - 1) / side, rows = (height + side - 1) / side
        var counts = [Int](repeating: 0, count: columns * rows)
        for i in mask.indices where mask[i] { counts[(i / width / side) * columns + (i % width) / side] += 1 }
        var seen = counts.map { $0 < 2 }
        var out: [(x: Range<Int>, y: Range<Int>)] = []
        for start in counts.indices where !seen[start] {
            var stack = [start]
            seen[start] = true
            var x0 = columns, x1 = 0, y0 = rows, y1 = 0
            while let i = stack.popLast() {
                let x = i % columns, y = i / columns
                x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y)
                for ny in max(0, y - 2)...min(rows - 1, y + 2) {
                    for nx in max(0, x - 2)...min(columns - 1, x + 2) where !seen[ny * columns + nx] {
                        seen[ny * columns + nx] = true
                        stack.append(ny * columns + nx)
                    }
                }
            }
            let margin = side / 2
            out.append((max(0, x0 * side - margin)..<min(width, (x1 + 1) * side + margin),
                        max(0, y0 * side - margin)..<min(height, (y1 + 1) * side + margin)))
        }
        return out
    }

    private func changed(_ before: LabLumaGrid, _ after: LabLumaGrid, ambient: [Bool], click: LabPointerClick, atMs ms: Int) -> Bool {
        guard before.width == after.width, before.height == after.height else { return true }
        let w = before.width, h = before.height
        // Where the pointer was in either picture. A position older than `settledMs` before the click says nothing: the
        // pointer has come to rest since (the log can leave out its last step), and where it rests is where it clicked.
        let at = (x: click.x, y: click.y)
        let arriving = samples(after: click.t - Self.settledMs, through: click.t)
        var later = samples(after: max(click.t, ms - 150), through: ms + 100)
        later.insert(samples(after: click.t, through: max(click.t, ms - 150)).last ?? at, at: 0)
        var places = Self.joined(arriving + [at], step: 6 / Double(w)) + Self.joined(later, step: 6 / Double(w))
        // When it never left the click, it is the same in both pictures and hides nothing.
        let moved = places.contains { abs($0.x - click.x) * Double(w) > 1 || abs($0.y - click.y) * Double(h) > 1 }
        if !moved { places = [] }
        var hidden: [(x: ClosedRange<Int>, y: ClosedRange<Int>)] = []
        for p in places {
            let x = Int(p.x * Double(w)), y = Int(p.y * Double(h))
            hidden.append(((x - 5)...(x + 8), (y - 4)...(y + 9)))
        }
        // Changed cells count only when they are together: encoder noise is sprinkled about.
        let columns = w / Self.block + 1
        var counts = [Int](repeating: 0, count: columns * (h / Self.block + 1))
        for y in 0..<h {
            for x in 0..<w {
                let i = y * w + x
                guard abs(Int(before.pixels[i]) - Int(after.pixels[i])) > Self.cellTolerance, !ambient[i],
                      !hidden.contains(where: { $0.x.contains(x) && $0.y.contains(y) }) else { continue }
                let b = (y / Self.block) * columns + x / Self.block
                counts[b] += 1
                if counts[b] >= Self.changedCells { return true }
            }
        }
        return false
    }

    /// Positions are a tenth of a second apart and a moving pointer is in between: fill the way from each to the next.
    private static func joined(_ points: [(x: Double, y: Double)], step: Double) -> [(x: Double, y: Double)] {
        guard var last = points.first else { return [] }
        var out = [last]
        for p in points.dropFirst() {
            let n = min(64, max(1, Int((max(abs(p.x - last.x), abs(p.y - last.y)) / step).rounded(.up))))
            for i in 1...n {
                let f = Double(i) / Double(n)
                out.append((last.x + (p.x - last.x) * f, last.y + (p.y - last.y) * f))
            }
            last = p
        }
        return out
    }

    /// The logged positions after `from`, up to and including `through`.
    private func samples(after from: Int, through: Int) -> [(x: Double, y: Double)] {
        var low = 0, high = pointer.t.count
        while low < high {
            let mid = (low + high) / 2
            if pointer.t[mid] <= from { low = mid + 1 } else { high = mid }
        }
        var out: [(x: Double, y: Double)] = []
        while low < pointer.t.count, pointer.t[low] <= through { out.append((pointer.x[low], pointer.y[low])); low += 1 }
        return out
    }
}
