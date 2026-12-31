import XCTest

// Spec: studio-recording R105. The Zoom half of the sound path: callbacks on SDK threads, the microphone route's
// start/stop races and the share's audio sender. No SDK, no meeting, no device: synthetic blocks and fakes.

private final class Counter {
    private let lock = NSLock()
    private var n = 0
    var value: Int { lock.lock(); defer { lock.unlock() }; return n }
    func add(_ k: Int = 1) { lock.lock(); n += k; lock.unlock() }
}

private func pcm(frames: Int, channels: Int = 2) -> [Int16] {
    (0..<(frames * channels)).map { Int16(truncatingIfNeeded: ($0 % 200) * 100 - 10_000) }
}

private func feed(_ block: [Int16], rate: UInt32 = 48_000, channels: UInt32 = 2,
                  into call: (UnsafeRawBufferPointer, UInt32, UInt32) -> Void) {
    block.withUnsafeBytes { call($0, rate, channels) }
}

final class ZoomSoundSafetyRulesTests: XCTestCase {

    // Spec: studio-recording R105.2
    func testABlockOverASecondIsRejectedNotAllocated() {
        let big = [Int16](repeating: 1, count: (MeetingAudioPCM.maxFrames + 1) * 2)
        let result = big.withUnsafeBytes { MeetingAudioPCM.floats(bytes: $0, sampleRate: 48_000, channels: 2) }
        guard case .failure(.tooLong) = result else { return XCTFail("a block over a second must be refused: \(result)") }
        let ok = [Int16](repeating: 1, count: MeetingAudioPCM.maxFrames * 2)
        XCTAssertNoThrow(try ok.withUnsafeBytes { try MeetingAudioPCM.floats(bytes: $0, sampleRate: 48_000, channels: 2).get() })
    }

    // Spec: studio-recording R105.2
    func testAClockNeverReturnsANonFiniteStamp() {
        var clock = MeetingAudioClock()
        XCTAssertEqual(clock.stamp(arrival: 100, frames: 480), 99.99, accuracy: 1e-9)
        for bad in [Double.nan, .infinity, -.infinity] {
            XCTAssertTrue(clock.stamp(arrival: bad, frames: 480).isFinite)
        }
        var fresh = MeetingAudioClock()
        XCTAssertTrue(fresh.stamp(arrival: .nan, frames: 480).isFinite)
        XCTAssertTrue(fresh.stamp(arrival: 5, frames: -10).isFinite, "negative frames count as none")
        // After a bad arrival the clock still follows good ones.
        XCTAssertEqual(clock.stamp(arrival: 100.02, frames: 480), 100.0, accuracy: 0.02)
    }

    // Spec: studio-recording R105.2
    func testPerPersonClocksStayBounded() {
        var clocks = SharedSoundClocks()
        for id in 0..<10_000 { _ = clocks.stamp(userID: UInt32(id), arrival: Double(id), frames: 480) }
        XCTAssertLessThanOrEqual(clocks.count, SharedSoundClocks.limit)
        XCTAssertFalse(clocks.stamp(userID: 9_999, arrival: 1, frames: 480).isFirst, "a person still talking keeps a clock")
    }

    // Spec: studio-recording R105.2
    func testAMicrophoneNaNIsSilenceNotFullScale() {
        let out = ShareDeliveryRules.mix(mic: [.nan, 0.5, .infinity], share: [0.1, .nan])
        XCTAssertEqual(out[0], 0, "NaN in the microphone is silence")
        XCTAssertEqual(out[1], 0, "NaN from the shared sound is silence")
        XCTAssertEqual(out[2], 1, "infinity clips")
        XCTAssertEqual(ShareDeliveryRules.mix(mic: [.nan], share: []), [0])
    }

    // Spec: studio-recording R105.2
    func testAnyFloatBecomesValidInt16() {
        let bytes = OwnSharedSoundRules.int16Bytes([.nan, .infinity, -.infinity, 2, -2, 0.5, 1e30])
        XCTAssertEqual(bytes.count, 6 * 2, "a trailing half frame is dropped")
    }

    // Spec: studio-recording R105.4
    func testShareAudioSenderIsOnlyKeptWhileArmed() {
        final class Fake {}
        var slot = ShareAudioSenderSlot<Fake>()
        XCTAssertFalse(slot.offer(Fake()), "a late sender before any channel is refused")
        slot.arm()
        XCTAssertFalse(slot.offer(nil))
        XCTAssertTrue(slot.offer(Fake()))
        XCTAssertNotNil(slot.sender)
        slot.withdraw()
        XCTAssertNil(slot.sender)
        XCTAssertTrue(slot.offer(Fake()))
        slot.disarm()
        XCTAssertNil(slot.sender)
        XCTAssertFalse(slot.offer(Fake()), "Zoom offering after the channel ended is refused")
    }
}

final class MeetingAudioIntakeTests: XCTestCase {
    private func mixed(_ intake: MeetingAudioIntake, _ block: [Int16], rate: UInt32 = 48_000, channels: UInt32 = 2, at t: Double = 10) {
        feed(block, rate: rate, channels: channels) { intake.mixed(bytes: $0, sampleRate: $1, channels: $2, arrival: t) }
    }

    // Spec: studio-recording R105.1
    func testCallbacksBeforeBeginAndAfterEndAreDropped() {
        let intake = MeetingAudioIntake()
        let got = Counter()
        intake.onSamples = { _, _ in got.add() }
        mixed(intake, pcm(frames: 480))
        XCTAssertEqual(got.value, 0, "not running yet")
        intake.begin(localUserID: nil)
        mixed(intake, pcm(frames: 480))
        XCTAssertEqual(got.value, 1)
        intake.end()
        mixed(intake, pcm(frames: 480))
        feed(pcm(frames: 480)) { intake.oneWay(userID: 1, bytes: $0, sampleRate: $1, channels: $2, arrival: 1) }
        feed(pcm(frames: 480)) { _ = intake.shared(userID: 1, bytes: $0, sampleRate: $1, channels: $2, arrival: 1) }
        XCTAssertEqual(got.value, 1, "after end() nothing is delivered")
    }

    // Spec: studio-recording R105.1
    func testABadFormatIsReportedOncePerStartAndNeverStamped() {
        let intake = MeetingAudioIntake()
        let reports = Counter(), samples = Counter()
        intake.onUnusable = { _ in reports.add() }
        intake.onSamples = { _, _ in samples.add() }
        intake.begin(localUserID: nil)
        for _ in 0..<5 { mixed(intake, pcm(frames: 480), rate: 16_000) }
        XCTAssertEqual(reports.value, 1)
        XCTAssertEqual(samples.value, 0)
        intake.begin(localUserID: nil)
        mixed(intake, pcm(frames: 480), rate: 16_000)
        XCTAssertEqual(reports.value, 2, "a new start reports again")
    }

    // Spec: studio-recording R105.1
    func testOnlyOtherPeoplesVoicesAndShares() {
        let intake = MeetingAudioIntake()
        let voices = Counter(), shares = Counter()
        intake.onVoiceSamples = { id, _, _ in XCTAssertEqual(id, 7); voices.add() }
        intake.onShareSamples = { id, _, _ in XCTAssertEqual(id, 7); shares.add() }
        intake.begin(localUserID: 1)
        for id: UInt32 in [1, 7] {
            feed(pcm(frames: 480)) { intake.oneWay(userID: id, bytes: $0, sampleRate: $1, channels: $2, arrival: 5) }
            feed(pcm(frames: 480)) { _ = intake.shared(userID: id, bytes: $0, sampleRate: $1, channels: $2, arrival: 5) }
        }
        XCTAssertEqual(voices.value, 1)
        XCTAssertEqual(shares.value, 1)
    }

    // Spec: studio-recording R105.1
    func testAHandlerMayEndTheIntakeAndSwapHandlersFromInsideACallback() {
        // The handler is called outside the lock: calling back into the intake from it must not deadlock.
        let intake = MeetingAudioIntake()
        let got = Counter()
        intake.onSamples = { [unowned intake] _, _ in
            got.add(); intake.onSamples = nil; intake.end()
        }
        intake.begin(localUserID: nil)
        mixed(intake, pcm(frames: 480))
        mixed(intake, pcm(frames: 480))
        XCTAssertEqual(got.value, 1)
    }

    // Spec: studio-recording R105.1
    func testNonFiniteArrivalNeverReachesAHandler() {
        let intake = MeetingAudioIntake()
        let stamps = Counter()
        intake.onSamples = { _, t in if !t.isFinite { stamps.add() } }
        intake.begin(localUserID: nil)
        for t in [Double.nan, .infinity, -.infinity] { mixed(intake, pcm(frames: 480), at: t) }
        XCTAssertEqual(stamps.value, 0)
    }
}

final class OwnSoundMicWatchTests: XCTestCase {
    private typealias W = OwnSoundMicWatch

    // Spec: studio-recording R105.6
    func testZoomsMicrophoneIsNotTouchedBeforeTheOwnerIsInTheAudio() {
        var w = W()
        for t in 0..<60 { XCTAssertEqual(w.step(now: Double(t), inAudio: false, muted: false, route: .off, sentRecently: false), .none) }
        XCTAssertEqual(w.step(now: 60, inAudio: true, muted: false, route: .off, sentRecently: false), .install)
        XCTAssertEqual(w.step(now: 60.5, inAudio: true, muted: false, route: .starting, sentRecently: false), .none)
    }

    // Spec: studio-recording R105.6
    func testNoVoiceReachingZoomGivesItsMicrophoneBackOnce() {
        var w = W()
        XCTAssertEqual(w.step(now: 0, inAudio: true, muted: false, route: .on, sentRecently: false), .none)
        XCTAssertEqual(w.step(now: 2.5, inAudio: true, muted: false, route: .on, sentRecently: false), .none)
        XCTAssertEqual(w.step(now: 3, inAudio: true, muted: false, route: .on, sentRecently: false), .giveUp)
        XCTAssertEqual(w.step(now: 4, inAudio: true, muted: false, route: .off, sentRecently: false), .none, "no loop of tries")
    }

    // Spec: studio-recording R105.6
    func testMutedOrSendingIsNotSilence() {
        var w = W()
        for t in 0..<60 { XCTAssertEqual(w.step(now: Double(t), inAudio: true, muted: true, route: .on, sentRecently: false), .none) }
        XCTAssertEqual(w.step(now: 60, inAudio: true, muted: false, route: .on, sentRecently: false), .none, "the wait starts at the unmute")
        XCTAssertEqual(w.step(now: 62, inAudio: true, muted: false, route: .on, sentRecently: true), .none)
        XCTAssertEqual(w.step(now: 64, inAudio: true, muted: false, route: .on, sentRecently: false), .none, "sound got through: a new wait")
        XCTAssertEqual(w.step(now: 67, inAudio: true, muted: false, route: .on, sentRecently: false), .giveUp)
    }

    // Spec: studio-recording R105.6
    func testAReconnectTakesItOutAndPutsItInAfterTheNextJoin() {
        var w = W()
        XCTAssertEqual(w.step(now: 0, inAudio: false, muted: false, route: .on, sentRecently: false), .none, "a blink is not a reconnect")
        XCTAssertEqual(w.step(now: 1, inAudio: true, muted: false, route: .on, sentRecently: true), .none)
        XCTAssertEqual(w.step(now: 5, inAudio: false, muted: false, route: .on, sentRecently: false), .none)
        XCTAssertEqual(w.step(now: 7, inAudio: false, muted: false, route: .on, sentRecently: false), .takeOut)
        XCTAssertEqual(w.step(now: 8, inAudio: false, muted: false, route: .off, sentRecently: false), .none)
        XCTAssertEqual(w.step(now: 9, inAudio: true, muted: false, route: .off, sentRecently: false), .install)
    }

    // Spec: studio-recording R105.6
    func testInARoomItGoesInOnlyOnceTheAudioHasSettled() {
        var w = W(terms: .init(settle: W.roomSettle))
        XCTAssertEqual(w.step(now: 10, inAudio: true, muted: false, route: .off, sentRecently: false), .waitToSettle)
        XCTAssertEqual(w.step(now: 11, inAudio: true, muted: false, route: .off, sentRecently: false), .none, "said once")
        XCTAssertEqual(w.step(now: 11.5, inAudio: true, muted: false, route: .off, sentRecently: false), .install)
    }

    // Spec: studio-recording R105.6
    func testLeavingTheAudioStartsTheSettlingAgain() {
        var w = W(terms: .init(settle: W.roomSettle))
        _ = w.step(now: 0, inAudio: true, muted: false, route: .off, sentRecently: false)
        XCTAssertEqual(w.step(now: 1, inAudio: false, muted: false, route: .off, sentRecently: false), .none)
        XCTAssertEqual(w.step(now: 2, inAudio: true, muted: false, route: .off, sentRecently: false), .waitToSettle)
        XCTAssertEqual(w.step(now: 3, inAudio: true, muted: false, route: .off, sentRecently: false), .none)
        XCTAssertEqual(w.step(now: 3.5, inAudio: true, muted: false, route: .off, sentRecently: false), .install)
    }

    // Spec: studio-recording R105.6
    func testARetryGivesUpSoonerWhileZoomHasNotAsked() {
        var w = W(terms: .init(unaskedLimit: 1.5))
        XCTAssertEqual(w.step(now: 0, inAudio: true, muted: false, route: .on, sentRecently: false), .none)
        XCTAssertEqual(w.step(now: 1.5, inAudio: true, muted: false, route: .on, sentRecently: false), .giveUp)
    }

    // Spec: studio-recording R105.6
    func testOnceZoomHasAskedItIsSaidOnceAndTheLongWaitStands() {
        var w = W(terms: .init(unaskedLimit: 1.5))
        XCTAssertEqual(w.step(now: 0, inAudio: true, muted: false, route: .on, sentRecently: false, asked: true), .heard)
        XCTAssertEqual(w.step(now: 1, inAudio: true, muted: false, route: .on, sentRecently: false, asked: true), .none)
        XCTAssertEqual(w.step(now: 3, inAudio: true, muted: false, route: .on, sentRecently: false, asked: true), .none, "a reading being remade")
        XCTAssertEqual(w.step(now: 4, inAudio: true, muted: false, route: .on, sentRecently: false, asked: true), .giveUp)
    }

    // Spec: studio-recording R105.6
    func testAFailedStartIsNotTriedAgain() {
        var w = W()
        w.fail()
        XCTAssertEqual(w.step(now: 0, inAudio: true, muted: false, route: .off, sentRecently: false), .none)
    }
}

final class OwnSoundMicTests: XCTestCase {
    // Spec: studio-recording R105.3
    func testLifecycleGenerationsMakeOlderAnswersStale() {
        var l = SoundTapLifecycle()
        guard case .start(let first) = l.begin() else { return XCTFail() }
        XCTAssertEqual(l.begin(), .joinStarting)
        l.stop()
        XCTAssertEqual(l.finish(generation: first, ok: true), .stale, "an answer after a stop is ignored")
        XCTAssertFalse(l.isCurrent(first))
        guard case .start(let second) = l.begin() else { return XCTFail() }
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(l.finish(generation: first, ok: true), .stale, "the old tap cannot answer for the new start")
        XCTAssertEqual(l.finish(generation: second, ok: true), .running)
        XCTAssertEqual(l.begin(), .alreadyRunning)
        l.stop()
        XCTAssertEqual(l.begin(), .start(generation: second + 2))
        XCTAssertEqual(l.finish(generation: second + 2, ok: false), .failed)
        XCTAssertEqual(l.phase, .idle)
    }

    // Spec: studio-recording R105.3
    func testASecondStartJoinsTheFirstAndBothAreAnsweredTogether() {
        let core = OwnSoundMicCore()
        var answers: [Bool] = []
        guard case .begin(let g) = core.start(completion: { answers.append($0) }) else { return XCTFail() }
        guard case .joined = core.start(completion: { answers.append($0) }) else { return XCTFail("must wait for the tap") }
        XCTAssertEqual(core.phase, .starting)
        let result = core.finish(generation: g, ok: true)
        XCTAssertTrue(result.live)
        result.waiters.forEach { $0(true) }
        XCTAssertEqual(answers, [true, true])
        guard case .answered = core.start(completion: { _ in }) else { return XCTFail() }
    }

    // Spec: studio-recording R105.3
    func testAStopBeforeTheAnswerDropsEveryone() {
        let core = OwnSoundMicCore()
        var called = false
        guard case .begin(let g) = core.start(completion: { _ in called = true }) else { return XCTFail() }
        core.stop()
        let result = core.finish(generation: g, ok: true)
        XCTAssertFalse(result.live)
        XCTAssertTrue(result.waiters.isEmpty)
        XCTAssertFalse(called)
        XCTAssertEqual(core.phase, .idle)
    }

    // Spec: studio-recording R105.3
    func testBlocksOnlyFlowForTheCurrentTapWhileZoomAsks() {
        let core = OwnSoundMicCore()
        guard case .begin(let g) = core.start(completion: { _ in }) else { return XCTFail() }
        _ = core.finish(generation: g, ok: true)
        let mic = [Float](repeating: 0.1, count: 960)
        XCTAssertNil(core.block(mic: mic, generation: g), "Zoom has not asked for the microphone")
        core.setSending(true)
        core.push([Float](repeating: 0.2, count: 960))
        let data = core.block(mic: mic, generation: g)
        XCTAssertEqual(data?.count, 960 * 2)
        XCTAssertNil(core.block(mic: mic, generation: g &+ 1), "a block from another tap is dropped")
        core.stop()
        XCTAssertNil(core.block(mic: mic, generation: g), "nothing flows after a stop")
        XCTAssertEqual(core.ringCount, 0)
    }

    // Spec: studio-recording R105.3
    func testRingNeverHoldsMoreThanItsLimit() {
        let core = OwnSoundMicCore()
        for _ in 0..<2_000 { core.push([Float](repeating: 0.1, count: 960)) }
        XCTAssertLessThanOrEqual(core.ringCount, ShareSoundRing.limit)
        core.push([Float](repeating: 0.1, count: ShareSoundRing.limit * 5))
        XCTAssertLessThanOrEqual(core.ringCount, ShareSoundRing.limit)
    }
}

/// About an hour of synthetic sound through the Zoom half's real cores from five threads, on 512 KB stacks.
final class ZoomSoundSoakTests: XCTestCase {
    // Spec: studio-recording R105.5
    func testAnHourOfZoomSoundFromManyThreadsNeitherCrashesNorGrows() {
        let started = Date()
        let intake = MeetingAudioIntake()
        let core = OwnSoundMicCore()
        let delivered = Counter(), voices = Counter(), shares = Counter(), mic = Counter()
        let maxRing = Counter()
        let blocks = 60_000           // 10 ms each: 10 minutes of the mixed stream; with the voices, the share and the mic, about an hour of sound in all
        let samples = pcm(frames: 480)
        let mixedSet: ([Float], Double) -> Void = { s, t in precondition(t.isFinite && s.count == 960); delivered.add() }
        intake.onSamples = mixedSet
        intake.onVoiceSamples = { _, _, _ in voices.add() }
        intake.onShareSamples = { _, _, _ in shares.add() }
        intake.begin(localUserID: 1)
        guard case .begin(let g) = core.start(completion: { _ in }) else { return XCTFail() }
        _ = core.finish(generation: g, ok: true)
        core.setSending(true)

        let group = DispatchGroup()
        func run(_ body: @escaping () -> Void) {
            group.enter()
            let t = Thread { body(); group.leave() }
            t.stackSize = 512 * 1024
            t.start()
        }
        // SDK thread 1: the mixed stream.
        run {
            for i in 0..<blocks { feed(samples) { intake.mixed(bytes: $0, sampleRate: $1, channels: $2, arrival: 100 + Double(i) * 0.01) } }
        }
        // SDK thread 2: four people's own streams (the host's id 1 is skipped).
        run {
            for i in 0..<(blocks / 2) {
                for id: UInt32 in 1...5 {
                    feed(samples) { intake.oneWay(userID: id, bytes: $0, sampleRate: $1, channels: $2, arrival: 100 + Double(i) * 0.01) }
                }
            }
        }
        // SDK thread 3: someone's shared sound, with a few people coming and going.
        run {
            for i in 0..<(blocks / 2) {
                feed(samples) { _ = intake.shared(userID: UInt32(2 + i % 700), bytes: $0, sampleRate: $1, channels: $2, arrival: 100 + Double(i) * 0.01) }
            }
        }
        // The sound router's queue and the microphone's queue.
        let share = [Float](repeating: 0.05, count: 960)
        run { for _ in 0..<blocks { core.push(share) } }
        run {
            let micBlock = [Float](repeating: 0.1, count: 960)
            for i in 0..<blocks {
                if core.block(mic: micBlock, generation: g) != nil { mic.add() }
                if i % 1_000 == 0 { maxRing.add(core.ringCount <= ShareSoundRing.limit ? 0 : 1) }
            }
        }
        // Main-ish: the meeting changes under the callbacks (handlers swapped, the feed restarted, the route stopped and remade).
        run {
            var gen = g
            for i in 0..<400 {
                intake.onSamples = i % 2 == 0 ? mixedSet : nil
                intake.onVoiceSamples = i % 3 == 0 ? nil : { _, _, _ in voices.add() }
                if i % 10 == 0 { intake.end(); intake.begin(localUserID: 1) }
                if i % 50 == 0 {
                    core.stop()
                    if case .begin(let next) = core.start(completion: { _ in }) { gen = next; _ = core.finish(generation: next, ok: true); core.setSending(true) }
                }
                usleep(500)
            }
            _ = gen
            intake.onSamples = mixedSet
        }
        XCTAssertEqual(group.wait(timeout: .now() + 60), .success, "the soak finished")
        XCTAssertEqual(maxRing.value, 0, "the ring never passed its limit")
        XCTAssertLessThanOrEqual(core.ringCount, ShareSoundRing.limit)
        XCTAssertGreaterThan(delivered.value, 0)
        // The soak proves no crash and no growth; its speed depends on how busy the Mac is (24 s at a load of 30 on
        // 2026-12-15), so the clock only catches a hang, within the 60 s wait above.
        XCTAssertLessThan(Date().timeIntervalSince(started), 60, "an hour of sound without a hang")
    }
}
