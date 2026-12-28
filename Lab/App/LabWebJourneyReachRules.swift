//
//  LabWebJourneyReachRules.swift
//
//  Website tests (docs/specs/lab.md R52): which parts of a page each tester had in view, for how long and how much of
//  them, only while the page was in front. Testers with different windows are lined up by element, never by pixel.
//  What cannot be placed is counted as unknown. Foundation only; tested in Lab/Tests/LabWebJourneyRulesTests.swift.
//
import Foundation

struct LabWebPartTester: Equatable {
    /// Time with at least half of it in view (or it filling half the window).
    var dwellMs = 0
    /// Time with any of it in view.
    var glimpseMs = 0
    var idleMs = 0
    var maxShare = 0.0
    /// Over the time any of it was in view.
    var meanShare = 0.0
    var firstSeenMs: Int?
}

struct LabWebPart: Equatable {
    var page: Int
    var el: LabWebElement
    var fixed: Bool
    /// Where it sits down the page, 0 to 1, as a middle of the testers' layouts: for ordering only.
    var depth: Double
    /// Testers whose layout had it at all. One whose window hid it is not in here, and did not "miss" it.
    var testers: [String: LabWebPartTester]

    var reached: [String] { testers.filter { $0.value.dwellMs >= LabWebReachRules.reachMs }.keys.sorted() }
}

struct LabWebReach: Equatable {
    var parts: [LabWebPart]
    /// Time a page was in front but what was in view could not be worked out, by tester.
    var unknownMs: [String: Int]
    /// Parts in view just before each visit was left, top to bottom (fixed parts left out).
    var lastInView: [LabWebVisitID: [String]]

    func part(page: Int, key: String) -> LabWebPart? { parts.first { $0.page == page && $0.el.key == key } }
}

/// Where everything on one visit's page was, from its layouts and views.
struct LabWebPageGeometry {
    /// A width change between a layout and a view that moves things about.
    static let widthTolerance = 2.0
    static let lateLayoutMs = 2_000

    struct Placed {
        var el: LabWebElement
        var fixed: Bool
        /// On the page; for a fixed element, in the window.
        var rect: LabWebRect
        /// The inner scrolling box it is inside: then `rect` is in the box's own content.
        var box: String?
    }

    struct Layout {
        var t: Int
        var width: Double?
        var height: Double?
        var els: [Placed]
        /// Each scrolling box's place on the page.
        var boxes: [String: LabWebRect]
    }

    var layouts: [Layout] = []
    private var views: [(t: Int, rect: LabWebRect, pageHeight: Double?)] = []
    private var boxViews: [String: [(t: Int, rect: LabWebRect)]] = [:]

    static func isInside(_ path: [String]?, _ box: [String]?) -> Bool {
        guard let path, let box, !box.isEmpty, path.count > box.count else { return false }
        return Array(path.prefix(box.count)) == box
    }

    /// Every scrolling box of a visit, as key to path: those a layout marks, and those that said where they are.
    static func boxPaths(_ visit: LabWebVisitLog) -> [String: [String]] {
        var out: [String: [String]] = [:]
        for layout in visit.layouts {
            for b in layout.els ?? [] where b.scroll == true { if let path = b.el.path { out[b.el.key] = path } }
        }
        for events in visit.boxViews.values { if let box = events.first?.box, let path = box.path { out[box.key] = path } }
        return out
    }

    /// `boxes`: every scrolling box known on this page, moved or not, as key to path.
    init(_ visit: LabWebVisitLog, boxes: [String: [String]]) {
        views = visit.views.compactMap { v in LabWebRect(v.rect).map { (v.t, $0, v.page?.count == 2 ? v.page?[1] : nil) } }
        boxViews = visit.boxViews.mapValues { list in list.compactMap { v in LabWebRect(v.rect).map { (v.t, $0) } } }
        for event in visit.layouts {
            guard let els = event.els else { continue }
            let view = window(at: event.t)
            var boxRects: [String: LabWebRect] = [:]
            for b in els where boxes[b.el.key] != nil { boxRects[b.el.key] = LabWebRect(b.rect) }
            let placed = els.compactMap { b -> Placed? in
                guard var rect = LabWebRect(b.rect) else { return nil }
                if b.fixed == true {
                    // The log gives page coordinates; in the window it stays where it was at that moment.
                    guard let view else { return nil }
                    return Placed(el: b.el, fixed: true, rect: rect.offset(-view.x, -view.y), box: nil)
                }
                let inside = boxes.filter { Self.isInside(b.el.path, $0.value) }.max { $0.value.count < $1.value.count }?.key
                if let inside, let outer = boxRects[inside] {
                    let scroll = box(inside, at: event.t)
                    rect = rect.offset(-outer.x + (scroll?.x ?? 0), -outer.y + (scroll?.y ?? 0))
                }
                return Placed(el: b.el, fixed: false, rect: rect, box: inside)
            }
            layouts.append(Layout(t: event.t, width: view?.w, height: view?.h, els: placed, boxes: boxRects))
        }
    }

    /// The window at `t`; before the first view, nothing is known.
    func window(at t: Int) -> LabWebRect? {
        var low = 0, high = views.count
        while low < high { let mid = (low + high) / 2; if views[mid].t <= t { low = mid + 1 } else { high = mid } }
        if low > 0 { return views[low - 1].rect }
        // A layout may arrive just before the first view.
        if let first = views.first, first.t - t <= 500 { return first.rect }
        return nil
    }

    func pageHeight(at t: Int) -> Double? { views.last { $0.t <= t }?.pageHeight ?? views.first?.pageHeight }

    /// Where an inner box is scrolled to: at the start until it says it moved.
    func box(_ key: String, at t: Int) -> LabWebRect? { boxViews[key]?.last { $0.t <= t }?.rect }

    /// The layout that describes the page at `t` in a window this wide. Nil when none does.
    func layout(at t: Int, width: Double) -> Layout? {
        func fits(_ l: Layout) -> Bool { l.width.map { abs($0 - width) <= Self.widthTolerance } ?? true }
        let past = layouts.last { $0.t <= t }
        if let past, fits(past) { return past }
        // The first layout comes late, and so does the one after a resize.
        return layouts.first { $0.t > t && fits($0) && (past == nil || $0.t - t <= Self.lateLayoutMs) }
    }

    var changeTimes: [Int] { views.map(\.t) + boxViews.values.flatMap { $0.map(\.t) } + layouts.map(\.t) }

    /// Height of what fixed bars cover at the top and bottom of a window.
    static func bars(_ els: [Placed], window: LabWebRect) -> (top: Double, bottom: Double) {
        func band(_ list: [Placed], _ height: ([Placed]) -> Double) -> Double {
            // A lone button in a corner is not a bar.
            let covered = list.map { min($0.rect.maxX, window.w) - max($0.rect.x, 0) }.reduce(0, +)
            return covered >= window.w * 0.5 ? height(list) : 0
        }
        let fixed = els.filter(\.fixed)
        let top = fixed.filter { $0.rect.y <= window.h * 0.08 && $0.rect.maxY <= window.h * 0.35 }
        let bottom = fixed.filter { $0.rect.maxY >= window.h * 0.92 && $0.rect.y >= window.h * 0.65 }
        return (band(top) { $0.map(\.rect.maxY).max() ?? 0 }, band(bottom) { window.h - ($0.map(\.rect.y).min() ?? window.h) })
    }

    /// The part of an element that can be seen: its share of the element, and whether that counts as seeing it.
    func visible(_ el: Placed, in layout: Layout, window: LabWebRect, bars: (top: Double, bottom: Double), at t: Int)
        -> (share: Double, seen: Bool)? {
        let usable = max(1, window.h - bars.top - bars.bottom)
        var shown: LabWebRect?
        var full = el.rect
        if el.fixed {
            shown = el.rect.intersection(LabWebRect(x: 0, y: 0, w: window.w, h: window.h))
        } else {
            let open = LabWebRect(x: window.x, y: window.y + bars.top, w: window.w, h: usable)
            if let key = el.box {
                guard let outer = layout.boxes[key] else { return nil }
                let scroll = box(key, at: t) ?? LabWebRect(x: 0, y: 0, w: outer.w, h: outer.h)
                let inBox = el.rect.intersection(LabWebRect(x: scroll.x, y: scroll.y, w: outer.w, h: outer.h))
                full = el.rect.offset(outer.x - scroll.x, outer.y - scroll.y)
                shown = inBox.flatMap { $0.offset(outer.x - scroll.x, outer.y - scroll.y).intersection(open) }
            } else {
                shown = el.rect.intersection(open)
            }
        }
        guard let shown, full.area > 0 else { return (0, false) }
        let share = min(1, shown.area / full.area)
        return (share, share >= LabWebReachRules.seenShare || shown.h >= usable * LabWebReachRules.seenShare)
    }
}

enum LabWebReachRules {
    static let seenShare = 0.5
    /// Less than this in view is scrolling past.
    static let reachMs = 500
    /// How long before leaving the last look is taken.
    static let beforeLeavingMs = 50

    static func boxPaths(_ timelines: [LabWebTimeline], pages: LabWebPages) -> [Int: [String: [String]]] {
        var out: [Int: [String: [String]]] = [:]
        for timeline in timelines {
            for visit in timeline.visits {
                guard let page = pages.page(of: visit.id) else { continue }
                out[page, default: [:]].merge(LabWebPageGeometry.boxPaths(visit)) { $1 }
            }
        }
        return out
    }

    private struct PartKey: Hashable { var page: Int; var key: String }

    private struct Sum {
        var el: LabWebElement
        var fixed: Bool
        var depths: [Double] = []
        var testers: [String: (value: LabWebPartTester, shareMs: Double)] = [:]
    }

    static func overlapMs(_ start: Int, _ end: Int, _ spans: [(start: Int, end: Int)]) -> Int {
        spans.reduce(0) { $0 + max(0, min(end, $1.end) - max(start, $1.start)) }
    }

    static func find(_ timelines: [LabWebTimeline], pages: LabWebPages) -> LabWebReach {
        let boxes = boxPaths(timelines, pages: pages)
        var sums: [PartKey: Sum] = [:]
        var unknown: [String: Int] = [:]
        var last: [LabWebVisitID: [String]] = [:]
        for timeline in timelines {
            for visit in timeline.visits {
                guard let page = pages.page(of: visit.id) else { continue }
                let geometry = LabWebPageGeometry(visit, boxes: boxes[page] ?? [:])
                // Every part the tester's page had, in view or not.
                for layout in geometry.layouts {
                    let height = max(1, geometry.pageHeight(at: layout.t) ?? layout.els.map(\.rect.maxY).max() ?? 1)
                    for el in layout.els where !el.el.key.isEmpty {
                        let key = PartKey(page: page, key: el.el.key)
                        if sums[key] == nil { sums[key] = Sum(el: el.el, fixed: el.fixed) }
                        if sums[key]!.testers[timeline.tester] == nil {
                            sums[key]!.testers[timeline.tester] = (LabWebPartTester(), 0)
                            sums[key]!.depths.append(el.fixed ? 0 : min(1, max(0, el.rect.y / height)))
                        }
                    }
                }
                let spans = timeline.front(of: visit.id.visit)
                var changes = geometry.changeTimes
                changes.sort()
                for span in spans {
                    var cuts = [span.start]
                    cuts += changes.filter { $0 > span.start && $0 < span.end }
                    cuts.append(span.end)
                    for (from, to) in zip(cuts, cuts.dropFirst()) where to > from {
                        guard let window = geometry.window(at: from), let layout = geometry.layout(at: from, width: window.w) else {
                            unknown[timeline.tester, default: 0] += to - from
                            continue
                        }
                        let bars = LabWebPageGeometry.bars(layout.els, window: window)
                        let idle = overlapMs(from, to, timeline.idle)
                        for el in layout.els where !el.el.key.isEmpty {
                            guard let view = geometry.visible(el, in: layout, window: window, bars: bars, at: from), view.share > 0
                            else { continue }
                            let key = PartKey(page: page, key: el.el.key)
                            var entry = sums[key]!.testers[timeline.tester]!
                            entry.value.glimpseMs += to - from
                            entry.value.maxShare = max(entry.value.maxShare, view.share)
                            entry.shareMs += view.share * Double(to - from)
                            if view.seen {
                                entry.value.dwellMs += to - from
                                entry.value.idleMs += idle
                                entry.value.firstSeenMs = min(entry.value.firstSeenMs ?? from, from)
                            }
                            sums[key]!.testers[timeline.tester] = entry
                        }
                    }
                }
                if let span = spans.last {
                    let t = max(span.start, span.end - beforeLeavingMs)
                    if let window = geometry.window(at: t), let layout = geometry.layout(at: t, width: window.w) {
                        let bars = LabWebPageGeometry.bars(layout.els, window: window)
                        last[visit.id] = layout.els.filter { !$0.fixed && !$0.el.key.isEmpty }
                            .filter { geometry.visible($0, in: layout, window: window, bars: bars, at: t)?.seen == true }
                            .sorted { ($0.rect.y, $0.rect.x, $0.el.key) < ($1.rect.y, $1.rect.x, $1.el.key) }
                            .map(\.el.key)
                    }
                }
            }
        }
        let parts = sums.map { key, sum -> LabWebPart in
            let testers = sum.testers.mapValues { entry -> LabWebPartTester in
                var value = entry.value
                value.meanShare = value.glimpseMs > 0 ? entry.shareMs / Double(value.glimpseMs) : 0
                return value
            }
            let depths = sum.depths.sorted()
            return LabWebPart(page: key.page, el: sum.el, fixed: sum.fixed, depth: depths.isEmpty ? 0 : depths[depths.count / 2], testers: testers)
        }.sorted { ($0.page, $0.depth, $0.el.key) < ($1.page, $1.depth, $1.el.key) }
        return LabWebReach(parts: parts, unknownMs: unknown, lastInView: last)
    }
}
