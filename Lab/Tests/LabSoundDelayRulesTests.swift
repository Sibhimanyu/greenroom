//
//  LabSoundDelayRulesTests.swift
//
//  CR50 with made-up queues: no sound is played and no microphone opened.
//
import XCTest

final class LabSoundDelayRulesTests: XCTestCase {
    private func act(_ q: inout LabLiveQueue, _ queued: Double, silent: Bool = false, dry: Double = 0, at now: Double) -> LabLiveQueue.Act {
        q.arrive(queuedMs: queued, blockMs: 20, silent: silent, drySince: dry, now: now)
    }

    func testSilenceIsLeftOutFirstThenTalkIsShortened() {
        var q = LabLiveQueue()
        XCTAssertEqual(act(&q, 40, silent: true, at: 0), .play, "under the target nothing is left out")
        XCTAssertEqual(act(&q, 60, silent: true, at: 0.02), .skip)
        XCTAssertEqual(act(&q, 80, at: 0.04), .play, "talk a little over the target plays as it is")
        XCTAssertEqual(act(&q, 120, at: 0.06), .trim(ms: 5))
        XCTAssertEqual(act(&q, 240, at: 0.08), .drop)
    }

    /// A hiccup leaves 300 ms waiting; blocks keep coming and 20 ms of each is played. It comes back under the target.
    func testABacklogNeverStays() {
        var q = LabLiveQueue()
        var queued = 300.0, now = 0.0
        for i in 0..<200 {
            switch act(&q, queued, silent: i % 4 == 0, at: now) {
            case .play: queued += 20
            case .trim(let ms): queued += 20 - ms
            case .skip, .drop: break
            }
            queued = max(0, queued - 20)
            now += 0.02
        }
        XCTAssertLessThanOrEqual(queued, LabLiveQueue.small + LabLiveQueue.slack)
    }

    func testABadNetworkRaisesTheTargetToAtMost120AndItComesDownAgain() {
        var q = LabLiveQueue()
        _ = act(&q, 0, at: 0)
        for i in 1...6 { _ = act(&q, 0, dry: 0.1, at: Double(i) * 0.1) }
        XCTAssertEqual(q.target, LabLiveQueue.most)
        var now = 0.6
        while now < 25 { _ = act(&q, 20, at: now); now += 0.02 }
        XCTAssertEqual(q.target, LabLiveQueue.small)
        _ = act(&q, 0, dry: 10, at: 100)
        XCTAssertEqual(q.target, LabLiveQueue.small, "a pause between sentences is not a bad network")
    }

    func testShorteningKeepsBothEnds() {
        let block = (0..<960).map { Float($0) / 960 }
        let out = LabLiveQueue.shortened(block, by: 240)
        XCTAssertEqual(out.count, 720)
        XCTAssertEqual(out.first, block.first)
        XCTAssertEqual(out.last!, block.last!, accuracy: 0.0001)
        XCTAssertEqual(LabLiveQueue.shortened(block, by: 0), block)
        XCTAssertEqual(LabLiveQueue.shortened([1, 2], by: 5), [1, 2])
    }

    func testTheLogSaysEachStageAsNumbers() {
        XCTAssertEqual(LabSoundDelayRules.line(arriveMs: 41.6, queueMs: 60, outputMs: nil, skipped: 2, trimmed: 0, dropped: 0),
                       "sound delay: arrive=42 queue=60 output=? ms, skipped=2 trimmed=0 dropped=0")
        XCTAssertEqual(LabSoundDelayRules.total(arriveMs: 40, queueMs: 60, outputMs: 12), 112)
        XCTAssertNil(LabSoundDelayRules.total(arriveMs: nil, queueMs: 60, outputMs: 12))
    }
}
