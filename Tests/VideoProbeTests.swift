#if DEBUG
import XCTest

// Spec: video-subscriptions Probe (PR1 to PR6). The probe's sequencing is pure;
// the SDK side only performs what the runner emits.
final class VideoProbeRunnerTests: XCTestCase {

    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func scenario(_ id: String, _ steps: [ProbeStep]) -> ProbeScenario {
        ProbeScenario(id: id, title: id, steps: steps)
    }

    private func performed(_ commands: [ProbeCommand]) -> [ProbeStep] {
        commands.compactMap { if case .perform(let step, _) = $0 { return step } else { return nil } }
    }

    // Spec: video-subscriptions PR2.1
    func testStartRunsEveryStepUpToTheFirstWait() {
        let size = ProbeSize(width: 400, height: 225)
        var runner = VideoProbeRunner(scenarios: [scenario("P1", [
            .make(.a, size), .setUser(.a), .wait(2), .release(.a),
        ])])
        let out = runner.start(at: t0)
        XCTAssertEqual(out.first, .begin(scenario: "P1", title: "P1"))
        XCTAssertEqual(performed(out), [.make(.a, size), .setUser(.a)])
        XCTAssertEqual(runner.status, .running)
    }

    // Spec: video-subscriptions PR2.1
    func testAWaitHoldsUntilItsTime() {
        var runner = VideoProbeRunner(scenarios: [scenario("P1", [.wait(2), .release(.a)])])
        _ = runner.start(at: t0)
        XCTAssertEqual(performed(runner.tick(at: t0.addingTimeInterval(1.9))), [])
        XCTAssertEqual(performed(runner.tick(at: t0.addingTimeInterval(2.0))), [.release(.a)])
    }

    // Spec: video-subscriptions PR2.1: half-second gaps must be kept, not rounded to a tick.
    func testAShortWaitIsMeasuredFromWhenItBegan() {
        var runner = VideoProbeRunner(scenarios: [scenario("P1", [.wait(0.5), .setUser(.a), .wait(0.5), .setUser(.b)])])
        _ = runner.start(at: t0)
        XCTAssertEqual(performed(runner.tick(at: t0.addingTimeInterval(0.5))), [.setUser(.a)])
        XCTAssertEqual(performed(runner.tick(at: t0.addingTimeInterval(0.9))), [])
        XCTAssertEqual(performed(runner.tick(at: t0.addingTimeInterval(1.0))), [.setUser(.b)])
    }

    // Spec: video-subscriptions PR2.2
    func testAnObserveSamplesEverySecondThenGivesAVerdict() {
        var runner = VideoProbeRunner(scenarios: [scenario("P2", [.note("h333"), .observe([.a], 3)])])
        let first = runner.start(at: t0)
        XCTAssertTrue(first.contains(.sample([.a], label: "P2.h333")))
        XCTAssertEqual(runner.tick(at: t0.addingTimeInterval(0.5)), [])
        XCTAssertEqual(runner.tick(at: t0.addingTimeInterval(1.0)), [.sample([.a], label: "P2.h333")])
        XCTAssertEqual(runner.tick(at: t0.addingTimeInterval(2.0)), [.sample([.a], label: "P2.h333")])
        let end = runner.tick(at: t0.addingTimeInterval(3.0))
        XCTAssertEqual(end.first, .verdict([.a], label: "P2.h333"))
        XCTAssertEqual(end.last, .finished)
    }

    // Spec: video-subscriptions PR2.3
    func testAnAskPausesUntilTheOwnerPressesDone() {
        var runner = VideoProbeRunner(scenarios: [scenario("P7", [.ask("Camera off, please."), .setUser(.a)])])
        _ = runner.start(at: t0)
        XCTAssertEqual(runner.status, .waitingForOwner("Camera off, please."))
        XCTAssertEqual(runner.tick(at: t0.addingTimeInterval(60)), [])
        let out = runner.ownerDone(at: t0.addingTimeInterval(61))
        XCTAssertEqual(performed(out), [.setUser(.a)])
        XCTAssertEqual(runner.status, .finished)
    }

    // Spec: video-subscriptions PR2.4
    func testSkipReleasesEverythingAndStartsTheNextScenarioAfterAQuietGap() {
        var runner = VideoProbeRunner(scenarios: [
            scenario("P1", [.make(.a, ProbeSize(width: 100, height: 100)), .wait(30), .release(.a)]),
            scenario("P2", [.setUser(.b)]),
        ])
        _ = runner.start(at: t0)
        let skipped = runner.skip(at: t0.addingTimeInterval(1))
        XCTAssertEqual(skipped, [.releaseAll(reason: "skipped P1")])
        XCTAssertEqual(runner.tick(at: t0.addingTimeInterval(1 + VideoProbeRunner.quietGap - 0.1)), [])
        let next = runner.tick(at: t0.addingTimeInterval(1 + VideoProbeRunner.quietGap))
        XCTAssertEqual(next.first, .begin(scenario: "P2", title: "P2"))
        XCTAssertEqual(performed(next), [.setUser(.b)])
    }

    // Spec: video-subscriptions PR2.4
    func testSkipWhileTheOwnerIsAskedMovesOnToo() {
        var runner = VideoProbeRunner(scenarios: [scenario("P7", [.ask("Camera off")]), scenario("P8", [.setUser(.a)])])
        _ = runner.start(at: t0)
        _ = runner.skip(at: t0)
        XCTAssertEqual(runner.status, .running)
        XCTAssertEqual(performed(runner.tick(at: t0.addingTimeInterval(VideoProbeRunner.quietGap))), [.setUser(.a)])
    }

    // Spec: video-subscriptions PR2.4
    func testSkippingTheLastScenarioFinishes() {
        var runner = VideoProbeRunner(scenarios: [scenario("P1", [.wait(30)])])
        _ = runner.start(at: t0)
        XCTAssertEqual(runner.skip(at: t0), [.releaseAll(reason: "skipped P1"), .finished])
        XCTAssertEqual(runner.status, .finished)
    }

    // Spec: video-subscriptions PR2.5
    func testStopReleasesEverythingAndNothingRunsAfter() {
        var runner = VideoProbeRunner(scenarios: [scenario("P1", [.wait(1), .setUser(.a)])])
        _ = runner.start(at: t0)
        XCTAssertEqual(runner.stop(at: t0), [.releaseAll(reason: "stopped"), .stopped])
        XCTAssertEqual(runner.status, .stopped)
        XCTAssertEqual(runner.tick(at: t0.addingTimeInterval(5)), [])
        XCTAssertEqual(runner.ownerDone(at: t0.addingTimeInterval(5)), [])
    }

    // Spec: video-subscriptions PR2.6
    func testNothingHappensBeforeStart() {
        var runner = VideoProbeRunner(scenarios: [scenario("P1", [.setUser(.a)])])
        XCTAssertEqual(runner.status, .ready)
        XCTAssertEqual(runner.tick(at: t0), [])
    }

    // Spec: video-subscriptions PR2.6
    func testTheLabelCarriesTheScenarioAndTheCurrentCase() {
        var runner = VideoProbeRunner(scenarios: [scenario("P8", [.note("wait4"), .setUser(.a)])])
        let out = runner.start(at: t0)
        XCTAssertTrue(out.contains(.perform(.setUser(.a), label: "P8.wait4")))
        XCTAssertEqual(runner.progress.scenario, 1)
        XCTAssertEqual(runner.progress.of, 1)
    }

    // Spec: video-subscriptions PR2.6: a new scenario starts with no case label.
    func testANewScenarioStartsWithoutTheLastCase() {
        var runner = VideoProbeRunner(scenarios: [scenario("P1", [.note("g8")]), scenario("P2", [.setUser(.a)])])
        let out = runner.start(at: t0)
        XCTAssertTrue(out.contains(.perform(.setUser(.a), label: "P2")))
    }
}

// Spec: video-subscriptions PR1: the script the owner runs.
final class VideoProbeScriptTests: XCTestCase {

    private let script = VideoProbeScript.scenarios

    // Spec: video-subscriptions PR1.1
    func testTheWholeRunTakesTenToFifteenMinutes() {
        let minutes = VideoProbeScript.estimatedSeconds(script) / 60
        XCTAssertGreaterThanOrEqual(minutes, 10)
        XCTAssertLessThanOrEqual(minutes, 15)
    }

    // Spec: video-subscriptions PR1.2
    func testEveryScenarioReleasesEverySlotItMakes() {
        for scenario in script {
            var live = Set<ProbeSlot>()
            for step in scenario.steps {
                switch step {
                case .make(let slot, _):
                    XCTAssertFalse(live.contains(slot), "\(scenario.id) makes \(slot) twice")
                    live.insert(slot)
                case .release(let slot):
                    XCTAssertTrue(live.contains(slot), "\(scenario.id) releases \(slot) it never made")
                    live.remove(slot)
                case .setUser(let slot), .setResolution(let slot, _), .resize(let slot, _),
                     .subscribe(let slot, _), .show(let slot):
                    XCTAssertTrue(live.contains(slot), "\(scenario.id) uses \(slot) before making it")
                case .observe(let slots, _):
                    XCTAssertTrue(slots.isSubset(of: live), "\(scenario.id) observes a slot that is not made")
                default: break
                }
            }
            XCTAssertEqual(live, [], "\(scenario.id) leaves \(live) behind")
        }
    }

    // Spec: video-subscriptions PR1.3
    func testTheScenariosTheBriefAsksForAreThere() {
        let ids = script.map(\.id)
        XCTAssertEqual(ids, ["P0", "P1", "P2", "P3", "P4", "P5", "P6", "P7", "P8", "P9"])
        let notes = Set(script.flatMap(\.steps).compactMap { if case .note(let n) = $0 { return n } else { return nil } })
        for gap in ["gap8", "gap4", "gap2", "gap1", "gap0.5"] { XCTAssertTrue(notes.contains(gap), gap) }
        for wait in ["wait1", "wait4", "wait8", "wait16"] { XCTAssertTrue(notes.contains(wait), wait) }
        let tiers = Set(script.flatMap(\.steps).compactMap { if case .setResolution(_, let t) = $0 { return t } else { return nil } })
        XCTAssertTrue([ProbeTier.p180, .p360, .p720].allSatisfy(tiers.contains))
    }

    // Spec: video-subscriptions PR1.4: the owner is asked to turn the camera off and on.
    func testTheCameraScenarioAsksTheOwnerTwice() {
        let p7 = script.first { $0.id == "P7" }!
        let asks = p7.steps.filter { if case .ask = $0 { return true } else { return false } }
        XCTAssertGreaterThanOrEqual(asks.count, 2)
    }

    // Spec: video-subscriptions PR1.5: every slot fits the probe window's canvas.
    func testEverySlotFitsTheCanvasSideBySide() {
        for scenario in script {
            var live: [ProbeSlot: ProbeSize] = [:]
            for step in scenario.steps {
                if case .make(let slot, let size) = step { live[slot] = size }
                if case .resize(let slot, let size) = step { live[slot] = size }
                if case .release(let slot) = step { live[slot] = nil }
                let frames = ProbeLayout.frames(live)
                for (slot, frame) in frames {
                    XCTAssertLessThanOrEqual(frame.maxX, ProbeLayout.canvas.width, "\(scenario.id) \(slot)")
                    XCTAssertLessThanOrEqual(frame.maxY, ProbeLayout.canvas.height, "\(scenario.id) \(slot)")
                }
            }
        }
    }

    // Spec: video-subscriptions PR1.5
    func testSlotsNeverOverlap() {
        let frames = ProbeLayout.frames([.a: ProbeSize(width: 290, height: 480), .b: ProbeSize(width: 290, height: 480),
                                         .c: ProbeSize(width: 290, height: 480), .d: ProbeSize(width: 290, height: 480)])
        let all = Array(frames.values)
        for i in all.indices { for j in all.indices where i < j { XCTAssertFalse(all[i].intersects(all[j])) } }
    }

    // Spec: video-subscriptions PR1.5: a 16:9 slot for a given height.
    func testWideSizeIsSixteenByNine() {
        XCTAssertEqual(ProbeSize.wide(height: 333), ProbeSize(width: 592, height: 333))
    }
}

// Spec: video-subscriptions PR3: the drawing signal from our own window's pixels.
final class ProbeDrawJudgeTests: XCTestCase {

    private func flat(_ value: UInt8) -> ProbePixels { ProbePixels(lumas: Array(repeating: value, count: 64)) }
    private func noisy(_ seed: Int) -> ProbePixels {
        ProbePixels(lumas: (0..<64).map { UInt8((($0 * 37 + seed * 11) % 160) + 40) })
    }

    // Spec: video-subscriptions PR3.1
    func testFlatDarkPixelsAreDark() {
        XCTAssertEqual(ProbeDrawJudge.decide([flat(12), flat(12), flat(13)]), .dark)
    }

    // Spec: video-subscriptions PR3.1
    func testAPictureThatChangesIsDrawing() {
        XCTAssertEqual(ProbeDrawJudge.decide([noisy(1), noisy(2), noisy(3)]), .drawing)
    }

    // Spec: video-subscriptions PR3.1: an avatar or a frozen frame has texture but never changes.
    func testATexturedPictureThatNeverChangesIsStill() {
        XCTAssertEqual(ProbeDrawJudge.decide([noisy(5), noisy(5), noisy(5)]), .still)
    }

    // Spec: video-subscriptions PR3.1
    func testOneSampleOrNoneIsUnknown() {
        XCTAssertEqual(ProbeDrawJudge.decide([]), .unknown)
        XCTAssertEqual(ProbeDrawJudge.decide([noisy(1)]), .unknown)
    }

    // Spec: video-subscriptions PR3.2
    func testStatsDescribeThePixels() {
        let p = ProbePixels(lumas: [0, 0, 100, 100])
        XCTAssertEqual(p.mean, 50, accuracy: 0.01)
        XCTAssertEqual(p.spread, 50, accuracy: 0.01)
        XCTAssertEqual(ProbePixels(lumas: [10, 20]).difference(to: ProbePixels(lumas: [14, 20])), 2, accuracy: 0.01)
    }
}
#endif
