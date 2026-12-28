//
//  LabWebPageRulesTests.swift
//
import XCTest

/// Short hand for making a log.
enum LabWebMake {
    static func event(_ t: Int, _ kind: String, _ visit: String = "v1", tab: String = "t1", _ fill: (inout LabWebEvent) -> Void = { _ in })
        -> LabWebEvent {
        var e = LabWebEvent(t: t, visit: visit, tab: tab, kind: kind)
        fill(&e)
        return e
    }

    static func start(_ t: Int, _ url: String, _ visit: String = "v1", tab: String = "t1", title: String = "Page", via: String = "open",
                      from: String? = nil) -> LabWebEvent {
        event(t, "visit.start", visit, tab: tab) { $0.url = url; $0.title = title; $0.via = via; $0.from = from }
    }

    static func view(_ t: Int, y: Double = 0, width: Double = 1000, height: Double = 600, on: Bool = true, _ visit: String = "v1",
                     tab: String = "t1") -> LabWebEvent {
        event(t, "view", visit, tab: tab) {
            $0.rect = [0, y, width, height]; $0.page = [width, 3000]; $0.screen = [0, 0.1, 1, 0.9]; $0.on = on
        }
    }

    static func el(_ key: String, _ tag: String = "a", name: String? = nil, path: [String]? = nil) -> LabWebElement {
        LabWebElement(key: key, tag: tag, name: name ?? key, path: path)
    }

    static func box(_ el: LabWebElement, _ rect: [Double], fixed: Bool = false) -> LabWebBox { LabWebBox(el: el, rect: rect, fixed: fixed) }

    static func layout(_ t: Int, _ boxes: [LabWebBox], _ visit: String = "v1") -> LabWebEvent {
        event(t, "layout", visit) { $0.els = boxes }
    }

    static func end(_ t: Int, _ how: String, to: String? = nil, _ visit: String = "v1", tab: String = "t1") -> LabWebEvent {
        event(t, "visit.end", visit, tab: tab) { $0.how = how; $0.to = to }
    }

    static func take(_ tester: String, _ events: [LabWebEvent], activity: [LabActivityEvent]? = nil, endMs: Int? = nil) -> LabWebTake {
        LabWebTake(tester: tester, web: LabWebFile(url: "https://a.example/", events: events),
                   activity: activity.map { LabActivityFile(events: $0) }, endMs: endMs)
    }
}

final class LabWebPageRulesTests: XCTestCase {
    private typealias M = LabWebMake

    private func pages(_ visits: [(url: String, title: String, heading: String?)]) -> [Int] {
        let takes = visits.enumerated().map { i, v -> LabWebTake in
            var events = [M.start(0, v.url, title: v.title), M.view(0)]
            if let heading = v.heading {
                events.append(M.layout(10, [M.box(M.el("h", "h1", name: heading), [0, 0, 500, 40]),
                                            M.box(M.el("home", name: "Home"), [0, 50, 50, 20]),
                                            M.box(M.el("buy", "button", name: "Buy " + heading), [0, 100, 50, 20])]))
            }
            return M.take("T\(i)", events)
        }
        let found = LabWebPageRules.group(takes.map(LabWebTimeline.make))
        return (0..<visits.count).map { found.page(of: LabWebVisitID(tester: "T\($0)", visit: "v1"))! }
    }

    func testCampaignTagsAreTheSamePage() {
        let p = pages([("https://a.example/x?utm_source=1&gclid=2", "X", "X"), ("https://www.a.example/x/", "X", "X")])
        XCTAssertEqual(p[0], p[1])
    }

    func testTwoProductPagesAreTwoPages() {
        let p = pages([("https://a.example/product/1", "Kettle", "Kettle"), ("https://a.example/product/2", "Toaster", "Toaster"),
                       ("https://a.example/item?id=aaaaaa", "Kettle", "Kettle"), ("https://a.example/item?id=bbbbbb", "Toaster", "Toaster")])
        XCTAssertEqual(Set(p).count, 4)
    }

    func testAQueryThatShowsTheSameThingIsTheSamePage() {
        let p = pages([("https://a.example/list?sort=111111", "All", "All"), ("https://a.example/list?sort=222222", "All", "All")])
        XCTAssertEqual(p[0], p[1])
    }

    func testOneAddressShowingTwoThingsIsTwoPages() {
        let takes = ["Sign in", "Your orders"].enumerated().map { i, heading in
            M.take("T\(i)", [M.start(0, "https://a.example/app", title: "App"),
                             M.layout(10, [M.box(M.el("h", "h1", name: heading), [0, 0, 5, 5]), M.box(M.el(heading + "a"), [0, 9, 5, 5]),
                                           M.box(M.el(heading + "b"), [0, 19, 5, 5]), M.box(M.el(heading + "c"), [0, 29, 5, 5])])])
        }
        let found = LabWebPageRules.group(takes.map(LabWebTimeline.make))
        XCTAssertEqual(found.groups.count, 2)
        XCTAssertTrue(found.decisions.contains { $0.why.contains("different heading") })
    }

    func testWithNoLayoutAndTwoCandidatesItIsNotGuessed() {
        let p = pages([("https://a.example/", "A", "One thing"), ("https://a.example/", "A", "Another"), ("https://a.example/", "A", nil)])
        XCTAssertEqual(Set(p).count, 3)
    }

    func testRoutesAreAddresses() {
        XCTAssertEqual(LabWebAddress("https://a.example/app#/cart/3?utm_x=1")?.text, "a.example/app/#/cart/3")
        XCTAssertEqual(LabWebAddress("https://a.example/a#section")?.text, "a.example/a")
        XCTAssertTrue(LabWebAddress.sameSite(LabWebAddress("https://shop.a.co.uk/")!, LabWebAddress("https://a.co.uk/x")!))
        XCTAssertFalse(LabWebAddress.sameSite(LabWebAddress("https://a.co.uk/")!, LabWebAddress("https://b.co.uk/")!))
    }

    func testALostGoodbyeDoesNotLeaveAPageInFront() {
        // The first tab never said it went behind; the second tab's view says who is in front now.
        let t = LabWebTimeline.make(M.take("T", [M.start(0, "https://a.example/"), M.view(0),
                                                 M.start(1000, "https://a.example/b", "v2", tab: "t2", via: "new_tab", from: "v1"),
                                                 M.view(1000, "v2", tab: "t2")], endMs: 3000))
        XCTAssertEqual(t.front, [LabWebSpan(visit: "v1", start: 0, end: 1000), LabWebSpan(visit: "v2", start: 1000, end: 3000)])
    }

    func testAnotherAppInFrontIsNotTimeOnThePage() {
        let activity = [LabActivityEvent(t: 1000, kind: "app", app: "Mail", id: "com.apple.mail"),
                        LabActivityEvent(t: 2000, kind: "app", app: "Google Chrome", id: "com.google.Chrome")]
        let t = LabWebTimeline.make(M.take("T", [M.start(0, "https://a.example/"), M.view(0)], activity: activity, endMs: 3000))
        XCTAssertEqual(t.front, [LabWebSpan(visit: "v1", start: 0, end: 1000), LabWebSpan(visit: "v1", start: 2000, end: 3000)])
    }
}
