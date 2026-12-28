//
//  LabWebSynth.swift
//
//  Made-up website tests with known truth: a small shop with responsive layouts, a fixed header, an inner scrolling
//  box and a form, visited by testers with different windows who scroll, pause, switch apps and leave. The truth is
//  worked out here from the simulated state (by sampling points of each element), apart from the code under test.
//
import Foundation
import XCTest

struct LabWebRandom: RandomNumberGenerator {
    var state: UInt64
    init(_ seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 &+ 1 }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func int(_ range: ClosedRange<Int>) -> Int { Int.random(in: range, using: &self) }
    mutating func chance(_ p: Double) -> Bool { Double.random(in: 0..<1, using: &self) < p }
    mutating func pick<T>(_ list: [T]) -> T { list[int(0...list.count - 1)] }
}

/// One element as the synthetic site lays it out.
struct LabWebSynthElement {
    var key: String
    var tag: String
    var name: String
    var href: String = ""
    var path: [String]
    /// On the page; fixed: in the window; in the box: in the box's content.
    var rect: LabWebRect
    var fixed = false
    var inBox = false

    var print: LabWebElement {
        LabWebElement(key: key, tag: tag.uppercased(), role: nil, name: name, ctx: "", id: "", href: href, path: path, frame: nil)
    }
}

enum LabWebSynthSite {
    static let host = "https://shop.example"
    static let pages = ["home", "p1", "p2", "cart"]
    static let header = 60.0
    static let boxKey = "home.box"
    static let boxPath = ["MAIN1", "DIV9"]

    static func url(_ page: String, _ random: inout LabWebRandom) -> String {
        let utm = random.chance(0.4) ? "?utm_source=a\(random.int(1...9))&gclid=\(random.int(1000...9999))" : ""
        switch page {
        case "p1": return host + "/product/1" + utm
        case "p2": return host + "/product/2" + utm
        case "cart": return host + "/cart" + utm
        default: return host + "/" + utm
        }
    }

    static func title(_ page: String) -> String {
        ["home": "Shop", "p1": "Blue kettle", "p2": "Red toaster", "cart": "Your cart"][page]!
    }

    static func layout(_ page: String, width: Double) -> (els: [LabWebSynthElement], height: Double, box: LabWebRect?) {
        var els: [LabWebSynthElement] = []
        let columns = width >= 1000 ? 3 : width >= 700 ? 2 : 1
        let column = (width - 40) / Double(columns)
        func add(_ key: String, _ tag: String, _ name: String, _ rect: LabWebRect, href: String = "", path: [String]? = nil,
                 fixed: Bool = false, inBox: Bool = false) {
            els.append(LabWebSynthElement(key: page + "." + key, tag: tag, name: name, href: href,
                                          path: path ?? ["MAIN1", key.uppercased() + "1"], rect: rect, fixed: fixed, inBox: inBox))
        }
        // The same header on every page.
        add("logo", "a", "Shop logo", LabWebRect(x: 10, y: 10, w: 120, h: 40), href: "/", fixed: true)
        add("nav", "a", "All things in the cart", LabWebRect(x: width - width * 0.55, y: 10, w: width * 0.52, h: 40),
            href: "/cart", fixed: true)
        var y = header + 20
        add("h1", "h1", title(page), LabWebRect(x: 20, y: y, w: width - 40, h: 50))
        y += 80
        var box: LabWebRect?
        switch page {
        case "home":
            for i in 0..<12 {
                let at = LabWebRect(x: 20 + Double(i % columns) * column, y: y + Double(i / columns) * 260, w: column - 20, h: 220)
                add("card\(i)", "a", "Thing number \(i)", at, href: "/product/\(1 + i % 2)")
            }
            y += Double((11 / columns) + 1) * 260
            add("h2news", "h2", "News", LabWebRect(x: 20, y: y, w: width - 40, h: 40))
            y += 60
            box = LabWebRect(x: 20, y: y, w: width - 40, h: 200)
            add("box", "section", "News list", box!, path: boxPath)
            for i in 0..<8 {
                add("news\(i)", "a", "News item \(i)", LabWebRect(x: 10, y: 10 + Double(i) * 80, w: width - 60, h: 60),
                    href: "/news/\(i)", path: boxPath + ["A\(i + 1)"], inBox: true)
            }
            y += 240
        case "p1", "p2":
            add("photo", "section", "Photo of the \(title(page))", LabWebRect(x: 20, y: y, w: width - 40, h: 400))
            y += 420
            add("buy", "button", "Add the \(title(page)) to cart", LabWebRect(x: 20, y: y, w: 220, h: 50))
            y += 90
            for i in 0..<5 {
                add("part\(i)", "h2", "\(title(page)) detail \(i)", LabWebRect(x: 20, y: y, w: width - 40, h: 40))
                y += columns == 1 ? 420 : 300
            }
            add("more", "a", "Makers site", LabWebRect(x: 20, y: y, w: 200, h: 30), href: "https://maker.example/about")
            y += 60
        default:
            for (i, label) in ["Name", "Email", "Street", "City", "Note"].enumerated() {
                add("f\(i)", "input", label, LabWebRect(x: 20, y: y, w: min(360, width - 40), h: 40))
                y += 160
            }
            add("pay", "button", "Pay now", LabWebRect(x: 20, y: y, w: 200, h: 50))
            y += 90
            add("terms", "a", "Terms of sale", LabWebRect(x: 20, y: y + 500, w: 200, h: 30), href: "/terms")
            y += 560
        }
        add("foot", "a", "Contact us", LabWebRect(x: 20, y: y + 40, w: 160, h: 30), href: "/contact")
        return (els, y + 120, box)
    }
}

struct LabWebTruth {
    struct Part: Hashable { var page: String; var key: String; var tester: String }
    struct Exit: Hashable { var tester: String; var visit: String; var kind: LabWebExitKind }
    struct Field { var order: Int; var erased: Int; var edits: Int; var empty: Bool; var entries: Int }

    static func erasedALot(_ f: Field) -> Bool { f.erased >= 5 && Double(f.erased) >= 0.3 * Double(f.edits) }
    var dwell: [Part: Int] = [:]
    var share: [Part: (sum: Double, ms: Int)] = [:]
    var shown: Set<Part> = []
    var clicks: [String: Int] = [:]
    var exits: Set<Exit> = []
    var pageOfVisit: [LabWebVisitID: String] = [:]
    var fields: [Part: Field] = [:]
}

struct LabWebNoise {
    var drop = 0.0
    var jitterMs = 0
    var lateLayoutMs = 0...0
    var activitySkewMs = 0

    static let none = LabWebNoise()
    static let real = LabWebNoise(drop: 0.02, jitterMs: 15, lateLayoutMs: 0...900, activitySkewMs: 40)
}

/// One tester going through the shop.
struct LabWebSynthTester {
    var tester: String
    var noise: LabWebNoise
    var random: LabWebRandom
    var width: Double
    var height: Double
    private(set) var events: [LabWebEvent] = []
    private(set) var activity: [LabActivityEvent] = []
    var t = 1_000
    var visitNumber = 0
    var visit = ""
    var page = ""
    var tab = "t1"
    var scroll = 0.0
    var boxScroll = 0.0
    var front = true
    var history: [String] = []
    var fieldOrder: [String: Int] = [:]
    /// The layout is logged when the page has settled, saying where things are then.
    private var layoutDue: Int?

    var layout: (els: [LabWebSynthElement], height: Double, box: LabWebRect?) { LabWebSynthSite.layout(page, width: width) }

    private mutating func emit(_ kind: String, keep: Bool = false, at: Int? = nil, _ fill: (inout LabWebEvent) -> Void) {
        if !keep, random.chance(noise.drop) { return }
        var e = LabWebEvent(t: (at ?? t) + random.int(0...max(0, noise.jitterMs)), visit: visit, tab: tab, kind: kind)
        fill(&e)
        events.append(e)
    }

    private var screen: [Double] { [0.02, 0.1, 0.9, 0.85] }

    mutating func view() {
        let height = layout.height, y = scroll, w = width, h = self.height, on = front, screen = self.screen
        emit("view") { $0.rect = [0, y, w, h]; $0.page = [w, height]; $0.screen = screen; $0.on = on }
    }

    private func visibility(_ el: LabWebSynthElement, box: LabWebRect?) -> (share: Double, seen: Bool) {
        var inside = 0
        let n = 40
        var rows = Set<Int>()
        for i in 0..<n {
            for j in 0..<n {
                let px = el.rect.x + el.rect.w * (Double(i) + 0.5) / Double(n)
                let py = el.rect.y + el.rect.h * (Double(j) + 0.5) / Double(n)
                var x = px, y = py
                if el.inBox {
                    let by = py - boxScroll
                    if by < 0 || by > box!.h || px < 0 || px > box!.w { continue }
                    x = box!.x + px
                    y = box!.y + by - scroll
                } else if !el.fixed {
                    y = py - scroll
                }
                if x < 0 || x > width || y < 0 || y > height { continue }
                // The header covers the top of the window.
                if !el.fixed, y < 50 { continue }
                inside += 1
                rows.insert(j)
            }
        }
        let share = Double(inside) / Double(n * n)
        let shownHeight = el.rect.h * Double(rows.count) / Double(n)
        return (share, share >= 0.5 || shownHeight >= (height - 50) * 0.5)
    }

    /// Lets time pass in the present state, counting what is truly in view.
    mutating func wait(_ ms: Int, truth: inout LabWebTruth) {
        logLayout(before: t + ms)
        if front {
            let l = layout
            for el in l.els {
                let part = LabWebTruth.Part(page: page, key: el.key, tester: tester)
                let v = visibility(el, box: l.box)
                guard v.share > 0 else { continue }
                var s = truth.share[part] ?? (0, 0)
                s.sum += v.share * Double(ms)
                s.ms += ms
                truth.share[part] = s
                if v.seen { truth.dwell[part, default: 0] += ms }
            }
        }
        t += ms
    }

    mutating func arrive(_ to: String, via: String, from: String?, truth: inout LabWebTruth) {
        visitNumber += 1
        front = true
        visit = "v\(visitNumber)"
        page = to
        scroll = 0
        boxScroll = 0
        truth.pageOfVisit[LabWebVisitID(tester: tester, visit: visit)] = to
        let l = layout
        for el in l.els { truth.shown.insert(.init(page: to, key: el.key, tester: tester)) }
        let url = LabWebSynthSite.url(to, &random), title = LabWebSynthSite.title(to), w = width
        emit("visit.start", keep: true) { $0.url = url; $0.title = title; $0.via = via; $0.from = from; $0.page = [w, l.height] }
        view()
        layoutDue = t + random.int(noise.lateLayoutMs)
        logLayout(before: t + 1)
    }

    /// The window is made wider or narrower; the page lays itself out again.
    mutating func resize(to width: Double, truth: inout LabWebTruth) {
        logLayout(before: t + 1)
        self.width = width
        scroll = min(scroll, max(0, layout.height - height))
        boxScroll = 0
        for el in layout.els { truth.shown.insert(.init(page: page, key: el.key, tester: tester)) }
        view()
        layoutDue = t + random.int(noise.lateLayoutMs)
        logLayout(before: t + 1)
    }

    /// A link opened in a new tab, looked at, and closed again.
    mutating func peek(_ to: String, truth: inout LabWebTruth) {
        logLayout(before: t + 1)
        layoutDue = nil
        let old = (visit: visit, page: page, tab: tab, scroll: scroll, box: boxScroll)
        truth.exits.insert(.init(tester: tester, visit: visit, kind: .newTab))
        front = false
        view()
        tab = "t\(visitNumber + 1)"
        arrive(to, via: "new_tab", from: old.visit, truth: &truth)
        wait(random.int(900...3_000), truth: &truth)
        truth.exits.insert(.init(tester: tester, visit: visit, kind: .closed))
        end("closed_tab")
        layoutDue = nil
        (visit, page, tab, scroll, boxScroll) = (old.visit, old.page, old.tab, old.scroll, old.box)
        front = true
        view()
    }

    private mutating func logLayout(before end: Int) {
        guard let due = layoutDue, due < end else { return }
        layoutDue = nil
        let l = layout
        let els = l.els.map { el -> LabWebBox in
            var r = el.rect
            if el.inBox { r = r.offset(l.box!.x, l.box!.y - boxScroll) }
            if el.fixed { r = r.offset(0, scroll) }
            return LabWebBox(el: el.print, rect: [r.x, r.y, r.w, r.h], fixed: el.fixed)
        }
        emit("layout", keep: true, at: due) { $0.els = els }
    }

    mutating func scrollTo(_ y: Double, smooth: Bool, truth: inout LabWebTruth) {
        let target = max(0, min(layout.height - height, y)).rounded()
        if smooth {
            let from = scroll, steps = random.int(5...15)
            for i in 1...steps {
                scroll = (from + (target - from) * Double(i) / Double(steps)).rounded()
                view()
                wait(50, truth: &truth)
            }
        } else {
            scroll = target
            view()
        }
    }

    mutating func scrollBox(_ y: Double) {
        guard let box = layout.box else { return }
        boxScroll = y
        let l = layout
        let el = l.els.first { $0.key == page + ".box" }!.print
        let key = LabWebElement(key: LabWebSynthSite.boxKey, tag: "SECTION", path: LabWebSynthSite.boxPath)
        _ = key
        emit("view") { $0.rect = [0, y, box.w, box.h]; $0.box = el; $0.on = true }
    }

    mutating func goAway(_ ms: Int, comeBack: Bool, truth: inout LabWebTruth) {
        front = false
        view()
        let skew = random.int(-noise.activitySkewMs...noise.activitySkewMs)
        activity.append(LabActivityEvent(t: t + skew, kind: "app", app: "Slack", id: "com.tinyspeck.slackmacgap"))
        truth.exits.insert(.init(tester: tester, visit: visit, kind: .away))
        t += ms
        if comeBack {
            front = true
            activity.append(LabActivityEvent(t: t + skew, kind: "app", app: "Google Chrome", id: "com.google.Chrome"))
            view()
        }
    }

    /// A place in the window where the element can be clicked now.
    func clickable() -> [LabWebSynthElement] {
        let l = layout
        return l.els.filter { ["a", "button", "section", "h1", "h2"].contains($0.tag) && !$0.inBox && visibility($0, box: l.box).share > 0.9 }
    }

    mutating func click(_ el: LabWebSynthElement, truth: inout LabWebTruth) {
        let at = [0.1 + Double(random.int(0...80)) / 100, 0.5]
        let active = el.tag == "a" || el.tag == "button" || el.tag == "input"
        let when = t, print = el.print
        truth.clicks[el.key, default: 0] += 1
        let r = el.rect
        emit("click", keep: true) {
            $0.el = print; $0.at = at; $0.button = "left"; $0.n = 1; $0.active = active
            $0.xy = [r.x + r.w * at[0], r.y + r.h * at[1]]; $0.rect = [r.x, r.y, r.w, r.h]
        }
        let what = active ? "changed" : "nothing"
        emit("answer", at: t + 40) { $0.of = when; $0.what = what; $0.ms = 40 }
        wait(100, truth: &truth)
    }

    mutating func fill(_ index: Int, truth: inout LabWebTruth) {
        let el = layout.els.first { $0.key == "cart.f\(index)" }!
        scrollTo(el.rect.y - height / 2, smooth: false, truth: &truth)
        wait(600, truth: &truth)
        click(el, truth: &truth)
        let print = el.print
        emit("field") { $0.el = print; $0.what = "enter" }
        let part = LabWebTruth.Part(page: page, key: el.key, tester: tester)
        let ms = random.int(800...5_000)
        let edits = random.int(8...30)
        let erased = random.chance(0.25) ? edits / 2 + 3 : random.int(0...2)
        let filled = !random.chance(0.2)
        wait(ms, truth: &truth)
        emit("field") { $0.el = print; $0.what = "leave"; $0.ms = ms; $0.edits = edits; $0.erased = erased; $0.filled = filled }
        let order = fieldOrder.count + 1
        if fieldOrder[el.key] == nil { fieldOrder[el.key] = order }
        var field = truth.fields[part] ?? .init(order: fieldOrder[el.key]!, erased: 0, edits: 0, empty: false, entries: 0)
        field.entries += 1
        field.empty = !filled
        field.erased += erased
        field.edits += edits
        truth.fields[part] = field
    }

    mutating func end(_ how: String, to: String? = nil) {
        emit("visit.end") { $0.how = how; $0.to = to }
        front = false
    }

    /// A whole session.
    mutating func run(truth: inout LabWebTruth) {
        activity.append(LabActivityEvent(t: 900, kind: "app", app: "Google Chrome", id: "com.google.Chrome"))
        arrive("home", via: "open", from: nil, truth: &truth)
        var steps = 0
        let pagesToSee = random.int(2...6)
        while true {
            wait(random.int(300...2_500), truth: &truth)
            for _ in 0..<random.int(1...6) {
                scrollTo(Double(random.int(0...Int(max(1, layout.height - height)))), smooth: random.chance(0.4), truth: &truth)
                wait(random.int(100...3_000), truth: &truth)
                if page == "home", random.chance(0.3), let box = layout.box, box.y - scroll < height - 100, box.y - scroll > 0 {
                    scrollBox(Double(random.int(1...4) * 100))
                    wait(random.int(400...2_000), truth: &truth)
                }
                if random.chance(0.15) { goAway(random.int(800...4_000), comeBack: true, truth: &truth); wait(500, truth: &truth) }
                if random.chance(0.3), let el = clickable().filter({ $0.tag != "a" }).randomElement(using: &random) {
                    click(el, truth: &truth)
                }
            }
            if page == "cart" {
                for i in 0..<random.int(1...5) { fill(i, truth: &truth) }
                if random.chance(0.4) { fill(0, truth: &truth) }
            }
            steps += 1
            if steps >= pagesToSee { break }
            let here = visit
            // Leave this page.
            switch random.int(0...6) {
            case 4:
                truth.exits.insert(.init(tester: tester, visit: visit, kind: .reload))
                end("reload")
                wait(20, truth: &truth)
                arrive(page, via: "reload", from: here, truth: &truth)
            case 5:
                let next = random.pick(LabWebSynthSite.pages.filter { $0 != page })
                truth.exits.insert(.init(tester: tester, visit: visit, kind: .typedInSite))
                let target = LabWebSynthSite.url(next, &random)
                end("typed", to: target)
                wait(20, truth: &truth)
                arrive(next, via: "typed", from: here, truth: &truth)
            case 6:
                peek(random.pick(LabWebSynthSite.pages.filter { $0 != page }), truth: &truth)
                wait(600, truth: &truth)
                if random.chance(0.5) { resize(to: random.pick([420, 800, 900, 1280]), truth: &truth); wait(900, truth: &truth) }
                steps -= 1
            case 0 where !history.isEmpty:
                let back = history.removeLast()
                truth.exits.insert(.init(tester: tester, visit: visit, kind: .back))
                end("back")
                wait(20, truth: &truth)
                arrive(back, via: "back", from: here, truth: &truth)
            default:
                let next = random.pick(LabWebSynthSite.pages.filter { $0 != page })
                truth.exits.insert(.init(tester: tester, visit: visit, kind: .linkInSite))
                history.append(page)
                let target = LabWebSynthSite.url(next, &random)
                end("link", to: target)
                wait(20, truth: &truth)
                arrive(next, via: "link", from: here, truth: &truth)
            }
        }
        wait(random.int(300...2_000), truth: &truth)
        switch random.int(0...3) {
        case 0:
            truth.exits.insert(.init(tester: tester, visit: visit, kind: .closed))
            end("closed_tab")
            wait(5_000, truth: &truth) // the recording runs on
        case 1:
            truth.exits.insert(.init(tester: tester, visit: visit, kind: .linkOtherSite))
            end("link", to: "https://maker.example/about")
            wait(20, truth: &truth)
        case 2:
            if random.chance(0.5) { goAway(3_000, comeBack: false, truth: &truth); break }
            truth.exits.insert(.init(tester: tester, visit: visit, kind: .crashed))
            end("crashed")
            wait(2_000, truth: &truth)
        default:
            truth.exits.insert(.init(tester: tester, visit: visit, kind: .ended))
            end("ended")
        }
    }

    var take: LabWebTake {
        LabWebTake(tester: tester, web: LabWebFile(url: LabWebSynthSite.host + "/", events: events),
                   activity: LabActivityFile(events: activity), endMs: t)
    }

    static func study(seed: UInt64, testers: Int, noise: LabWebNoise) -> (takes: [LabWebTake], truth: LabWebTruth) {
        var random = LabWebRandom(seed)
        var truth = LabWebTruth()
        var takes: [LabWebTake] = []
        for i in 0..<testers {
            var tester = LabWebSynthTester(tester: "T\(i)", noise: noise, random: LabWebRandom(random.next()),
                                           width: random.pick([390, 420, 800, 900, 1280, 1440]),
                                           height: Double(random.int(600...900)))
            tester.run(truth: &truth)
            takes.append(tester.take)
        }
        return (takes, truth)
    }
}

/// How far an analysis is from the truth, summed over studies.
struct LabWebScore: CustomStringConvertible {
    var parts = 0, dwellError = 0.0, dwellTruth = 0.0, shareError = 0.0, shares = 0
    var reachedRight = 0, reachedWrong = 0, reachedMissed = 0
    var exitsTruth = 0, exitsRight = 0, exitsExtra = 0
    var exitByKind: [LabWebExitKind: (truth: Int, right: Int, extra: Int)] = [:]
    var clicksTruth = 0, clicksFound = 0, elementsRight = 0, elements = 0, unmatched = 0
    var pairs = 0, pairsRight = 0
    var fields = 0, fieldsRight = 0
    var unknownMs = 0

    mutating func add(_ takes: [LabWebTake], _ truth: LabWebTruth) {
        let report = LabWebAnalysis.analyze(takes)
        var pageName: [Int: String] = [:]
        for d in report.pages.decisions { pageName[d.page] = truth.pageOfVisit[d.visit] }
        let visits = report.pages.decisions.map(\.visit)
        for (i, a) in visits.enumerated() {
            for b in visits.dropFirst(i + 1) {
                pairs += 1
                if (report.pages.page(of: a) == report.pages.page(of: b)) == (truth.pageOfVisit[a] == truth.pageOfVisit[b]) {
                    pairsRight += 1
                }
            }
        }
        var found: [LabWebTruth.Part: LabWebPartTester] = [:]
        for part in report.reach.parts {
            for (tester, value) in part.testers {
                found[.init(page: pageName[part.page] ?? "?", key: part.el.key, tester: tester)] = value
            }
        }
        for part in truth.shown {
            let want = truth.dwell[part] ?? 0, got = found[part]?.dwellMs ?? 0
            parts += 1
            dwellError += Double(abs(want - got))
            dwellTruth += Double(want)
            switch (want >= LabWebReachRules.reachMs, got >= LabWebReachRules.reachMs) {
            case (true, true): reachedRight += 1
            case (false, true): reachedWrong += 1
            case (true, false): reachedMissed += 1
            default: break
            }
            if let s = truth.share[part], s.ms > 0, let f = found[part], f.glimpseMs > 0 {
                shareError += abs(s.sum / Double(s.ms) - f.meanShare)
                shares += 1
            }
        }
        unknownMs += report.reach.unknownMs.values.reduce(0, +)
        let got = Set(report.exits.map { LabWebTruth.Exit(tester: $0.tester, visit: $0.visit.visit, kind: $0.kind) })
        exitsTruth += truth.exits.count
        exitsRight += got.intersection(truth.exits).count
        exitsExtra += got.subtracting(truth.exits).count
        for e in truth.exits {
            exitByKind[e.kind, default: (0, 0, 0)].truth += 1
            if got.contains(e) { exitByKind[e.kind, default: (0, 0, 0)].right += 1 }
        }
        for e in got.subtracting(truth.exits) { exitByKind[e.kind, default: (0, 0, 0)].extra += 1 }
        var counts: [String: Int] = [:]
        for el in report.clicks.elements { counts[el.el.key, default: 0] += el.clicks.count }
        for (key, n) in truth.clicks {
            elements += 1
            clicksTruth += n
            clicksFound += counts[key] ?? 0
            if counts[key] == n { elementsRight += 1 }
        }
        unmatched += report.clicks.unmatched.count
        for (part, want) in truth.fields {
            fields += 1
            let use = report.fields.first { pageName[$0.page] == part.page && $0.el.key == part.key }?.testers[part.tester]
            if let use, use.order == want.order, use.entries == want.entries, use.erasedALot == LabWebTruth.erasedALot(want),
               use.leftEmpty == want.empty { fieldsRight += 1 }
        }
    }

    var description: String {
        func pct(_ a: Int, _ b: Int) -> String { b == 0 ? "-" : String(format: "%.2f%%", 100 * Double(a) / Double(b)) }
        var lines = [
            "pages: visit pairs grouped right \(pct(pairsRight, pairs)) of \(pairs)",
            "dwell: mean abs error \(String(format: "%.0f", dwellError / Double(max(1, parts)))) ms per part and tester; total error \(String(format: "%.2f%%", 100 * dwellError / max(1, dwellTruth))) of true dwell (\(parts) part-testers)",
            "reached: precision \(pct(reachedRight, reachedRight + reachedWrong)), recall \(pct(reachedRight, reachedRight + reachedMissed)) (\(reachedRight + reachedMissed) truly reached)",
            "visible share: mean abs error \(String(format: "%.3f", shareError / Double(max(1, shares))))",
            "unknown time: \(unknownMs) ms",
            "exits: recall \(pct(exitsRight, exitsTruth)), extra \(exitsExtra) (of \(exitsTruth) true)",
        ]
        for (kind, v) in exitByKind.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            lines.append("  \(kind.rawValue): \(v.right)/\(v.truth) right, \(v.extra) extra")
        }
        lines.append("clicks: \(clicksFound)/\(clicksTruth) found, \(pct(elementsRight, elements)) element totals exact, \(unmatched) unmatched")
        lines.append("fields: \(pct(fieldsRight, fields)) of \(fields) field-testers fully right (order, entries, erased, empty)")
        return lines.joined(separator: "\n")
    }
}
