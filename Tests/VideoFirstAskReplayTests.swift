import XCTest

/// Every remote element made since 344e42b (2026-11-23 07:36Z) that made a
/// setResolution, from Tests/Fixtures/video-subscriptions/first-asks.json
/// (scripts/extract-video-first-ask-fixtures.py). Times are whole log seconds
/// since the element's `userid`.
/// Spec: docs/specs/video-subscriptions.md E3.12, R2.7, R7.6.
final class VideoFirstAskReplayTests: XCTestCase {
    struct Element {
        var owner: String
        var heightPt: Int?
        var wish: Int?
        var resolution: [(t: Double, code: Int)]
        var refusals: [(t: Double, code: Int)]
    }

    static func fixtures() throws -> [Element] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("Fixtures/video-subscriptions/first-asks.json")
        let root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let list = try XCTUnwrap(root["elements"] as? [[String: Any]])
        func pairs(_ a: Any?) -> [(t: Double, code: Int)] {
            (a as? [[Int]] ?? []).map { (Double($0[0]), $0[1]) }
        }
        return list.map { e in
            Element(owner: e["owner"] as! String, heightPt: e["heightPt"] as? Int, wish: e["wish"] as? Int,
                    resolution: pairs(e["resolution"]), refusals: pairs(e["refusals"]))
        }
    }

    /// E3.12: every refusal since the fix was a code 7 in the same second as a
    /// setResolution that returned 0. None followed a setResolution that failed
    /// at once (1: own video, or an avatar).
    // Spec: video-subscriptions E3.12
    func testEveryRefusalFollowsAnAcceptedSetResolutionInTheSameSecond() throws {
        let elements = try Self.fixtures()
        XCTAssertEqual(elements.count, 48)
        let refusals = elements.flatMap { e in e.refusals.map { (e, $0) } }
        XCTAssertEqual(refusals.count, 17)
        for (e, r) in refusals {
            XCTAssertEqual(r.code, 7)
            XCTAssertTrue(e.resolution.contains { $0.t == r.t && $0.code == 0 }, "\(e.owner) refused at \(r.t)s")
        }
        for e in elements where e.resolution.allSatisfy({ $0.code != 0 }) {
            XCTAssertTrue(e.refusals.isEmpty)
        }
    }

    /// E3.12: the refused setResolutions were asked 0 to 2 s after the userid
    /// (one at 94 s, made in the same second as another element for the same
    /// person, T2 #89/#90). The same request asked again 8 s or more after the
    /// userid was accepted every time.
    // Spec: video-subscriptions E3.12, R2.7
    func testEarlyAsksAreRefusedLateAsksAreNot() throws {
        let elements = try Self.fixtures()
        let refusedAt = elements.flatMap { $0.refusals.map(\.t) }
        XCTAssertEqual(refusedAt.filter { $0 <= 2 }.count, 16)
        XCTAssertEqual(refusedAt.filter { $0 > 2 }, [94])
        let late = elements.flatMap { e in e.resolution.dropFirst().map { r in (r, e.refusals.contains { $0.t == r.t }) } }
        XCTAssertEqual(late.count, 10)
        XCTAssertTrue(late.allSatisfy { $0.0.t >= 8 && !$0.1 }, "asked again at 8 s or later: accepted")
    }

    /// The new rule replayed: whatever the screen's scale and whatever the view's
    /// size (not every line logged it), no element makes a setResolution in the
    /// first `lowerAfter` seconds after its userid, so none of the 16 early
    /// refused requests is made when it was refused.
    // Spec: video-subscriptions R2.7
    func testNewPlanMakesNoEarlySetResolution() throws {
        let elements = try Self.fixtures()
        let t0 = Date(timeIntervalSince1970: 0)
        for e in elements {
            let wish = VideoTier(rawValue: e.wish ?? 720) ?? .p720
            let heights: [Double] = e.heightPt.map { h in [1, 2].map { Double(h) * $0 } } ?? stride(from: 100, through: 2400, by: 50).map { $0 }
            for px in heights {
                let plan = VideoFirstAsk.plan(wish: wish, heightPixels: px, ownVideo: false, userSetAt: t0)
                if case .lower(_, let at) = plan {
                    let when = at.timeIntervalSince(t0)
                    for r in e.refusals where r.t <= 2 { XCTAssertGreaterThan(when, r.t + 0.99, e.owner) }
                }
                XCTAssertLessThanOrEqual(plan.tier, wish, "never above what the budget gave")
                if let level = VideoSizeLevel.of(heightPixels: px).tier { XCTAssertLessThanOrEqual(plan.tier, level, "never above the size") }
            }
        }
    }

    /// The eight refused Active speaker elements on 333 pt tall views (2026-11-25,
    /// 2026-11-26) and the Multi-speaker place on 282x252 pt (2026-11-29): on a 2x
    /// screen the new plan asks nothing after the userid at all.
    // Spec: video-subscriptions R2.7, R5.2
    func testTheReportedWindowsNeedNoSecondRequest() throws {
        let elements = try Self.fixtures()
        let t0 = Date(timeIntervalSince1970: 0)
        let cases = elements.filter { ($0.heightPt == 333 || $0.heightPt == 252) && !$0.refusals.isEmpty }
        XCTAssertEqual(cases.count, 9)
        for e in cases {
            let plan = VideoFirstAsk.plan(wish: VideoTier(rawValue: e.wish!)!, heightPixels: Double(e.heightPt! * 2),
                                          ownVideo: false, userSetAt: t0)
            XCTAssertFalse(plan.pinned, e.owner)
        }
    }
}
