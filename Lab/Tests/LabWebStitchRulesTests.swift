//
//  LabWebStitchRulesTests.swift
//
import XCTest

final class LabWebStitchRulesTests: XCTestCase {
    private typealias M = LabWebMake

    func testOffsetIsTheMiddleDifferenceLessHalfAPicture() {
        let found = LabWebStitchRules.offset(logged: [1000, 2000, 3000], seen: [1117, 2116, 3117, 5000], frameMs: 1000.0 / 30)
        XCTAssertEqual(found?.ms, 100)
        XCTAssertEqual(found?.matches, 3)
        XCTAssertNil(LabWebStitchRules.offset(logged: [1000], seen: [4000], frameMs: 33))
    }

    private func rows(_ values: [Int]) -> LabWebStitchRules.Rows {
        var r = LabWebStitchRules.Rows(count: values.count)
        for (i, v) in values.enumerated() { for s in 0..<LabWebStitchRules.segments { r.values[i * LabWebStitchRules.segments + s] = Int16(v) } }
        return r
    }

    func testAPictureThatMovedIsFound() {
        var random = LabWebRandom(3)
        let page = (0..<600).map { _ in random.int(0...255) }
        let picture = Array(page[137..<437])
        XCTAssertEqual(LabWebStitchRules.fit(rows(picture), on: rows(page), at: 137, reach: 300), .agrees)
        XCTAssertEqual(LabWebStitchRules.fit(rows(picture), on: rows(page), at: 60, reach: 300), .moved(77))
        XCTAssertEqual(LabWebStitchRules.fit(rows(picture.map { 255 - $0 }), on: rows(page), at: 137, reach: 300), .differs)
    }

    func testAChangeInOnePlaceIsStillTheSamePlace() {
        var random = LabWebRandom(4)
        var page = rows((0..<300).map { _ in random.int(0...200) })
        for i in page.values.indices where i % 16 == 3 { page.values[i] += 40 }
        var changed = page
        for i in 0..<(60 * 16) { changed.values[i] = 255 - changed.values[i] }
        XCTAssertEqual(LabWebStitchRules.samePlaceShare(changed, on: page, at: 0)!, 0.8, accuracy: 0.02)
        XCTAssertLessThan(LabWebStitchRules.samePlaceShare(changed, on: page, at: 7) ?? 0, 0.1)
    }

    func testThePlanCoversFieldsMasksBarsAndSkipsAnUnplacedField() {
        let layout = M.layout(0, [M.box(M.el("bar"), [0, 0, 1000, 80], fixed: true), M.box(M.el("f", "input"), [10, 700, 200, 30]),
                                  M.box(M.el("chat", "button"), [900, 400, 60, 60], fixed: true)])
        let unknown = M.el("late", "input")
        let events = [M.start(0, "https://a.example/"), M.view(0), layout, M.view(2000, y: 500),
                      M.event(3000, "field") { $0.el = unknown; $0.what = "enter" }, M.view(4000, y: 900)]
        let timeline = LabWebTimeline.make(M.take("T", events, endMs: 6000))
        let plan = LabWebStitchRules.plan(timeline, visits: ["v1"])
        XCTAssertEqual(plan.stills.map(\.start), [0, 2000])
        XCTAssertEqual(plan.stills.last?.end, 3000)
        XCTAssertEqual(plan.stills[1].topBar, 82)
        XCTAssertEqual(plan.stills[1].floating.count, 1)
        XCTAssertEqual(plan.stills[1].covers.first, LabWebRect(x: 4, y: 194, w: 212, h: 42))
        XCTAssertEqual(plan.unplacedFields, ["late"])
        XCTAssertEqual(plan.coveredFields, 1)
    }

    func testOnlyOneWindowWidthIsDrawn() {
        let events = [M.start(0, "https://a.example/"), M.view(0), M.layout(0, []), M.view(5000, width: 500)]
        let plan = LabWebStitchRules.plan(LabWebTimeline.make(M.take("T", events, endMs: 6000)), visits: ["v1"])
        XCTAssertEqual(plan.stills.count, 1)
        XCTAssertFalse(plan.notes.isEmpty)
    }
}
