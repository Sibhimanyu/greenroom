import XCTest
import CoreGraphics

/// The window you are looking at gets the video budget first (owner, 2026-11-30).
final class VideoFocusRulesTests: XCTestCase {

    private func win(_ id: String, z: Int? = 0, key: Bool = false, min: Bool = false,
                     visible: Double = 1, tie: Int = 0) -> FocusWindow {
        FocusWindow(id: id, isKey: key, zOrder: z, minimised: min, visibleFraction: visible, tieBreak: tie)
    }
    private func ranks(_ ws: [FocusWindow]) -> [String: FocusRank] {
        Dictionary(uniqueKeysWithValues: FocusRules.order(ws).map { ($0.id, $0.rank) })
    }

    // MARK: ranking

    // Spec: video-subscriptions R5.6
    func testKeyWindowIsFrontEvenWhenAnotherIsHigherInZOrder() {
        let r = FocusRules.order([win("a", z: 0), win("b", z: 1, key: true)])
        XCTAssertEqual(r.map(\.id), ["b", "a"])
        XCTAssertEqual(r.map(\.rank), [.front, .visible])
    }

    // Spec: video-subscriptions R5.6
    func testWithoutAKeyWindowTheFrontmostIsFrontAndTheRestFollowFrontToBack() {
        let r = FocusRules.order([win("c", z: 5), win("a", z: 1), win("b", z: 3)])
        XCTAssertEqual(r.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(r.map(\.rank), [.front, .visible, .visible])
    }

    // Spec: video-subscriptions R5.6
    func testCoveredMinimisedAndOffDesktopWindowsComeLast() {
        let r = FocusRules.order([
            win("covered", z: 0, visible: 0.01, tie: 1), win("min", z: 2, min: true, tie: 2),
            win("away", z: nil, tie: 3), win("shown", z: 4, tie: 9),
        ])
        XCTAssertEqual(r.map(\.id), ["shown", "covered", "min", "away"])
        XCTAssertEqual(r.map(\.rank), [.front, .behind, .behind, .behind])
    }

    // Spec: video-subscriptions R5.6
    func testPartlyCoveredWindowStillCounts() {
        XCTAssertEqual(ranks([win("a", z: 0), win("b", z: 1, visible: 0.3)])["b"], .visible)
    }

    // Spec: video-subscriptions R5.6
    func testVisibleFractionByOcclusion() {
        let f = CGRect(x: 0, y: 0, width: 100, height: 100)
        XCTAssertEqual(FocusRules.visibleFraction(of: f, over: []), 1)
        XCTAssertEqual(FocusRules.visibleFraction(of: f, over: [CGRect(x: -10, y: -10, width: 200, height: 200)]), 0)
        XCTAssertEqual(FocusRules.visibleFraction(of: f, over: [CGRect(x: 0, y: 0, width: 50, height: 100)]), 0.5, accuracy: 0.001)
        XCTAssertEqual(FocusRules.visibleFraction(of: .zero, over: []), 0)
    }

    // MARK: allocation

    private func req(_ key: String, _ p: Int, _ w: VideoTier, _ f: VideoTier, _ c: VideoTier? = nil) -> VideoRequest {
        VideoRequest(key: key, priority: p, wanted: w, floor: f, current: c)
    }

    /// Active speaker, Multi-speaker (3 x 360p) and a full-screen Gallery on 2560 x 1440.
    private func simulatorRequests(gallerySize: CGSize = CGSize(width: 2560, height: 1380),
                                   active: VideoTier? = .p720, multi: VideoTier? = .p360) -> (String, Int) -> [VideoRequest] {
        { id, free in
            switch id {
            case "active": return [self.req("active/stage", 10, .p720, .p360, active)]
            case "multi": return (0..<3).map { self.req("multi/\($0)", 30, .p360, .p180, multi) }
            default:
                let c = GalleryPage.choose(size: gallerySize, scale: 2, freeUnits: free)
                return (0..<c.count).map { self.req("gallery/\($0)", 50, c.tier, c.tier) }
            }
        }
    }

    // Spec: video-subscriptions R5.7, R5.8
    func testFullScreenGalleryInFrontGetsTheBudgetAndMultiSpeakerIsPaused() {
        let order = FocusRules.order([win("gallery", z: 0, key: true), win("active", z: 1, visible: 0, tie: 10),
                                      win("multi", z: 2, visible: 0, tie: 30)])
        let r = FocusBudget.allocate(order: order, requests: simulatorRequests())
        let galleryTiles = r.tiers.filter { $0.key.hasPrefix("gallery/") && $0.value != nil }.count
        XCTAssertTrue((30...34).contains(galleryTiles), "Gallery got \(galleryTiles)")
        XCTAssertEqual(r.freeUnits["gallery"], 34)
        for i in 0..<3 {
            let got = r.tiers["multi/\(i)"] ?? nil
            XCTAssertTrue(got == nil || got == .p90, "multi \(i) is \(String(describing: got))")
        }
        let multiNoStream = (0..<3).filter { (r.tiers["multi/\($0)"] ?? nil) == nil }.count
        XCTAssertEqual(r.paused.filter { $0.hasPrefix("multi/") }.count, multiNoStream)
    }

    // Spec: video-subscriptions R5.8
    func testBehindWindowKeepsA720PlaceItAlreadyHoldsBecauseItCostsNoSharedUnits() {
        let order = FocusRules.order([win("gallery", z: 0), win("active", z: 1, visible: 0, tie: 10)])
        let r = FocusBudget.allocate(order: order, requests: simulatorRequests())
        XCTAssertEqual(r.tiers["active/stage"], .some(.p720))
        let galleryTiles = r.tiers.filter { $0.key.hasPrefix("gallery/") && $0.value != nil }.count
        XCTAssertEqual(galleryTiles, 34, "the 720p place cost the Gallery nothing")
    }

    // Spec: video-subscriptions R5.8
    func testBehindWindowNotHolding720IsCappedTo90p() {
        let order = FocusRules.order([win("gallery", z: 0), win("active", z: 1, visible: 0, tie: 10)])
        let r = FocusBudget.allocate(order: order, requests: simulatorRequests(active: nil))
        XCTAssertTrue([nil, .some(.p90)].contains(r.tiers["active/stage"] ?? nil))
    }

    // Spec: video-subscriptions R5.7
    func testBehindWindowsGetWhatTheFrontOneLeaves() {
        // A small Gallery (4 tiles at 180p = 8 units) leaves units, so Multi-speaker behind gets 90p, not nothing.
        let order = FocusRules.order([win("gallery", z: 0), win("multi", z: 1, visible: 0, tie: 30)])
        let r = FocusBudget.allocate(order: order, requests: simulatorRequests(gallerySize: CGSize(width: 520, height: 300)))
        XCTAssertEqual(r.tiers.filter { $0.key.hasPrefix("gallery/") && $0.value != nil }.count, 4)
        for i in 0..<3 { XCTAssertEqual(r.tiers["multi/\(i)"], .some(.p90)) }
        XCTAssertTrue(r.paused.isEmpty)
    }

    // Spec: video-subscriptions R5.7
    func testFrontMultiSpeakerKeepsItsTiersAndGalleryBehindTakesTheRest() {
        // Multi-speaker in front (3 x 360p = 24 units); the Gallery visible beside it gets 10 units.
        let order = FocusRules.order([win("multi", z: 0, key: true, tie: 30), win("gallery", z: 1, tie: 50)])
        let r = FocusBudget.allocate(order: order, requests: simulatorRequests())
        for i in 0..<3 { XCTAssertEqual(r.tiers["multi/\(i)"], .some(.p360)) }
        XCTAssertEqual(r.freeUnits["gallery"], 10)
        XCTAssertEqual(r.tiers.filter { $0.key.hasPrefix("gallery/") && $0.value != nil }.count, 9, "bounded by the 10 units left")
    }

    // Spec: video-subscriptions R5.7
    func testFocusChangeMovesTheBudget() {
        let behind = win("gallery", z: 2, visible: 0, tie: 50)
        let a = FocusBudget.allocate(order: FocusRules.order([win("multi", z: 0, tie: 30), behind]), requests: simulatorRequests())
        let b = FocusBudget.allocate(order: FocusRules.order([win("multi", z: 3, visible: 0, tie: 30), win("gallery", z: 0, tie: 50)]),
                                     requests: simulatorRequests(multi: .p360))
        XCTAssertEqual(a.tiers["multi/0"], .some(.p360))
        XCTAssertNotEqual(b.tiers["multi/0"] ?? nil, .p360)
    }

    // MARK: debounce

    // Spec: video-subscriptions R5.9
    func testFocusChangeWaitsOneSecond() {
        var d = FocusDebounce()
        let t0 = Date(timeIntervalSince1970: 1000)
        let a = FocusRules.order([win("x", z: 0), win("y", z: 1)])
        let b = FocusRules.order([win("x", z: 1), win("y", z: 0)])
        XCTAssertEqual(d.settle(a, now: t0), a, "the first order is used at once")
        XCTAssertEqual(d.settle(b, now: t0.addingTimeInterval(0.1)), a)
        XCTAssertEqual(d.settle(b, now: t0.addingTimeInterval(0.6)), a)
        XCTAssertEqual(d.settle(b, now: t0.addingTimeInterval(1.2)), b)
    }

    // Spec: video-subscriptions R5.9
    func testFlickeringFocusNeverCommits() {
        var d = FocusDebounce()
        let t0 = Date(timeIntervalSince1970: 1000)
        let a = FocusRules.order([win("x", z: 0), win("y", z: 1)])
        let b = FocusRules.order([win("x", z: 1), win("y", z: 0)])
        _ = d.settle(a, now: t0)
        for i in 1...6 { XCTAssertEqual(d.settle(i.isMultiple(of: 2) ? a : b, now: t0.addingTimeInterval(Double(i) * 0.6)), a) }
    }

    // Spec: video-subscriptions R5.9
    func testOpeningOrClosingAWindowReplansAtOnce() {
        var d = FocusDebounce()
        let t0 = Date(timeIntervalSince1970: 1000)
        _ = d.settle(FocusRules.order([win("x")]), now: t0)
        let two = FocusRules.order([win("x", z: 0), win("y", z: 1)])
        XCTAssertEqual(d.settle(two, now: t0.addingTimeInterval(0.1)), two)
    }
}
