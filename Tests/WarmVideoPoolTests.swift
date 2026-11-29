import XCTest

/// Elements a closed window gave back, kept warm for a minute.
/// Spec: docs/specs/video-subscriptions.md R12.
final class WarmVideoPoolTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 2_000_000)
    private func at(_ s: TimeInterval) -> Date { t0.addingTimeInterval(s) }
    private func entry(_ h: Int, user: UInt32, _ tier: VideoTier, free: Bool = false, at s: TimeInterval = 0) -> WarmVideoEntry<Int> {
        WarmVideoEntry(handle: h, user: user, tier: tier, free: free, parkedAt: at(s))
    }

    /// Reopening the window: the same person at the same tier is handed back.
    // Spec: video-subscriptions R12.2
    func testReopenReusesTheSameTier() {
        var pool = WarmVideoPool<Int>()
        XCTAssertEqual(pool.park(entry(1, user: 7, .p360)), [])
        XCTAssertEqual(pool.take(user: 7, tier: .p360, at: at(30))?.handle, 1)
        XCTAssertTrue(pool.isEmpty, "taken once")
        XCTAssertNil(pool.take(user: 7, tier: .p360, at: at(31)))
    }

    /// Another window showing the same person reuses it when the tier matches,
    /// and never when it would need a tier change (R5.4).
    // Spec: video-subscriptions R12.2, R5.4
    func testOtherTierIsNotReused() {
        var pool = WarmVideoPool<Int>()
        _ = pool.park(entry(1, user: 7, .p360))
        XCTAssertNil(pool.take(user: 7, tier: .p720, at: at(1)))
        XCTAssertNil(pool.take(user: 7, tier: .p180, at: at(1)))
        XCTAssertNil(pool.take(user: 8, tier: .p360, at: at(1)))
        XCTAssertEqual(pool.take(user: 7, tier: .p360, at: at(1))?.handle, 1)
    }

    // Spec: video-subscriptions R12.3
    func testKeptForAMinuteThenReleased() {
        var pool = WarmVideoPool<Int>()
        _ = pool.park(entry(1, user: 7, .p360, at: 0))
        _ = pool.park(entry(2, user: 8, .p180, at: 30))
        XCTAssertEqual(pool.expire(at: at(59.9)), [])
        XCTAssertNil(pool.take(user: 7, tier: .p360, at: at(60)), "never handed out once expired")
        XCTAssertEqual(pool.expire(at: at(60)), [1])
        XCTAssertEqual(pool.expire(at: at(90)), [2])
        XCTAssertTrue(pool.isEmpty)
    }

    // Spec: video-subscriptions R12.3
    func testCapReleasesTheOldest() {
        var pool = WarmVideoPool<Int>()
        for h in 0..<WarmVideo.maxEntries { XCTAssertEqual(pool.park(entry(h, user: UInt32(h), .p180, at: Double(h))), []) }
        XCTAssertEqual(pool.park(entry(99, user: 99, .p180, at: 10)), [0])
        XCTAssertEqual(pool.entries.count, WarmVideo.maxEntries)
    }

    // Spec: video-subscriptions R12.1
    func testRefusedWhileWarmIsForgotten() {
        var pool = WarmVideoPool<Int>()
        _ = pool.park(entry(1, user: 7, .p360))
        XCTAssertTrue(pool.remove(1))
        XCTAssertFalse(pool.remove(1))
        XCTAssertNil(pool.take(user: 7, tier: .p360, at: at(1)))
    }

    // Spec: video-subscriptions R12.3
    func testPeopleWhoLeftAndTheMeetingEnd() {
        var pool = WarmVideoPool<Int>()
        _ = pool.park(entry(1, user: 7, .p360))
        _ = pool.park(entry(2, user: 8, .p180))
        XCTAssertEqual(pool.drop(usersNotIn: [8]), [1])
        XCTAssertEqual(pool.drain(), [2])
        XCTAssertTrue(pool.isEmpty)
    }

    /// Warm elements count against the budget; your own picture never does.
    // Spec: video-subscriptions R12.4, R5.1
    func testWarmCountsAgainstTheBudgetOwnVideoFree() {
        var pool = WarmVideoPool<Int>()
        _ = pool.park(entry(1, user: 7, .p720))
        _ = pool.park(entry(2, user: 8, .p180))
        _ = pool.park(entry(3, user: 1, .p360, free: true))
        XCTAssertEqual(pool.usage, VideoUsage([.p720: 1, .p180: 1]))
    }

    /// Budget pressure: a live place that would get less because of warm
    /// elements makes the oldest warm ones go, and only as many as needed.
    // Spec: video-subscriptions R12.4
    func testBudgetPressureEvictsTheOldestFirst() {
        var pool = WarmVideoPool<Int>()
        _ = pool.park(entry(1, user: 7, .p720, at: 0))
        _ = pool.park(entry(2, user: 8, .p720, at: 5))
        let live = [VideoRequest(key: "activeSpeaker/stage", priority: 10, wanted: .p720, floor: .p360, current: nil)]
        XCTAssertEqual(pool.evictions(for: live, external: VideoUsage()), [1])
        XCTAssertEqual(pool.entries.map(\.handle), [2])
    }

    // Spec: video-subscriptions R12.4
    func testNoPressureNoEviction() {
        var pool = WarmVideoPool<Int>()
        _ = pool.park(entry(1, user: 7, .p720))
        _ = pool.park(entry(2, user: 8, .p180))
        let live = [VideoRequest(key: "activeSpeaker/stage", priority: 10, wanted: .p720, floor: .p360, current: nil),
                    VideoRequest(key: "gallery/user(9)", priority: 50, wanted: .p180, floor: .p90, current: nil)]
        XCTAssertEqual(pool.evictions(for: live, external: VideoUsage()), [])
        XCTAssertEqual(pool.entries.count, 2)
    }

    /// The Meeting window's stage already holds one 720p: one warm 720p leaves
    /// a live 720p place with nothing, so it goes.
    // Spec: video-subscriptions R12.4
    func testExternalUsageIsCounted() {
        var pool = WarmVideoPool<Int>()
        _ = pool.park(entry(1, user: 7, .p720))
        _ = pool.park(entry(2, user: 7, .p360, free: true))
        let live = [VideoRequest(key: "spotlight/stage", priority: 11, wanted: .p720, floor: .p360, current: nil)]
        XCTAssertEqual(pool.evictions(for: live, external: VideoUsage([.p720: 1])), [1])
        XCTAssertEqual(pool.entries.map(\.handle), [2], "own video never hinders anyone")
    }
}
