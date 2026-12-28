//
//  LabWebPageRules.swift
//
//  Website tests (docs/specs/lab.md R52): each tester's log cut into visits, what was in front when, and which visits of
//  which testers were the same page. Every grouping decision says why. Foundation only; tested in
//  Lab/Tests/LabWebPageRulesTests.swift.
//
import Foundation

/// One tester's website test: what `LabWebFile` and `LabActivityFile` hold for one take.
struct LabWebTake {
    var tester: String
    var web: LabWebFile
    var activity: LabActivityFile?
    /// Where the recording ends, ms into the take. Nil: the last event.
    var endMs: Int?

    init(tester: String, web: LabWebFile, activity: LabActivityFile? = nil, endMs: Int? = nil) {
        self.tester = tester
        self.web = web
        self.activity = activity
        self.endMs = endMs
    }
}

struct LabWebRect: Equatable {
    var x: Double, y: Double, w: Double, h: Double

    init(x: Double, y: Double, w: Double, h: Double) { self.x = x; self.y = y; self.w = w; self.h = h }

    init?(_ values: [Double]?) {
        guard let v = values, v.count == 4, v.allSatisfy(\.isFinite), v[2] > 0, v[3] > 0 else { return nil }
        self.init(x: v[0], y: v[1], w: v[2], h: v[3])
    }

    var maxX: Double { x + w }
    var maxY: Double { y + h }
    var area: Double { w * h }

    func intersection(_ o: LabWebRect) -> LabWebRect? {
        let left = max(x, o.x), top = max(y, o.y), right = min(maxX, o.maxX), bottom = min(maxY, o.maxY)
        return right > left && bottom > top ? LabWebRect(x: left, y: top, w: right - left, h: bottom - top) : nil
    }

    func offset(_ dx: Double, _ dy: Double) -> LabWebRect { LabWebRect(x: x + dx, y: y + dy, w: w, h: h) }
}

struct LabWebVisitID: Hashable, Comparable {
    var tester: String
    var visit: String

    static func < (a: LabWebVisitID, b: LabWebVisitID) -> Bool { (a.tester, a.visit) < (b.tester, b.visit) }
}

/// Everything logged about one page being shown to one tester.
struct LabWebVisitLog {
    var id: LabWebVisitID
    var tab: String?
    var url: String?
    var title: String?
    var via: String?
    var from: String?
    var start: Int
    /// The visit's `visit.end`, or the next visit of its tab, or the end of the recording.
    var end: Int
    /// Nil when no `visit.end` arrived.
    var how: String?
    var to: String?
    /// The window's `view` events (no `box`), in time order.
    var views: [LabWebEvent] = []
    /// Inner scrolling boxes, by the box's key.
    var boxViews: [String: [LabWebEvent]] = [:]
    var layouts: [LabWebEvent] = []
    var clicks: [LabWebEvent] = []
    var answers: [LabWebEvent] = []
    var fields: [LabWebEvent] = []
    var health: [LabWebEvent] = []
}

/// One stretch during which one page was in front of one tester.
struct LabWebSpan: Equatable {
    var visit: String
    var start: Int
    var end: Int
}

struct LabWebTimeline {
    var tester: String
    var visits: [LabWebVisitLog]
    /// Never overlapping: only one page is in front at a time.
    var front: [LabWebSpan]
    var idle: [(start: Int, end: Int)]
    /// When another app was in front, with its name.
    var otherApps: [(start: Int, end: Int, app: String)]
    var endMs: Int

    func visit(_ id: String) -> LabWebVisitLog? { visits.first { $0.id.visit == id } }
    func front(of visit: String) -> [LabWebSpan] { front.filter { $0.visit == visit } }

    static func isTestBrowser(_ id: String?, _ app: String?) -> Bool {
        (id ?? "").lowercased().contains("chrome") || (app ?? "").lowercased().contains("chrome")
    }

    static func make(_ take: LabWebTake) -> LabWebTimeline {
        // The same message twice (a resend) counts once.
        var events: [LabWebEvent] = []
        var seen: [Int: [LabWebEvent]] = [:]
        for e in take.web.events where !(seen[e.t]?.contains(e) ?? false) {
            seen[e.t, default: []].append(e)
            events.append(e)
        }
        events = events.enumerated().sorted { ($0.element.t, $0.offset) < ($1.element.t, $1.offset) }.map(\.element)
        let activity = (take.activity?.events ?? []).sorted { $0.t < $1.t }
        let endMs = take.endMs ?? max(events.last?.t ?? 0, activity.last?.t ?? 0)

        var order: [String] = []
        var logs: [String: LabWebVisitLog] = [:]
        var started: Set<String> = []
        for e in events {
            if logs[e.visit] == nil {
                order.append(e.visit)
                logs[e.visit] = LabWebVisitLog(id: LabWebVisitID(tester: take.tester, visit: e.visit), tab: e.tab, start: e.t, end: e.t)
            }
            if logs[e.visit]?.tab == nil { logs[e.visit]?.tab = e.tab }
            switch e.kind {
            case "visit.start":
                started.insert(e.visit)
                if let first = logs[e.visit]?.start { logs[e.visit]?.start = min(e.t, first) }
                logs[e.visit]?.url = e.url
                logs[e.visit]?.title = e.title
                logs[e.visit]?.via = e.via
                logs[e.visit]?.from = e.from
            case "visit.end":
                logs[e.visit]?.how = e.how
                logs[e.visit]?.to = e.to
                logs[e.visit]?.end = e.t
            case "view":
                if let box = e.box { logs[e.visit]?.boxViews[box.key, default: []].append(e) } else { logs[e.visit]?.views.append(e) }
            case "layout": logs[e.visit]?.layouts.append(e)
            case "click": logs[e.visit]?.clicks.append(e)
            case "answer": logs[e.visit]?.answers.append(e)
            case "field": logs[e.visit]?.fields.append(e)
            case "health": logs[e.visit]?.health.append(e)
            default: break
            }
        }
        var visits = order.compactMap { logs[$0] }
        for i in visits.indices where visits[i].how == nil {
            // The next page of the same tab says this one was left, though not how.
            let next = visits.indices.first {
                $0 != i && visits[$0].tab == visits[i].tab && visits[i].tab != nil && visits[$0].start > visits[i].start
                    && started.contains(visits[$0].id.visit)
            }
            visits[i].end = next.map { visits[$0].start } ?? max(endMs, visits[i].start)
        }
        visits.sort { ($0.start, $0.id.visit) < ($1.start, $1.id.visit) }

        var otherApps: [(start: Int, end: Int, app: String)] = []
        var other: (start: Int, app: String)?
        for a in activity where a.kind == "app" {
            if let o = other { otherApps.append((o.start, a.t, o.app)); other = nil }
            if !isTestBrowser(a.id, a.app) { other = (a.t, a.app ?? a.id ?? "another app") }
        }
        if let o = other, endMs > o.start { otherApps.append((o.start, endMs, o.app)) }

        var idle: [(start: Int, end: Int)] = []
        var idleFrom: Int?
        for a in activity where a.kind == "idle" {
            if a.on == true { idleFrom = idleFrom ?? a.t }
            else if let from = idleFrom { idle.append((from, a.t)); idleFrom = nil }
        }
        if let from = idleFrom, endMs > from { idle.append((from, endMs)) }

        // The page in front is the one the latest sign of life came from. A click or a field proves it too.
        var front: [LabWebSpan] = []
        var current: (visit: String, start: Int)?
        func switchTo(_ visit: String?, at t: Int) {
            if current?.visit == visit { return }
            if let c = current, t > c.start { front.append(LabWebSpan(visit: c.visit, start: c.start, end: t)) }
            current = visit.map { ($0, t) }
        }
        var ended: Set<String> = []
        // The page that was in front when another app took over is in front again when the browser returns, even if the
        // page's own word for it was lost.
        var apps = activity.filter { $0.kind == "app" }[...]
        var behind: String?
        var away = false
        func followApps(upTo t: Int) {
            while let a = apps.first, a.t <= t {
                apps = apps.dropFirst()
                if !isTestBrowser(a.id, a.app) {
                    if !away { behind = current?.visit ?? behind; away = true }
                } else if away {
                    away = false
                    if let visit = behind, !ended.contains(visit) { switchTo(visit, at: a.t) }
                    behind = nil
                }
            }
        }
        for e in events where e.t <= endMs {
            followApps(upTo: e.t)
            switch e.kind {
            case "view" where e.box == nil:
                if e.on == false { if current?.visit == e.visit { behind = e.visit; switchTo(nil, at: e.t) } }
                else if !ended.contains(e.visit) { switchTo(e.visit, at: e.t) }
            case "click", "field":
                if !ended.contains(e.visit) { switchTo(e.visit, at: e.t) }
            case "visit.end":
                ended.insert(e.visit)
                if current?.visit == e.visit { switchTo(nil, at: e.t) }
            case "visit.start":
                // A new page in the tab that was in front replaces it, even when the old page's end was lost.
                if let c = current, c.visit != e.visit, logs[c.visit]?.tab == e.tab, e.tab != nil { switchTo(nil, at: e.t) }
            default: break
            }
        }
        followApps(upTo: endMs)
        switchTo(nil, at: endMs)
        // Another app in front takes precedence: the page may not have been told.
        for app in otherApps {
            front = front.flatMap { span -> [LabWebSpan] in
                if app.end <= span.start || app.start >= span.end { return [span] }
                var parts: [LabWebSpan] = []
                if app.start > span.start { parts.append(LabWebSpan(visit: span.visit, start: span.start, end: app.start)) }
                if app.end < span.end { parts.append(LabWebSpan(visit: span.visit, start: app.end, end: span.end)) }
                return parts
            }
        }
        return LabWebTimeline(tester: take.tester, visits: visits, front: front, idle: idle, otherApps: otherApps, endMs: endMs)
    }
}

// MARK: Addresses

struct LabWebAddress: Equatable {
    var host: String
    /// Path parts, with a route fragment's parts after "#".
    var path: [String]
    /// Sorted, tracking parameters left out.
    var query: [String]

    /// Parameters that say where a visitor came from, never which page this is.
    static let tracking: Set<String> = ["gclid", "fbclid", "msclkid", "dclid", "yclid", "igshid", "mc_cid", "mc_eid",
                                        "_ga", "_gl", "ref", "ref_src", "srsltid", "_hsenc", "_hsmi"]

    static func isTracking(_ name: String) -> Bool { name.hasPrefix("utm_") || tracking.contains(name) }

    init?(_ url: String?) {
        guard let url, let scheme = url.range(of: "://") else { return nil }
        var rest = String(url[scheme.upperBound...])
        var fragment = ""
        if let hash = rest.firstIndex(of: "#") { fragment = String(rest[rest.index(after: hash)...]); rest = String(rest[..<hash]) }
        var queryText = ""
        if let mark = rest.firstIndex(of: "?") { queryText = String(rest[rest.index(after: mark)...]); rest = String(rest[..<mark]) }
        var parts = rest.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        var host = parts.isEmpty ? "" : parts.removeFirst().lowercased()
        if host.hasPrefix("www.") { host.removeFirst(4) }
        parts.removeAll { $0.isEmpty }
        if parts.last.map({ ["index.html", "index.htm", "index.php"].contains($0.lowercased()) }) == true { parts.removeLast() }
        if fragment.hasPrefix("/") || fragment.hasPrefix("!/") {
            var route = fragment
            if let mark = route.firstIndex(of: "?") {
                queryText += (queryText.isEmpty ? "" : "&") + route[route.index(after: mark)...]
                route = String(route[..<mark])
            }
            let steps = route.split(separator: "/").map(String.init).filter { $0 != "!" }
            if !steps.isEmpty { parts += ["#"] + steps }
        }
        self.host = host
        path = parts
        query = queryText.split(separator: "&").map(String.init)
            .filter { !Self.isTracking(String($0.prefix { $0 != "=" }).lowercased()) }.sorted()
    }

    var queryNames: [String] { query.map { String($0.prefix { $0 != "=" }) } }
    var text: String { host + "/" + path.joined(separator: "/") + (query.isEmpty ? "" : "?" + query.joined(separator: "&")) }

    /// A path part the recorder turned into a short hash (6 hex): a token, which may differ from tester to tester.
    static func isHashed(_ part: String) -> Bool { part.count == 6 && part.allSatisfy { $0.isHexDigit && !$0.isUppercase } }

    /// Same site: the same host, or hosts under one registered name.
    static func sameSite(_ a: LabWebAddress, _ b: LabWebAddress) -> Bool { site(a.host) == site(b.host) }

    static func site(_ host: String) -> String {
        let bare = host.split(separator: ":").first.map(String.init) ?? host
        let labels = bare.split(separator: ".").map(String.init)
        if labels.count <= 2 || labels.allSatisfy({ Int($0) != nil }) { return bare }
        let second = labels[labels.count - 2]
        let country = labels[labels.count - 1].count == 2 && ["co", "com", "org", "net", "ac", "gov", "edu"].contains(second)
        return labels.suffix(country ? 3 : 2).joined(separator: ".")
    }
}

// MARK: Pages

struct LabWebPageGroup: Equatable {
    var id: Int
    var address: String
    var title: String?
    var heading: String?
    var members: [LabWebVisitID]
}

struct LabWebPageDecision: Equatable {
    var visit: LabWebVisitID
    var page: Int
    var why: String
}

struct LabWebPages {
    var groups: [LabWebPageGroup]
    var decisions: [LabWebPageDecision]
    private var byVisit: [LabWebVisitID: Int]

    init(groups: [LabWebPageGroup], decisions: [LabWebPageDecision]) {
        self.groups = groups
        self.decisions = decisions
        byVisit = Dictionary(decisions.map { ($0.visit, $0.page) }, uniquingKeysWith: { a, _ in a })
    }

    func page(of visit: LabWebVisitID) -> Int? { byVisit[visit] }
}

enum LabWebPageRules {
    /// Shared elements over those of the smaller page: enough for two addresses to be one page, and, at one address
    /// under two headings, too few to be.
    static let alikeShare = 0.6
    static let unalikeShare = 0.5

    /// What a visit's page showed.
    struct Content: Equatable {
        var heading: String?
        var title: String?
        var features: Set<String> = []

        var isEmpty: Bool { features.isEmpty }

        static func of(_ visit: LabWebVisitLog) -> Content {
            var content = Content(heading: nil, title: cleanTitle(visit.title))
            var headingAt = (rank: 9, y: Double.infinity)
            for layout in visit.layouts {
                for box in layout.els ?? [] {
                    let tag = box.el.tag.lowercased()
                    let name = box.el.name ?? ""
                    if !name.isEmpty { content.features.insert(tag + "|" + name.lowercased() + "|" + (box.el.href ?? "")) }
                    if let rank = ["h1": 1, "h2": 2][tag], !name.isEmpty, box.fixed != true, box.rect.count == 4,
                       (rank, box.rect[1]) < (headingAt.rank, headingAt.y) {
                        headingAt = (rank, box.rect[1])
                        content.heading = name
                    }
                }
            }
            return content
        }

        static func cleanTitle(_ title: String?) -> String? {
            guard var t = title?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
            // "(3) Inbox": a count of unread things, not another page.
            if t.hasPrefix("("), let close = t.firstIndex(of: ")"), Int(t[t.index(after: t.startIndex)..<close]) != nil {
                t = String(t[t.index(after: close)...]).trimmingCharacters(in: .whitespaces)
            }
            return t
        }

        func overlap(_ o: Content) -> Double {
            let smaller = min(features.count, o.features.count)
            return smaller == 0 ? 0 : Double(features.intersection(o.features).count) / Double(smaller)
        }
    }

    private struct Working {
        var address: LabWebAddress?
        var url: String?
        var content: Content
        var members: [LabWebVisitID]
    }

    /// Nil when the two are not the same page, else why they are.
    private static func match(_ address: LabWebAddress?, _ url: String?, _ content: Content, _ group: Working) -> (score: Double, why: String)? {
        guard let a = address, let b = group.address else {
            return url != nil && url == group.url ? (1, "same address (not a web address that can be taken apart)") : nil
        }
        guard a.host == b.host, a.path.count == b.path.count else { return nil }
        var hashed = false
        for (x, y) in zip(a.path, b.path) where x != y {
            guard LabWebAddress.isHashed(x), LabWebAddress.isHashed(y) else { return nil }
            hashed = true
        }
        let both = !content.isEmpty && !group.content.isEmpty
        let overlap = content.overlap(group.content)
        let headingsDiffer = content.heading != nil && group.content.heading != nil && content.heading != group.content.heading
        let titlesDiffer = content.title != nil && group.content.title != nil && content.title != group.content.title
        let shared = Int((overlap * 100).rounded())
        if !hashed, a.query == b.query {
            // One address can show different things (a site that never changes it).
            if both, headingsDiffer, overlap < unalikeShare { return nil }
            if !both { return (2, "same address; no layout to compare content") }
            return (2 + overlap, "same address, \(shared)% of named parts shared")
        }
        // Something in the address differs: the page must show the same thing to count as one.
        let what = hashed ? "a token in the path" : "the query"
        guard a.queryNames == b.queryNames || Set(a.queryNames).isSubset(of: b.queryNames) || Set(b.queryNames).isSubset(of: a.queryNames),
              both, !headingsDiffer, !titlesDiffer, content.heading != nil || content.title != nil, overlap >= alikeShare
        else { return nil }
        return (1 + overlap, "addresses differ only in \(what); same heading and title, \(shared)% of named parts shared")
    }

    static func group(_ timelines: [LabWebTimeline]) -> LabWebPages {
        let visits = timelines.flatMap(\.visits)
        let contents = Dictionary(visits.map { ($0.id, Content.of($0)) }, uniquingKeysWith: { a, _ in a })
        // Pages with the most to compare go first; visits with nothing to compare are placed last.
        let order = visits.sorted { (-(contents[$0.id]?.features.count ?? 0), $0.id) < (-(contents[$1.id]?.features.count ?? 0), $1.id) }
        var working: [Working] = []
        var decided: [(LabWebVisitID, Int, String)] = []
        for visit in order {
            let address = LabWebAddress(visit.url)
            let content = contents[visit.id] ?? Content()
            let found = working.indices.compactMap { i in match(address, visit.url, content, working[i]).map { (i, $0.score, $0.why) } }
            // With nothing to compare and several pages at this address, it cannot be told which was shown.
            if content.isEmpty, found.filter({ !working[$0.0].content.isEmpty }).count > 1 {
                if let i = working.firstIndex(where: { $0.content.isEmpty && $0.address == address }) {
                    working[i].members.append(visit.id)
                    decided.append((visit.id, i, "several pages at this address and no layout: which one is not known"))
                } else {
                    working.append(Working(address: address, url: visit.url, content: content, members: [visit.id]))
                    decided.append((visit.id, working.count - 1, "several pages at this address and no layout: which one is not known"))
                }
                continue
            }
            if let best = found.max(by: { ($0.1, -$0.0) < ($1.1, -$1.0) }) {
                working[best.0].members.append(visit.id)
                working[best.0].content.features.formUnion(content.features)
                if working[best.0].content.heading == nil { working[best.0].content.heading = content.heading }
                if working[best.0].content.title == nil { working[best.0].content.title = content.title }
                decided.append((visit.id, best.0, best.2))
            } else {
                let sameAddress = working.contains { $0.address != nil && $0.address == address }
                working.append(Working(address: address, url: visit.url, content: content, members: [visit.id]))
                decided.append((visit.id, working.count - 1, sameAddress ? "same address as another page, but different heading and content"
                                                                          : "first visit of this page"))
            }
        }
        // Numbered in the order pages were first seen, so the numbers mean the same every run.
        let firstSeen = working.indices.map { i -> (Int, LabWebVisitID, Int) in
            let members = Set(working[i].members)
            let first = visits.filter { members.contains($0.id) }.map { ($0.start, $0.id) }.min { $0 < $1 }!
            return (first.0, first.1, i)
        }.sorted { ($0.0, $0.1) < ($1.0, $1.1) }
        var number = [Int](repeating: 0, count: working.count)
        for (n, entry) in firstSeen.enumerated() { number[entry.2] = n }
        let groups = firstSeen.enumerated().map { n, entry -> LabWebPageGroup in
            let w = working[entry.2]
            return LabWebPageGroup(id: n, address: w.address?.text ?? w.url ?? "", title: w.content.title, heading: w.content.heading,
                                   members: w.members.sorted())
        }
        return LabWebPages(groups: groups, decisions: decided.map { LabWebPageDecision(visit: $0.0, page: number[$0.1], why: $0.2) }
            .sorted { $0.visit < $1.visit })
    }
}
