//
//  LabWebJourneyRulesTests.swift
//
import XCTest

final class LabWebJourneyRulesTests: XCTestCase {
    private typealias M = LabWebMake
    private let url = "https://a.example/"

    func testAnEndedRecordingIsNotLeaving() {
        for how in ["ended", "closed_browser", nil] as [String?] {
            var events = [M.start(0, url), M.view(0)]
            if let how { events.append(M.end(5000, how)) }
            let report = LabWebAnalysis.analyze([M.take("T", events, endMs: 5000)])
            XCTAssertEqual(report.exits.map(\.kind), [.ended], how ?? "no end")
            XCTAssertFalse(report.exits[0].kind.isTesterLeaving)
        }
    }

    func testAwayAndWhetherTheyCameBack() {
        let report = LabWebAnalysis.analyze([M.take("T", [M.start(0, url), M.view(0), M.view(1000, on: false), M.view(3000),
                                                          M.view(4000, on: false)], endMs: 9000)])
        XCTAssertEqual(report.exits.map(\.kind), [.away, .away])
        XCTAssertEqual(report.exits.map(\.cameBack), [true, false])
        XCTAssertEqual(report.exits[0].awayMs, 2000)
        XCTAssertEqual(report.exitCounts.first?.words, "1 of 1")
    }

    func testWhatCameBeforeALinkOut() {
        let events = [M.start(0, url), M.view(0),
                      M.event(100, "health") { $0.what = "load"; $0.ms = 6000; $0.status = 200 },
                      M.event(200, "health") { $0.what = "script"; $0.name = "TypeError" },
                      M.event(1000, "click") { $0.el = M.el("go") },
                      M.end(4000, "link", to: "https://elsewhere.example/")]
        let exit = LabWebAnalysis.analyze([M.take("T", events, endMs: 6000)]).exits[0]
        XCTAssertEqual(exit.kind, .linkOtherSite)
        XCTAssertEqual(exit.toHost, "elsewhere.example")
        XCTAssertEqual(exit.before.clicks.map(\.key), ["go"])
        XCTAssertEqual(exit.before.pauseMs, 3000)
        XCTAssertEqual(exit.before.pageError, "script error TypeError")
        XCTAssertEqual(exit.before.slowMs, 6000)
    }

    func testFixedHeaderHidesWhatIsUnderItAndPartsAreOnlyCountedInFront() {
        let layout = M.layout(0, [M.box(M.el("bar"), [0, 0, 1000, 100], fixed: true), M.box(M.el("low", "h2"), [0, 650, 200, 100])])
        let events = [M.start(0, url), M.view(0), layout, M.view(1000, y: 560), M.view(2000, y: 560, on: false),
                      M.view(3000, y: 560)]
        let report = LabWebAnalysis.analyze([M.take("T", events, endMs: 4000)])
        let low = report.reach.part(page: 0, key: "low")!.testers["T"]!
        // At 560 the header leaves 90 of its 100 rows uncovered.
        XCTAssertEqual(low.dwellMs, 2000)
        XCTAssertEqual(low.meanShare, 0.9, accuracy: 0.001)
        XCTAssertEqual(low.firstSeenMs, 1000)
        XCTAssertEqual(report.reach.part(page: 0, key: "bar")!.testers["T"]!.dwellMs, 3000)
        XCTAssertEqual(report.reach.lastInView.values.first, ["low"])
    }

    func testAnInnerBoxIsItsOwnWindow() {
        let box = M.el("box", "section", path: ["D1"])
        let item = M.el("item", "a", path: ["D1", "A5"])
        let events = [M.start(0, url), M.view(0),
                      M.layout(0, [M.box(box, [0, 100, 500, 200]), M.box(item, [0, 600, 500, 50])]),
                      M.event(1000, "view") { $0.box = box; $0.rect = [0, 400, 500, 200]; $0.on = true }]
        let report = LabWebAnalysis.analyze([M.take("T", events, endMs: 3000)])
        // Below the box's bottom until the box is scrolled, though inside the window all along.
        XCTAssertEqual(report.reach.part(page: 0, key: "item")!.testers["T"]!.dwellMs, 2000)
    }

    func testWhatAnUnmovedBoxHidesIsNotSeen() {
        let box = M.el("box", "div", path: ["D1"])
        let marked = LabWebBox(el: box, rect: [0, 100, 500, 200], scroll: true)
        let layout = M.layout(0, [marked, M.box(M.el("top", path: ["D1", "A1"]), [0, 100, 500, 50]),
                                  M.box(M.el("hidden", path: ["D1", "A5"]), [0, 400, 500, 50])])
        let reach = LabWebAnalysis.analyze([M.take("T", [M.start(0, url), M.view(0), layout], endMs: 3000)]).reach
        XCTAssertEqual(reach.part(page: 0, key: "top")!.testers["T"]!.dwellMs, 3000)
        XCTAssertEqual(reach.part(page: 0, key: "hidden")?.testers["T"]?.dwellMs ?? 0, 0)
    }

    func testAViewSentBecauseThePageChangedDoesNotEndThePause() {
        let box = M.el("box", "div", path: ["D1"])
        func still(_ t: Int, _ y: Double) -> LabWebEvent { M.event(t, "view") { $0.box = box; $0.rect = [0, y, 500, 200] } }
        func pause(_ more: [LabWebEvent]) -> Int {
            let events = [M.start(0, url), M.view(0), M.view(1000, y: 300), still(1000, 0)] + more
                + [M.end(6000, "link", to: "https://elsewhere.example/")]
            return LabWebAnalysis.analyze([M.take("T", events, endMs: 9000)]).exits[0].before.pauseMs
        }
        XCTAssertEqual(pause([M.view(4000, y: 300), still(4000, 0)]), 5000)
        XCTAssertEqual(pause([still(4000, 50)]), 2000, "the box was scrolled")
    }

    func testAKeyboardClickHasNoPlaceAndIsNotComparedWithTheMouse() {
        let key = M.event(1500, "click") { $0.el = M.el("buy", "button"); $0.at = [0.5, 0.5]; $0.xy = [10, 10]; $0.button = "key" }
        let events = [M.start(0, url), M.view(0), M.layout(0, [M.box(M.el("buy", "button"), [0, 0, 100, 40])]), key]
        let buy = LabWebAnalysis.analyze([M.take("T", events, endMs: 3000)]).clicks.element(page: 0, key: "buy")!
        XCTAssertEqual(buy.clicks.count, 1)
        XCTAssertNil(buy.clicks[0].at)
        let check = LabWebCheck.run(web: LabWebFile(url: url, events: events), activity: nil, pointer: nil)
        XCTAssertEqual([check.keyClicks, check.webClicks, check.unmatched], [1, 0, 0])
    }

    func testAResizeWithoutANewLayoutIsUnknownNotGuessed() {
        let events = [M.start(0, url), M.view(0), M.layout(0, [M.box(M.el("a"), [0, 0, 100, 100])]), M.view(1000, width: 500)]
        let report = LabWebAnalysis.analyze([M.take("T", events, endMs: 3000)])
        XCTAssertEqual(report.reach.unknownMs["T"], 2000)
        XCTAssertEqual(report.reach.part(page: 0, key: "a")!.testers["T"]!.dwellMs, 1000)
    }

    func testClicksJoinByElementAcrossWindows() {
        func take(_ tester: String, width: Double, x: Double, click: Bool) -> LabWebTake {
            var events = [M.start(0, url), M.view(0, width: width),
                          M.layout(0, [M.box(M.el("buy", "button"), [x, 200, 100, 40]), M.box(M.el("pic", "section"), [0, 0, 100, 100])])]
            if click {
                events.append(M.event(1500, "click") { $0.el = M.el("buy", "button"); $0.at = [0.5, 0.5]; $0.active = true })
                events.append(M.event(1600, "answer") { $0.of = 1500; $0.what = "nothing" })
                events.append(M.event(1700, "click") { $0.el = M.el("pic", "section"); $0.active = false })
                events.append(M.event(1800, "click") { $0.el = LabWebElement(key: "", tag: "div") })
            }
            return M.take(tester, events, endMs: 3000)
        }
        let report = LabWebAnalysis.analyze([take("A", width: 1200, x: 900, click: true), take("B", width: 500, x: 10, click: false)])
        let buy = report.clicks.element(page: 0, key: "buy")!
        XCTAssertEqual(buy.people, ["A"])
        XCTAssertEqual(buy.unanswered, 1)
        XCTAssertEqual(buy.seenNotClicked, ["B"])
        XCTAssertEqual(buy.seenToClickMs["A"], 1500)
        XCTAssertEqual(report.clicks.element(page: 0, key: "pic")!.onUnclickable, 1)
        XCTAssertEqual(report.clicks.unmatched.count, 1)
        XCTAssertEqual(report.clicks.total, 3)
    }

    func testFormFields() {
        let name = M.el("name", "input"), mail = M.el("mail", "input")
        func field(_ t: Int, _ el: LabWebElement, _ what: String, erased: Int = 0, filled: Bool = true) -> LabWebEvent {
            M.event(t, "field") {
                $0.el = el; $0.what = what
                if what == "leave" { $0.ms = 500; $0.edits = 10; $0.erased = erased; $0.filled = filled }
            }
        }
        let events = [M.start(0, url), M.view(0), field(100, name, "enter"), field(600, name, "leave", erased: 9),
                      field(700, mail, "enter"), field(1200, mail, "leave", filled: false), field(1300, name, "enter"),
                      field(1800, name, "leave"), M.end(2000, "link", to: url + "next")]
        let fields = LabWebAnalysis.analyze([M.take("T", events, endMs: 4000)]).fields
        let a = fields.first { $0.el.key == "name" }!.testers["T"]!, b = fields.first { $0.el.key == "mail" }!.testers["T"]!
        XCTAssertEqual([a.order, b.order, a.entries, a.ms], [1, 2, 2, 1000])
        XCTAssertTrue(a.erasedALot)
        XCTAssertTrue(a.wentBack)
        XCTAssertTrue(a.lastBeforeLeaving)
        XCTAssertEqual(b.leftEmpty, true)
    }

    func testGoal() {
        let reached = M.take("A", [M.start(100, url), M.view(100), M.end(900, "link", to: url + "done?ok=1"),
                                   M.start(900, url + "done?ok=1", "v2", via: "link", from: "v1"), M.view(900, "v2")], endMs: 2000)
        let stopped = M.take("B", [M.start(100, url), M.view(100)], endMs: 2000)
        let goal = LabWebAnalysis.analyze([reached, stopped], goal: url + "done").goal!
        XCTAssertEqual(goal.words, "1 of 2")
        XCTAssertEqual(goal.reached["A"], 800)
        XCTAssertEqual(goal.stoppedAt["B"], 0)
    }
}
