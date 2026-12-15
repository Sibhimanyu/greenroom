import XCTest

final class LiveLevelRulesTests: XCTestCase {
    // Spec: stage-mode S10: a meter with no reading rests; a reading maps across the 50 dB window.
    func testTarget() {
        XCTAssertEqual(LiveLevelRules.target(db: nil), 0)
        XCTAssertEqual(LiveLevelRules.target(db: -.infinity), 0)
        XCTAssertEqual(LiveLevelRules.target(db: -25), 0.5, accuracy: 1e-9)
        XCTAssertEqual(LiveLevelRules.target(db: 0), 1, accuracy: 1e-9)
    }

    // Spec: stage-mode S10: the probe is held while someone reads, and let go once nobody has for the lease.
    func testLease() {
        XCTAssertFalse(LiveLevelRules.probeHeld(now: 10, leaseUntil: nil))
        let end = LiveLevelRules.leaseEnd(readAt: 10)
        XCTAssertTrue(LiveLevelRules.probeHeld(now: 11.9, leaseUntil: end))
        XCTAssertFalse(LiveLevelRules.probeHeld(now: 12.1, leaseUntil: end))
    }
}
