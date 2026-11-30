import XCTest
import CoreGraphics

/// The one rule both gallery surfaces use: people per page and the tier they
/// draw at, from the grid's size and the budget units free.
// Spec: meeting-window-layout R2, R2a; video-subscriptions R5.1, R5.5
final class GalleryPageRulesTests: XCTestCase {
    private typealias G = GalleryPage

    private func pick(_ w: CGFloat, _ h: CGFloat, scale: CGFloat = 2, free: Int = 34) -> G.Choice {
        G.choose(size: CGSize(width: w, height: h), scale: scale, freeUnits: free)
    }

    // The old table, unchanged for counts up to 12 (R2).
    // Spec: meeting-window-layout R2
    func testSmallWindowsKeepTheOldTable() {
        let table: [(CGFloat, CGFloat, Int)] = [
            (259, 149, 1), (260, 150, 1), (780, 150, 2), (520, 300, 4), (260, 600, 4), (780, 300, 6),
            (520, 450, 6), (780, 450, 9), (1040, 450, 12), (1300, 450, 12),
        ]
        for (w, h, n) in table { XCTAssertEqual(pick(w, h, scale: 1).count, n, "\(w)x\(h)") }
        XCTAssertEqual(pick(0, 100, scale: 1).count, 9)
        XCTAssertEqual(pick(100, 0, scale: 1).count, 9)
    }

    // Spec: meeting-window-layout R2a
    func testStepsContinuePast12() {
        XCTAssertEqual(G.steps, [1, 2, 4, 6, 9, 12, 16, 20, 25, 30, 34])
    }

    // Spec: meeting-window-layout R2a
    func testEveryStepNeedsItsCellsOf260By150() {
        XCTAssertEqual(pick(1040, 600).count, 16)
        XCTAssertEqual(pick(1039, 600).count, 12)
        XCTAssertEqual(pick(1300, 600).count, 20)
        XCTAssertEqual(pick(1300, 750).count, 25)
        XCTAssertEqual(pick(1560, 750).count, 30)
        XCTAssertEqual(pick(1560, 900).count, 34)
    }

    // Spec: meeting-window-layout R2a, video-subscriptions R5.5
    func testLaptopFullScreen() {
        let c = pick(1432, 778)
        XCTAssertEqual(c.count, 25)
        XCTAssertEqual(c.tier, .p90, "25 tiles at 180p would need 50 units")
    }

    // Spec: meeting-window-layout R2a, video-subscriptions R5.5
    func testBigMonitorsFillToTheBudgetAt90p() {
        for (w, h) in [(1912.0, 958.0), (2552.0, 1318.0), (3832.0, 2078.0)] {
            let c = pick(CGFloat(w), CGFloat(h))
            XCTAssertEqual(c.count, 34, "\(w)x\(h)")
            XCTAssertEqual(c.tier, .p90, "\(w)x\(h)")
        }
    }

    // Few people means big tiles: a count that fits at 180p keeps 180p.
    // Spec: video-subscriptions R5.5
    func testACountThatFitsAt180pKeeps180p() {
        let c = pick(3832, 2078, free: 32)
        XCTAssertEqual(c.count, 30, "30 at 90p: 34 does not fit 32 units")
        XCTAssertEqual(G.tier(natural: .p180, count: 16, freeUnits: 32), .p180)
        XCTAssertEqual(G.tier(natural: .p180, count: 17, freeUnits: 32), .p90)
        XCTAssertEqual(G.tier(natural: .p90, count: 3, freeUnits: 34), .p90)
    }

    // Other windows spend budget first (R5.1 order), so the page shrinks.
    // Spec: video-subscriptions R5.1, R5.5
    func testOtherWindowsAndWarmElementsSpendTheBudget() {
        var used = VideoUsage()
        used.take(.p360); used.take(.p360)            // 16 units
        XCTAssertEqual(VideoBudget.smallUnitsFree(used: used), 18)
        let c = pick(1912, 958, free: 18)
        XCTAssertEqual(c.count, 16)
        XCTAssertEqual(c.tier, .p90)
        // 720p places have their own quota and cost none of the shared units.
        var big = VideoUsage(); big.take(.p720); big.take(.p720)
        XCTAssertEqual(VideoBudget.smallUnitsFree(used: big), 34)
    }

    // Spec: video-subscriptions R5.1
    func testUnitWeights() {
        var used = VideoUsage()
        used.take(.p180); used.take(.p90); used.take(.p360)
        XCTAssertEqual(VideoBudget.smallUnitsFree(used: used), 34 - 2 - 1 - 8)
        for _ in 0..<40 { used.take(.p90) }
        XCTAssertEqual(VideoBudget.smallUnitsFree(used: used), 0, "never below zero")
    }

    // Never above the free units, at any size, tier counted; never fewer than one.
    // Spec: video-subscriptions R5.1
    func testNeverAboveFreeUnits() {
        for (w, h) in [(300.0, 200.0), (1040.0, 600.0), (1432.0, 778.0), (1912.0, 958.0), (3832.0, 2078.0)] {
            for free in [0, 1, 2, 5, 9, 17, 18, 20, 33, 34] {
                for scale in [CGFloat(1), 2] {
                    let c = pick(CGFloat(w), CGFloat(h), scale: scale, free: free)
                    XCTAssertGreaterThanOrEqual(c.count, 1)
                    if free >= 1 {
                        XCTAssertLessThanOrEqual(c.count * (c.tier == .p180 ? 2 : 1), free, "\(w)x\(h) free \(free) scale \(scale)")
                    }
                }
            }
        }
    }

    // Spec: video-subscriptions R5.2, R5.5
    func testTheTierFollowsTheTileInPixelsOrPoints() {
        // 12 tiles on 1040x450 are 257x145: 90p by points (1x), 180p by pixels (2x), 24 units fit.
        XCTAssertEqual(pick(1040, 450, scale: 1).tier, .p90)
        XCTAssertEqual(pick(1040, 450, scale: 2).tier, .p180)
        XCTAssertEqual(pick(780, 450, scale: 2).tier, .p180)
    }

    // The Meeting window asks in points (its elements are sized in points).
    // Spec: meeting-window-layout R2a
    func testMeetingWindowAsksTheSameRuleInPoints() {
        let c = MeetingWindowLayout.galleryChoice(width: 1432, height: 778, freeUnits: 34)
        XCTAssertEqual(c.count, 25)
        XCTAssertEqual(c.tier, .p90)
        XCTAssertEqual(MeetingWindowLayout.galleryChoice(width: 1432, height: 778, freeUnits: 10).count, 9)
    }
}
