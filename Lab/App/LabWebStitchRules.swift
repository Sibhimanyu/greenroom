//
//  LabWebStitchRules.swift
//
//  Website tests (docs/specs/lab.md R52): what `LabWebStitcher` takes from the screen recording to put a page back
//  together: which stretches the scroll held still, what to leave out of each picture (bars that stay on screen,
//  scrolled inner boxes), what to cover (form fields), how far the log's clock is from the video's, and whether two
//  pictures are the same page moved. Foundation only; tested in Lab/Tests/LabWebStitchRulesTests.swift.
//
import Foundation

/// A stretch during which the page was in front and the log says nothing moved. Times are the log's.
struct LabWebStill {
    var visit: String
    var start: Int
    var end: Int
    /// The window on the page.
    var window: LabWebRect
    /// Where that sits on the display, 0 to 1.
    var screen: LabWebRect
    var pageWidth: Double
    var pageHeight: Double
    /// Fixed parts, in the window: left out of the page, then drawn once.
    var topBar: Double
    var bottomBar: Double
    /// Fixed things that are no bar (a floating button, a notice): never drawn.
    var floating: [LabWebRect]
    /// Inner boxes that are scrolled away from their start, in the window.
    var scrolledBoxes: [LabWebRect]
    /// Form fields to cover, in the window.
    var covers: [LabWebRect]
    /// The tester had typed on this page by now.
    var typed: Bool
}

struct LabWebStitchPlan {
    var stills: [LabWebStill] = []
    /// When the log says the window scrolled, after having been still.
    var onsets: [Int] = []
    /// Every field's place on the page, to cover once more on the finished picture.
    var pageFields: [LabWebRect] = []
    var coveredFields = 0
    /// Fields whose place the log never gave.
    var unplacedFields: [String] = []
    var notes: [String] = []
}

enum LabWebStitchRules {
    /// Still for this long before a scroll, so the scroll's start can be found in the video.
    static let quietMs = 200
    static let offsetReachMs = 250
    /// How far from a change of the log a picture is taken: before the offset is measured, and after.
    static let blindMarginMs = 170
    static let marginMs = 60
    static let coverPadding = 6.0
    static let barPadding = 2.0

    static func isField(_ el: LabWebElement) -> Bool {
        ["input", "textarea", "select"].contains(el.tag.lowercased()) || ["textbox", "searchbox", "combobox"].contains(el.role ?? "")
    }

    /// The window width most of these visits' time was spent at. Pages at other widths are laid out differently.
    static func width(_ visits: [LabWebVisitLog], front: [LabWebSpan]) -> Double? {
        var time: [Int: Int] = [:]
        for visit in visits {
            let spans = front.filter { $0.visit == visit.id.visit }
            for (i, view) in visit.views.enumerated() {
                guard let rect = LabWebRect(view.rect) else { continue }
                let until = i + 1 < visit.views.count ? visit.views[i + 1].t : visit.end
                time[Int(rect.w.rounded()), default: 0] += LabWebReachRules.overlapMs(view.t, until, spans.map { ($0.start, $0.end) })
            }
        }
        return time.max { ($0.value, $0.key) < ($1.value, $1.key) }.map { Double($0.key) }
    }

    static func plan(_ timeline: LabWebTimeline, visits ids: [String]) -> LabWebStitchPlan {
        var plan = LabWebStitchPlan()
        let visits = timeline.visits.filter { ids.contains($0.id.visit) }
        guard let width = width(visits, front: timeline.front) else {
            plan.notes.append("The page was never in front.")
            return plan
        }
        var boxPaths: [String: [String]] = [:]
        for visit in visits {
            for events in visit.boxViews.values {
                if let box = events.first?.box, let path = box.path { boxPaths[box.key] = path }
            }
        }
        var otherWidth = 0
        var noLayout = 0
        var covered: Set<String> = []
        var fields: [LabWebRect] = []
        for visit in visits {
            let geometry = LabWebPageGeometry(visit, boxes: boxPaths)
            // Every place any field was ever said to be: layouts, and clicks on fields.
            var inPage: [LabWebRect] = []
            var inWindow: [LabWebRect] = []
            for layout in geometry.layouts {
                for el in layout.els where isField(el.el) {
                    covered.insert(el.el.key)
                    if el.fixed { inWindow.append(el.rect) }
                    else if let key = el.box {
                        if let outer = layout.boxes[key] { inPage.append(el.rect.offset(outer.x, outer.y)) }
                    } else { inPage.append(el.rect) }
                }
            }
            for click in visit.clicks where click.el.map(isField) == true {
                if let rect = LabWebRect(click.rect) { inPage.append(rect); covered.insert(click.el!.key) }
            }
            // From the first use of a field whose place is unknown, what it holds could be on screen.
            var unplacedFrom = Int.max
            for e in visit.fields {
                guard let el = e.el, !covered.contains(el.key) else { continue }
                unplacedFrom = min(unplacedFrom, e.t - (e.what == "leave" ? (e.ms ?? 0) : 0))
                if !plan.unplacedFields.contains(el.key) { plan.unplacedFields.append(el.key) }
            }
            let typedFrom = visit.fields.map { $0.t - ($0.what == "leave" ? ($0.ms ?? 0) : 0) }.min() ?? Int.max
            fields += inPage

            var changes = visit.views.map(\.t) + visit.boxViews.values.flatMap { $0.map(\.t) }
            changes.sort()
            for span in timeline.front(of: visit.id.visit) {
                var cuts = [span.start]
                cuts += changes.filter { $0 > span.start && $0 < span.end }
                cuts.append(span.end)
                for (from, to) in zip(cuts, cuts.dropFirst()) where to > from && from < unplacedFrom {
                    guard let view = visit.views.last(where: { $0.t <= from }), let window = LabWebRect(view.rect),
                          let screen = LabWebRect(view.screen), let page = view.page, page.count == 2 else { continue }
                    if abs(window.w - width) > LabWebPageGeometry.widthTolerance { otherWidth += 1; continue }
                    // A layout that came while nothing moved describes the end of the stretch.
                    let end = min(to, unplacedFrom)
                    guard let layout = geometry.layout(at: end - 1, width: window.w) else { noLayout += 1; continue }
                    let bars = LabWebPageGeometry.bars(layout.els, window: window)
                    let floating = layout.els.filter(\.fixed).map(\.rect).filter { r in
                        !(bars.top > 0 && r.maxY <= bars.top + 1) && !(bars.bottom > 0 && r.y >= window.h - bars.bottom - 1)
                    }
                    let boxes = layout.boxes.compactMap { key, outer -> LabWebRect? in
                        guard let scroll = geometry.box(key, at: from), abs(scroll.x) + abs(scroll.y) > 0.5 else { return nil }
                        return outer.offset(-window.x, -window.y)
                    }
                    let covers = inPage.map { $0.offset(-window.x, -window.y) } + inWindow
                    plan.stills.append(LabWebStill(
                        visit: visit.id.visit, start: from, end: end, window: window, screen: screen, pageWidth: page[0],
                        pageHeight: page[1], topBar: bars.top > 0 ? bars.top + barPadding : 0,
                        bottomBar: bars.bottom > 0 ? bars.bottom + barPadding : 0, floating: floating, scrolledBoxes: boxes,
                        covers: covers.map {
                            LabWebRect(x: $0.x - coverPadding, y: $0.y - coverPadding, w: $0.w + 2 * coverPadding,
                                       h: $0.h + 2 * coverPadding)
                        },
                        typed: from >= typedFrom))
                }
            }
            var last: (t: Int, y: Double)?
            for view in visit.views {
                guard let rect = LabWebRect(view.rect) else { continue }
                if let l = last, abs(rect.y - l.y) > 2, view.t - l.t >= quietMs, view.on != false { plan.onsets.append(view.t) }
                last = (view.t, rect.y)
            }
        }
        plan.stills.sort { $0.start < $1.start }
        plan.onsets.sort()
        plan.pageFields = fields
        plan.coveredFields = covered.count
        if otherWidth > 0 { plan.notes.append("Time at another window width was left out: the page is laid out differently there.") }
        if noLayout > 0 { plan.notes.append("Time with no layout was left out: form fields could not be found.") }
        if !plan.unplacedFields.isEmpty {
            plan.notes.append("A field's place was never logged: nothing after it was first used is in the picture.")
        }
        return plan
    }

    // MARK: The clock

    /// How far the video is behind the log (video time = log time + this). Nil when no scroll was found in both.
    static func offset(logged: [Int], seen: [Int], frameMs: Double) -> (ms: Int, matches: Int)? {
        var differences: [Int] = []
        for t in logged {
            if let nearest = seen.min(by: { abs($0 - t) < abs($1 - t) }), abs(nearest - t) <= offsetReachMs {
                differences.append(nearest - t)
            }
        }
        guard !differences.isEmpty else { return nil }
        differences.sort()
        let middle = differences[differences.count / 2]
        let close = differences.filter { abs($0 - middle) <= 50 }
        // A change shows in the first picture after it: half a picture late, on average.
        let mean = Double(close.reduce(0, +)) / Double(close.count) - frameMs / 2
        return (Int(mean.rounded()), close.count)
    }

    // MARK: The same page, moved

    static let segments = 16

    /// A picture as one brightness for each of `segments` stretches of each row; -1 where anything is covered or left out.
    struct Rows {
        var count: Int
        var values: [Int16]

        init(count: Int) {
            self.count = count
            values = [Int16](repeating: -1, count: count * LabWebStitchRules.segments)
        }
    }

    /// Mean difference between `picture` put at row `at` and what is there in `page`, and how many segments were compared.
    static func difference(_ picture: Rows, on page: Rows, at: Int, step: Int = 1) -> (error: Double, compared: Int) {
        var sum = 0, n = 0
        picture.values.withUnsafeBufferPointer { a in
            page.values.withUnsafeBufferPointer { b in
                var row = max(0, -at)
                let end = min(picture.count, page.count - at)
                while row < end {
                    let i = row * segments, j = (row + at) * segments
                    for s in 0..<segments where a[i + s] >= 0 && b[j + s] >= 0 {
                        sum += abs(Int(a[i + s]) - Int(b[j + s]))
                        n += 1
                    }
                    row += step
                }
            }
        }
        return (n == 0 ? .infinity : Double(sum) / Double(n), n)
    }

    static let sameError = 3.0

    /// Of the rows that have something to tell them by, the share that are the same in both. High when a page changed in
    /// one place but is where it was thought to be. Nil with nothing to go by.
    static func samePlaceShare(_ picture: Rows, on page: Rows, at: Int) -> Double? {
        var same = 0, total = 0
        for row in max(0, -at)..<max(max(0, -at), min(picture.count, page.count - at)) {
            var low = Int16.max, high = Int16.min, error = 0, n = 0
            for s in 0..<segments {
                let a = picture.values[row * segments + s], b = page.values[(row + at) * segments + s]
                guard a >= 0, b >= 0 else { continue }
                low = min(low, a)
                high = max(high, a)
                error += abs(Int(a) - Int(b))
                n += 1
            }
            guard n > 0, Int(high) - Int(low) > 8 else { continue }
            total += 1
            if Double(error) / Double(n) <= sameError { same += 1 }
        }
        return total < 10 ? nil : Double(same) / Double(total)
    }

    enum Fit: Equatable {
        /// It belongs where the log put it.
        case agrees
        /// The same picture, this many rows from where the log put it.
        case moved(Int)
        /// Neither: the page showed something else there.
        case differs
        /// Too little in common to tell.
        case unknown
    }

    /// Whether `picture`, put at row `at` of `page`, is the page as it was, or moved up or down by at most `reach` rows.
    static func fit(_ picture: Rows, on page: Rows, at: Int, reach: Int) -> Fit {
        let least = max(40, picture.count / 8) * segments / 2
        let here = difference(picture, on: page, at: at)
        if here.compared >= least, here.error <= sameError { return .agrees }
        var best = (error: Double.infinity, shift: 0)
        for shift in -reach...reach where shift != 0 {
            let coarse = difference(picture, on: page, at: at + shift, step: 7)
            if coarse.compared >= least / 7, coarse.error < best.error { best = (coarse.error, shift) }
        }
        if best.error.isFinite {
            for shift in (best.shift - 3)...(best.shift + 3) {
                let fine = difference(picture, on: page, at: at + shift)
                if fine.compared >= least, fine.error < best.error || shift == best.shift { best = (fine.error, shift) }
            }
        }
        let exact = difference(picture, on: page, at: at + best.shift)
        if best.shift != 0, exact.compared >= least, exact.error <= sameError, exact.error * 3 < here.error {
            return .moved(best.shift)
        }
        return here.compared >= least ? .differs : .unknown
    }
}
