import XCTest

/// R35: the agent's clock onto the host's take clock.
final class LabClockRulesTests: XCTestCase {
    func testSymmetricPathRecoversTheTrueOffset() throws {
        // The agent's clock is 1 s ahead; 5 ms each way; 0.2 ms of processing (the same case as clock.rs).
        let off: Int64 = 1_000_000
        let t1: UInt64 = 10_000
        let t2 = UInt64(Int64(t1) + 5_000 + off)
        let t3 = t2 + 200
        let t4 = UInt64(Int64(t3) - off + 5_000)
        let s = try XCTUnwrap(LabClockSample.exchange(t1: t1, t2: t2, t3: t3, t4: t4))
        XCTAssertEqual(s.offsetUs, off)
        XCTAssertEqual(s.rttUs, 10_000)
    }

    func testNonsenseExchangesAreRejected() {
        XCTAssertNotNil(LabClockSample.exchange(t1: 100, t2: 10, t3: 20, t4: 150))
        XCTAssertNil(LabClockSample.exchange(t1: 100, t2: 10, t3: 20, t4: 90))   // t4 before t1
        XCTAssertNil(LabClockSample.exchange(t1: 0, t2: 50, t3: 10, t4: 100))    // t3 before t2
        XCTAssertNil(LabClockSample.exchange(t1: 0, t2: 0, t3: 500, t4: 100))    // processing longer than the trip
    }

    func testTheLeastRoundTripSampleWins() {
        var e = LabOffsetEstimator()
        e.add(LabClockSample(offsetUs: 900, rttUs: 40_000), nowHostUs: 1_000_000)
        e.add(LabClockSample(offsetUs: 100, rttUs: 2_000), nowHostUs: 2_000_000)
        e.add(LabClockSample(offsetUs: 500, rttUs: 9_000), nowHostUs: 3_000_000)
        XCTAssertEqual(e.best?.offsetUs, 100)
    }

    func testTheWindowForgetsOldSamples() {
        var e = LabOffsetEstimator()
        e.add(LabClockSample(offsetUs: 1, rttUs: 1), nowHostUs: 0)
        for i in 0..<LabOffsetEstimator.capacity { e.add(LabClockSample(offsetUs: 2, rttUs: 50 + UInt64(i)), nowHostUs: UInt64(i + 1) * 1_000_000) }
        XCTAssertEqual(e.count, LabOffsetEstimator.capacity)
        XCTAssertEqual(e.best?.offsetUs, 2, "the very good first sample has aged out")
    }

    func testNothingIsMappedBeforeTheFirstExchange() {
        let e = LabOffsetEstimator()
        XCTAssertNil(e.offsetUs)
        XCTAssertNil(e.hostSeconds(forAgentUs: 5_000))
    }

    func testAnAgentStampBecomesHostTime() {
        var e = LabOffsetEstimator()
        e.add(LabClockSample(offsetUs: 1_000, rttUs: 10), nowHostUs: 0)
        XCTAssertEqual(e.hostUs(forAgentUs: 5_000), 4_000)
        XCTAssertEqual(try XCTUnwrap(e.hostSeconds(forAgentUs: 2_001_000)), 2.0, accuracy: 1e-9)
    }

    func testARealDriftIsFollowedNoFasterThan200ppm() {
        var e = LabOffsetEstimator()
        e.add(LabClockSample(offsetUs: 0, rttUs: 100), nowHostUs: 0)
        // Ten seconds later the best sample says the clocks are 1 ms apart: the offset may move 2 ms at most in 10 s, so it takes the 1 ms.
        e.add(LabClockSample(offsetUs: 1_000, rttUs: 50), nowHostUs: 10_000_000)
        XCTAssertEqual(e.offsetUs, 1_000)
        // One second later another 1 ms: the creep is limited to 200 us.
        e.add(LabClockSample(offsetUs: 2_000, rttUs: 10), nowHostUs: 11_000_000)
        XCTAssertEqual(e.offsetUs, 1_200)
    }

    func testAStepIsReanchoredNotCrept() {
        var e = LabOffsetEstimator()
        e.add(LabClockSample(offsetUs: 0, rttUs: 100), nowHostUs: 0)
        e.add(LabClockSample(offsetUs: 400_000, rttUs: 10), nowHostUs: 1_000_000)
        XCTAssertEqual(e.offsetUs, 400_000)
    }

    func testPongsMatchTheirPingOnce() throws {
        var t = LabPingTracker()
        let (id, t1) = t.nextPing(nowHostUs: 1_000)
        let s = try XCTUnwrap(t.pong(id: id, t2: 51_000, t3: 51_000, t4: t1 + 20))
        XCTAssertEqual(s.rttUs, 20)
        XCTAssertNil(t.pong(id: id, t2: 0, t3: 0, t4: 0))
        XCTAssertNil(t.pong(id: 99, t2: 0, t3: 0, t4: 0))
    }

    func testPingsAtLeastOncePerSecond() {
        XCTAssertLessThanOrEqual(LabClockRules.pingInterval, 1)
        XCTAssertEqual(LabClockRules.hostMicros(1.5), 1_500_000)
        XCTAssertEqual(LabClockRules.hostMicros(-1), 0)
    }
}
