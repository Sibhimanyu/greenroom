//
//  LabHeatLiveRulesTests.swift
//
//  The maps that move: so far, last N seconds, and the live machine's buffer.
//
import XCTest

final class LabHeatLiveRulesTests: XCTestCase {
    private let clicks = [500, 1500, 6200, 12_000].map { LabPointerClick(t: $0, x: 0.5, y: 0.5, button: "left") }

    func testSoFarAccumulatesUpToThePlayhead() {
        let timeline = LabHeatTimeline(LabHeatTimeline.clicks(clicks))
        XCTAssertEqual(timeline.points(.soFar, nowMs: 0).count, 0)
        XCTAssertEqual(timeline.points(.soFar, nowMs: 1499).count, 1, "nothing from later in the same second")
        XCTAssertEqual(timeline.points(.soFar, nowMs: 1500).count, 2)
        XCTAssertEqual(timeline.points(.soFar, nowMs: 60_000).count, 4)
    }

    func testTheRollingWindowDropsWhatIsOlder() {
        let timeline = LabHeatTimeline(LabHeatTimeline.clicks(clicks))
        XCTAssertEqual(timeline.points(.last(seconds: 5), nowMs: 6200).count, 2)       // 1500 and 6200
        XCTAssertEqual(timeline.points(.last(seconds: 5), nowMs: 6501).count, 1)
        XCTAssertEqual(timeline.points(.last(seconds: 10), nowMs: 12_000).count, 2)
        XCTAssertEqual(timeline.points(.last(seconds: 30), nowMs: 12_000).count, 4)
        XCTAssertEqual(timeline.points(.last(seconds: 5), nowMs: 90_000).count, 0)
        XCTAssertTrue(LabHeatTimeline().points(.soFar, nowMs: 5).isEmpty)
    }

    func testAHeldPositionWeighsTheTimeUpToThePlayhead() {
        let held = LabHeatTimeline.held([.init(t: 0, x: 0.1, y: 0.1), .init(t: 10_000, x: 0.2, y: 0.2)])
        XCTAssertEqual(held[0].durationMs, LabHeatmapRules.dwellCapMs)
        let timeline = LabHeatTimeline(held)
        XCTAssertEqual(timeline.points(.soFar, nowMs: 500).map(\.weight), [0.5])
        XCTAssertEqual(timeline.points(.soFar, nowMs: 9000).map(\.weight), [2.0])
    }

    func testTheLiveBufferKeepsFiveMinutesOrTheRecording() {
        var live = LabLiveHeat()
        live.click(atMs: 1000, x: 0.5, y: 0.5)
        live.click(atMs: 200_000, x: 0.5, y: 0.5)
        live.click(atMs: 500_000, x: 0.5, y: 0.5)
        XCTAssertEqual(live.points(.clicks, nowMs: 500_000, recordingSinceMs: nil).count, 2, "the last five minutes")
        XCTAssertEqual(live.points(.clicks, nowMs: 500_000, recordingSinceMs: 400_000).count, 1, "this recording only")
        XCTAssertEqual(live.points(.clicks, nowMs: 500_000, recordingSinceMs: 500).count, 3, "a long recording, all of it")
        var recording = live
        recording.trim(nowMs: 500_000, recordingSinceMs: 500)
        XCTAssertEqual(recording.clicks.count, 3)
        recording.trim(nowMs: 500_000, recordingSinceMs: 400_000)
        XCTAssertEqual(recording.clicks.count, 2, "a short recording leaves the five minutes for afterwards")
        live.trim(nowMs: 500_000, recordingSinceMs: nil)
        XCTAssertEqual(live.clicks.map(\.t), [200_000, 500_000])
    }

    func testThePointerIsSampledTenTimesASecond() {
        var live = LabLiveHeat()
        for t in stride(from: 0, to: 1000, by: 20) { live.pointer(atMs: t, x: 0.5, y: 0.5) }
        XCTAssertEqual(live.pointer.count, 10)
        live.pointer(atMs: 2000, x: .nan, y: 0)
        XCTAssertEqual(live.pointer.count, 10)
        XCTAssertTrue(live.points(.off, nowMs: 1000, recordingSinceMs: nil).isEmpty)
    }
}
