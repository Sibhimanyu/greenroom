//
//  LabWebJourneyClickRules.swift
//
//  Website tests (docs/specs/lab.md R52): clicks joined across testers by element, never by place on the display. An
//  element that cannot be told apart is left unmatched and counted. Also the form fields: order, time, going back,
//  erasing, left empty. Foundation only; tested in Lab/Tests/LabWebJourneyRulesTests.swift.
//
import Foundation

struct LabWebClick: Equatable {
    var tester: String
    var visit: LabWebVisitID
    var page: Int
    var t: Int
    var el: LabWebElement
    /// Where inside the element, 0 to 1. Nil when the log did not say.
    var at: [Double]?
    var button: String
    /// False: it cannot be clicked.
    var active: Bool?
    /// navigated, changed, focused or nothing. Nil: the page did not say (it may have gone).
    var answer: String?
    var answerMs: Int?
}

struct LabWebElementClicks: Equatable {
    var page: Int
    var el: LabWebElement
    var clicks: [LabWebClick]
    /// Had it in view and never clicked it.
    var seenNotClicked: [String]
    /// From first having it in view to first clicking it, by tester.
    var seenToClickMs: [String: Int]

    var people: [String] { Set(clicks.map(\.tester)).sorted() }
    var onUnclickable: Int { clicks.filter { $0.active == false }.count }
    var unanswered: Int { clicks.filter { $0.answer == "nothing" }.count }
    var answerUnknown: Int { clicks.filter { $0.answer == nil }.count }
}

struct LabWebClicks: Equatable {
    var elements: [LabWebElementClicks]
    /// Clicks whose element could not be matched across testers.
    var unmatched: [LabWebClick]
    var total: Int { elements.reduce(unmatched.count) { $0 + $1.clicks.count } }

    func element(page: Int, key: String) -> LabWebElementClicks? { elements.first { $0.page == page && $0.el.key == key } }
}

struct LabWebFieldUse: Equatable {
    /// 1 for the first field this tester went into on the page.
    var order: Int
    var ms: Int
    /// How often the tester went into it.
    var entries: Int
    var edits: Int
    var erased: Int
    var erasedALot: Bool
    /// As it was last left. Nil when it never said.
    var leftEmpty: Bool?
    /// The last field used before the tester left the page.
    var lastBeforeLeaving: Bool

    var wentBack: Bool { entries > 1 }
}

struct LabWebField: Equatable {
    var page: Int
    var el: LabWebElement
    var testers: [String: LabWebFieldUse]
}

enum LabWebClickRules {
    /// Erased this many, and this share of what was typed.
    static let erasedMany = 5
    static let erasedShare = 0.3

    private struct Key: Hashable { var page: Int; var key: String }

    /// Keys that name more than one thing on a page: two places in one layout, or two tags.
    static func unusable(_ timelines: [LabWebTimeline], pages: LabWebPages) -> [Int: Set<String>] {
        var bad: [Int: Set<String>] = [:]
        var tags: [Key: String] = [:]
        func note(_ page: Int, _ el: LabWebElement) {
            let key = Key(page: page, key: el.key)
            if let tag = tags[key], tag != el.tag.lowercased() { bad[page, default: []].insert(el.key) }
            tags[key] = el.tag.lowercased()
        }
        for timeline in timelines {
            for visit in timeline.visits {
                guard let page = pages.page(of: visit.id) else { continue }
                for layout in visit.layouts {
                    var here: Set<String> = []
                    for box in layout.els ?? [] {
                        if !here.insert(box.el.key).inserted { bad[page, default: []].insert(box.el.key) }
                        note(page, box.el)
                    }
                }
                for click in visit.clicks { if let el = click.el { note(page, el) } }
            }
        }
        return bad
    }

    static func clicks(_ timelines: [LabWebTimeline], pages: LabWebPages, reach: LabWebReach) -> LabWebClicks {
        let bad = unusable(timelines, pages: pages)
        var byElement: [Key: [LabWebClick]] = [:]
        var prints: [Key: LabWebElement] = [:]
        var unmatched: [LabWebClick] = []
        for timeline in timelines {
            for visit in timeline.visits {
                guard let page = pages.page(of: visit.id) else { continue }
                var answers: [Int: LabWebEvent] = [:]
                for a in visit.answers { if let of = a.of { answers[of] = a } }
                for e in visit.clicks {
                    let el = e.el ?? LabWebElement(key: "", tag: "")
                    let click = LabWebClick(tester: timeline.tester, visit: visit.id, page: page, t: e.t, el: el,
                                            at: e.at?.count == 2 && e.button != "key" ? e.at : nil, button: e.button ?? "left", active: e.active,
                                            answer: answers[e.t]?.what, answerMs: answers[e.t]?.ms)
                    if el.key.isEmpty || bad[page]?.contains(el.key) == true {
                        unmatched.append(click)
                    } else {
                        byElement[Key(page: page, key: el.key), default: []].append(click)
                        prints[Key(page: page, key: el.key)] = el
                    }
                }
            }
        }
        // Things that could be clicked and were seen are listed even with no click at all.
        for part in reach.parts where bad[part.page]?.contains(part.el.key) != true && !part.reached.isEmpty {
            let key = Key(page: part.page, key: part.el.key)
            if byElement[key] == nil, isClickable(part.el) { byElement[key] = []; prints[key] = part.el }
        }
        let parts = Dictionary(reach.parts.map { (Key(page: $0.page, key: $0.el.key), $0) }, uniquingKeysWith: { a, _ in a })
        let elements = byElement.map { key, list -> LabWebElementClicks in
            let sorted = list.sorted { ($0.tester, $0.t) < ($1.tester, $1.t) }
            var firstClick: [String: Int] = [:]
            for c in sorted where firstClick[c.tester] == nil { firstClick[c.tester] = c.t }
            var toClick: [String: Int] = [:]
            for (tester, t) in firstClick {
                if let seen = parts[key]?.testers[tester]?.firstSeenMs, seen <= t { toClick[tester] = t - seen }
            }
            let never = (parts[key]?.reached ?? []).filter { firstClick[$0] == nil }
            return LabWebElementClicks(page: key.page, el: prints[key]!, clicks: sorted, seenNotClicked: never, seenToClickMs: toClick)
        }.sorted { ($0.page, -$0.clicks.count, $0.el.key) < ($1.page, -$1.clicks.count, $1.el.key) }
        return LabWebClicks(elements: elements, unmatched: unmatched.sorted { ($0.tester, $0.t) < ($1.tester, $1.t) })
    }

    static func isClickable(_ el: LabWebElement) -> Bool {
        ["a", "button", "input", "select", "textarea", "label", "summary"].contains(el.tag.lowercased())
            || ["button", "link", "checkbox", "radio", "tab", "menuitem"].contains(el.role ?? "")
    }

    static func fields(_ timelines: [LabWebTimeline], pages: LabWebPages) -> [LabWebField] {
        var uses: [Key: [String: LabWebFieldUse]] = [:]
        var prints: [Key: LabWebElement] = [:]
        for timeline in timelines {
            var order: [Int: Int] = [:]
            for visit in timeline.visits {
                guard let page = pages.page(of: visit.id) else { continue }
                var open: (key: Key, t: Int)?
                var lastUsed: Key?
                func use(_ key: Key, _ change: (inout LabWebFieldUse) -> Void) {
                    var value = uses[key]?[timeline.tester] ?? {
                        order[key.page, default: 0] += 1
                        return LabWebFieldUse(order: order[key.page]!, ms: 0, entries: 0, edits: 0, erased: 0,
                                              erasedALot: false, leftEmpty: nil, lastBeforeLeaving: false)
                    }()
                    change(&value)
                    uses[key, default: [:]][timeline.tester] = value
                }
                /// A field whose leaving was never said: it was left when the next thing began or the page went.
                func closeOpen(at t: Int) {
                    guard let o = open else { return }
                    use(o.key) { $0.ms += max(0, t - o.t); $0.leftEmpty = nil }
                    open = nil
                }
                for e in visit.fields {
                    guard let el = e.el, !el.key.isEmpty else { continue }
                    let key = Key(page: page, key: el.key)
                    prints[key] = el
                    lastUsed = key
                    if e.what == "enter" {
                        closeOpen(at: e.t)
                        use(key) { $0.entries += 1 }
                        open = (key, e.t)
                    } else if e.what == "leave" {
                        let entered = open?.key == key ? open?.t : nil
                        if open?.key == key { open = nil }
                        use(key) {
                            if entered == nil { $0.entries += 1 }
                            $0.ms += e.ms ?? entered.map { max(0, e.t - $0) } ?? 0
                            $0.edits += e.edits ?? 0
                            $0.erased += e.erased ?? 0
                            $0.leftEmpty = e.filled.map { !$0 }
                        }
                    }
                }
                closeOpen(at: visit.end)
                if let lastUsed, LabWebJourneyRules.wasLeft(visit, in: timeline) { use(lastUsed) { $0.lastBeforeLeaving = true } }
            }
        }
        return uses.map { key, testers in
            let judged = testers.mapValues { u -> LabWebFieldUse in
                var u = u
                u.erasedALot = u.erased >= erasedMany && Double(u.erased) >= erasedShare * Double(max(u.edits, 1))
                return u
            }
            return LabWebField(page: key.page, el: prints[key]!, testers: judged)
        }.sorted { a, b in
            let x = a.testers.values.map(\.order).min() ?? 0, y = b.testers.values.map(\.order).min() ?? 0
            return (a.page, x, a.el.key) < (b.page, y, b.el.key)
        }
    }
}
