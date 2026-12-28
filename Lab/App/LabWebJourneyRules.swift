//
//  LabWebJourneyRules.swift
//
//  Website tests (docs/specs/lab.md R52): each tester's path, every time a page was left and how, what came just
//  before, and who reached a goal page. A recording that ends is never a tester leaving. Counts are people.
//  `LabWebAnalysis.analyze` is the way in. Foundation only; tested in Lab/Tests/LabWebJourneyRulesTests.swift.
//
import Foundation

enum LabWebExitKind: String, CaseIterable {
    case back, forward, reload
    /// A link (or a route change) to the same site, to another site, or to somewhere the log did not say.
    case linkInSite, linkOtherSite, linkUnknown
    case typedInSite, typedOtherSite
    /// A link opened in a new tab: the page stayed open behind.
    case newTab
    /// Another app, tab or window came to the front.
    case away
    case closed
    /// Not the tester's doing.
    case crashed, ended
    /// The page was replaced but the log did not say how.
    case unknown

    var isTesterLeaving: Bool { self != .crashed && self != .ended && self != .reload }
}

struct LabWebBefore: Equatable {
    /// The last clicks on the page, oldest first.
    var clicks: [LabWebElement]
    /// Since the tester last did anything on it.
    var pauseMs: Int
    var pageError: String?
    var slowMs: Int?
    var field: LabWebElement?
    /// Parts in view, top to bottom (keys).
    var inView: [String]
}

struct LabWebExit: Equatable {
    var tester: String
    var visit: LabWebVisitID
    var page: Int
    var t: Int
    var kind: LabWebExitKind
    var toPage: Int?
    var toHost: String?
    /// For `away`: the other app, when the activity log had it.
    var app: String?
    /// For `away` and `newTab`.
    var cameBack: Bool?
    var awayMs: Int?
    var before: LabWebBefore
}

struct LabWebStep: Equatable {
    var page: Int
    var visit: LabWebVisitID
    var start: Int
    var end: Int
    /// Time it was in front.
    var frontMs: Int
    var via: String?
}

struct LabWebPath: Equatable {
    var tester: String
    var steps: [LabWebStep]
}

struct LabWebExitCount: Equatable {
    var page: Int
    var kind: LabWebExitKind
    var people: [String]
    /// Testers who were on the page at all.
    var of: Int
    var words: String { "\(people.count) of \(of)" }
}

struct LabWebGoal: Equatable {
    var pages: [Int]
    /// Time from the tester's first page to the goal.
    var reached: [String: Int]
    /// The last page of those who did not get there.
    var stoppedAt: [String: Int]
    var testers: Int
    var words: String { "\(reached.count) of \(testers)" }
}

struct LabWebReport {
    var pages: LabWebPages
    var reach: LabWebReach
    var clicks: LabWebClicks
    var fields: [LabWebField]
    var paths: [LabWebPath]
    var exits: [LabWebExit]
    var exitCounts: [LabWebExitCount]
    var goal: LabWebGoal?
}

enum LabWebAnalysis {
    /// Everything about one website test. `goal` is an address; testers reach it by being on a page at that address.
    static func analyze(_ takes: [LabWebTake], goal: String? = nil) -> LabWebReport {
        let timelines = takes.map(LabWebTimeline.make).sorted { $0.tester < $1.tester }
        let pages = LabWebPageRules.group(timelines)
        let reach = LabWebReachRules.find(timelines, pages: pages)
        let exits = LabWebJourneyRules.exits(timelines, pages: pages, reach: reach)
        let paths = LabWebJourneyRules.paths(timelines, pages: pages)
        return LabWebReport(pages: pages, reach: reach,
                            clicks: LabWebClickRules.clicks(timelines, pages: pages, reach: reach),
                            fields: LabWebClickRules.fields(timelines, pages: pages),
                            paths: paths, exits: exits,
                            exitCounts: LabWebJourneyRules.counts(exits, paths: paths),
                            goal: goal.flatMap { LabWebJourneyRules.goal($0, timelines: timelines, pages: pages) })
    }
}

enum LabWebJourneyRules {
    /// Shorter than this away is a flicker of focus.
    static let awayMs = 400
    static let lastClicksMs = 15_000
    static let lastClicks = 3
    static let errorBeforeMs = 30_000
    static let slowLoadMs = 4_000
    static let slowTaskMs = 1_000
    /// A browser closed this near the end of the recording was closed by ending the test.
    static let closedWithEndMs = 1_000
    static let newTabMs = 2_000

    static func paths(_ timelines: [LabWebTimeline], pages: LabWebPages) -> [LabWebPath] {
        timelines.map { timeline in
            LabWebPath(tester: timeline.tester, steps: timeline.visits.compactMap { v in
                pages.page(of: v.id).map {
                    LabWebStep(page: $0, visit: v.id, start: v.start, end: v.end,
                               frontMs: timeline.front(of: v.id.visit).reduce(0) { $0 + $1.end - $1.start }, via: v.via)
                }
            })
        }
    }

    /// Whether the visit ended by something the tester did.
    static func wasLeft(_ visit: LabWebVisitLog, in timeline: LabWebTimeline) -> Bool {
        kind(of: visit, in: timeline).map(\.kind.isTesterLeaving) ?? false
    }

    private static func kind(of visit: LabWebVisitLog, in timeline: LabWebTimeline)
        -> (kind: LabWebExitKind, next: LabWebVisitLog?)? {
        let next = timeline.visits.filter { $0.id != visit.id && $0.start >= visit.start }
            .first { $0.from == visit.id.visit && $0.via != "new_tab" }
            ?? timeline.visits.first { $0.id != visit.id && $0.tab == visit.tab && visit.tab != nil && $0.start >= visit.end - 100
                && $0.start <= visit.end + 5_000 && $0.via != nil }
        let here = LabWebAddress(visit.url)
        let there = LabWebAddress(visit.to ?? next?.url)
        func link(_ inSite: LabWebExitKind, _ out: LabWebExitKind) -> LabWebExitKind {
            guard let here, let there else { return .linkUnknown }
            return LabWebAddress.sameSite(here, there) ? inSite : out
        }
        switch visit.how {
        case "back": return (.back, next)
        case "forward": return (.forward, next)
        case "reload": return (.reload, next)
        case "link": return (link(.linkInSite, .linkOtherSite), next)
        case "route": return (.linkInSite, next)
        case "typed": return (link(.typedInSite, .typedOtherSite), next)
        case "closed_tab": return (.closed, nil)
        case "closed_browser": return (visit.end >= timeline.endMs - closedWithEndMs ? .ended : .closed, nil)
        case "crashed": return (.crashed, nil)
        case "ended": return (.ended, nil)
        default:
            // No end arrived. With no later page in the tab, the recording ended with it open.
            guard let next, visit.end < timeline.endMs else { return (.ended, nil) }
            switch next.via {
            case "back": return (.back, next)
            case "forward": return (.forward, next)
            case "reload": return (.reload, next)
            case "link", "route": return (link(.linkInSite, .linkOtherSite), next)
            case "typed": return (link(.typedInSite, .typedOtherSite), next)
            default: return (.unknown, next)
            }
        }
    }

    /// When a view was somewhere else than the one before it, or came back to the front. The page also says where things are when only its layout
    /// changed, and that is not the tester doing something.
    private static func moved(_ views: [LabWebEvent]) -> [Int] {
        zip(views, views.dropFirst())
            .filter { $1.on != false && ($0.rect?.prefix(2) != $1.rect?.prefix(2) || $0.on == false) }.map(\.1.t)
    }

    private static func before(_ visit: LabWebVisitLog, at t: Int, inView: [String]) -> LabWebBefore {
        let clicks = visit.clicks.filter { $0.t <= t && $0.t >= t - lastClicksMs }.suffix(lastClicks).compactMap(\.el)
        var acted = [visit.start]
        acted += visit.clicks.map(\.t) + visit.fields.map(\.t)
        acted += moved(visit.views) + visit.boxViews.values.flatMap(moved)
        var error: String?
        var slow: Int?
        for h in visit.health where h.t <= t {
            switch h.what {
            case "script" where h.t >= t - errorBeforeMs: error = "script error \(h.name ?? "")"
            case "request" where h.t >= t - errorBeforeMs:
                error = "request failed: \(h.status.map(String.init) ?? h.error ?? "?") from \(h.host ?? "?")"
            case "load":
                if let status = h.status, status >= 400 { error = "page answered \(status)" }
                if let ms = h.ms, ms >= slowLoadMs { slow = max(slow ?? 0, ms) }
            case "slow" where h.t >= t - errorBeforeMs:
                if let ms = h.ms, ms >= slowTaskMs { slow = max(slow ?? 0, ms) }
            default: break
            }
        }
        return LabWebBefore(clicks: clicks, pauseMs: max(0, t - (acted.filter { $0 <= t }.max() ?? visit.start)), pageError: error,
                            slowMs: slow, field: visit.fields.last { $0.t <= t }?.el, inView: inView)
    }

    static func exits(_ timelines: [LabWebTimeline], pages: LabWebPages, reach: LabWebReach) -> [LabWebExit] {
        var out: [LabWebExit] = []
        for timeline in timelines {
            let spans = timeline.front.sorted { $0.start < $1.start }
            // Going away and coming back: gaps in a page's time in front with no other page of the test between.
            var newTabUsed: Set<LabWebVisitID> = []
            for (i, span) in spans.enumerated() {
                guard let visit = timeline.visit(span.visit), let page = pages.page(of: visit.id), span.end < visit.end - awayMs
                else { continue }
                let next = i + 1 < spans.count ? spans[i + 1] : nil
                let backAt = next?.start ?? timeline.endMs
                if next != nil, backAt - span.end < awayMs { if next?.visit == span.visit { continue } }
                if next == nil, timeline.endMs - span.end < awayMs { continue }
                let app = timeline.otherApps.first { abs($0.start - span.end) <= 1_000 || ($0.start < span.end && $0.end > span.end) }?.app
                let opened = timeline.visits.first {
                    $0.via == "new_tab" && $0.from == span.visit && !newTabUsed.contains($0.id) && abs($0.start - span.end) <= newTabMs
                }
                let cameBack = spans[(i + 1)...].contains { $0.visit == span.visit }
                var exit = LabWebExit(tester: timeline.tester, visit: visit.id, page: page, t: span.end, kind: .away,
                                      app: app, cameBack: cameBack,
                                      awayMs: spans[(i + 1)...].first { $0.visit == span.visit }.map { $0.start - span.end },
                                      before: before(visit, at: span.end, inView: []))
                if let opened {
                    newTabUsed.insert(opened.id)
                    exit.kind = .newTab
                    exit.toPage = pages.page(of: opened.id)
                    exit.toHost = LabWebAddress(opened.url)?.host
                } else if app == nil, let next, next.visit != span.visit, next.start - span.end < awayMs {
                    // Straight to another page of the test: a switch of tabs, not a page replaced.
                    exit.toPage = timeline.visit(next.visit).flatMap { pages.page(of: $0.id) }
                }
                out.append(exit)
            }
            for visit in timeline.visits {
                guard let page = pages.page(of: visit.id), let found = kind(of: visit, in: timeline) else { continue }
                // A tab closed from behind: the tester had already gone from it, and that is counted above.
                let lastFront = spans.last { $0.visit == visit.id.visit }?.end
                if found.kind == .ended, let lastFront, lastFront < visit.end - awayMs { continue }
                let t = visit.end
                out.append(LabWebExit(tester: timeline.tester, visit: visit.id, page: page, t: t, kind: found.kind,
                                      toPage: found.next.flatMap { pages.page(of: $0.id) },
                                      toHost: LabWebAddress(visit.to ?? found.next?.url)?.host,
                                      before: before(visit, at: t, inView: reach.lastInView[visit.id] ?? [])))
            }
        }
        return out.sorted { ($0.tester, $0.t, $0.visit) < ($1.tester, $1.t, $1.visit) }
    }

    static func counts(_ exits: [LabWebExit], paths: [LabWebPath]) -> [LabWebExitCount] {
        var on: [Int: Set<String>] = [:]
        for path in paths { for step in path.steps { on[step.page, default: []].insert(path.tester) } }
        struct Key: Hashable { var page: Int; var kind: LabWebExitKind }
        var people: [Key: Set<String>] = [:]
        for exit in exits { people[Key(page: exit.page, kind: exit.kind), default: []].insert(exit.tester) }
        return people.map { LabWebExitCount(page: $0.key.page, kind: $0.key.kind, people: $0.value.sorted(), of: on[$0.key.page]?.count ?? 0) }
            .sorted { ($0.page, $0.kind.rawValue) < ($1.page, $1.kind.rawValue) }
    }

    /// Nil when no tester was ever at the address: then nobody can be said to have missed it.
    static func goal(_ url: String, timelines: [LabWebTimeline], pages: LabWebPages) -> LabWebGoal? {
        guard let want = LabWebAddress(url) else { return nil }
        func isGoal(_ v: LabWebVisitLog) -> Bool {
            guard let at = LabWebAddress(v.url), at.host == want.host, at.path == want.path else { return false }
            // The goal's own parameters must be there; more may be.
            return Set(want.query).isSubset(of: at.query)
        }
        var reached: [String: Int] = [:]
        var stopped: [String: Int] = [:]
        var goalPages: Set<Int> = []
        for timeline in timelines where !timeline.visits.isEmpty {
            if let hit = timeline.visits.first(where: isGoal) {
                reached[timeline.tester] = hit.start - timeline.visits[0].start
                if let page = pages.page(of: hit.id) { goalPages.insert(page) }
            } else if let last = timeline.front.last.flatMap({ timeline.visit($0.visit) }) ?? timeline.visits.last,
                      let page = pages.page(of: last.id) {
                stopped[timeline.tester] = page
            }
        }
        return LabWebGoal(pages: goalPages.sorted(), reached: reached, stoppedAt: stopped,
                          testers: timelines.filter { !$0.visits.isEmpty }.count)
    }
}
