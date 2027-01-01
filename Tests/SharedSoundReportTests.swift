import XCTest

/// The shared screen\u{2019}s sound: counted at both ends, said in the log, and a fault when none of it reaches the call.
final class SharedSoundReportTests: XCTestCase {

    private func window(captured: Float? = 0.5, handed: Float? = 0.5) -> SharedSoundMeter.Window {
        var w = SharedSoundMeter.Window()
        if let captured { w.captured = .init(blocks: 25, peak: captured) }
        if let handed { w.handed = .init(blocks: 50, peak: handed) }
        return w
    }

    private let sharing = SharedSoundReport.Facts(sharing: true, expected: true)

    /// Looks twice a second from `from` for `seconds`; what was said and how often a retry was asked.
    @discardableResult
    private func run(_ report: inout SharedSoundReport, _ w: SharedSoundMeter.Window, _ facts: SharedSoundReport.Facts,
                     from: Double = 0, seconds: Double) -> (lines: [String], retries: Int) {
        var lines: [String] = [], retries = 0
        for t in stride(from: from, to: from + seconds, by: 0.5) {
            let answer = report.look(w, facts, now: t)
            if let line = answer.line { lines.append(line) }
            if answer.retry { retries += 1 }
        }
        return (lines, retries)
    }

    func testTheMeterCountsBlocksAndTheLoudestAndStartsAgain() {
        let meter = SharedSoundMeter()
        meter.captured([0.1, -0.4])
        meter.captured([0.2, 0])
        meter.handed([])
        meter.handed([0.25, 0.1])
        let w = meter.take()
        XCTAssertEqual(w.captured, .init(blocks: 2, peak: 0.4))
        XCTAssertEqual(w.handed, .init(blocks: 1, peak: 0.25))
        XCTAssertEqual(meter.take(), SharedSoundMeter.Window())
    }

    func testALineAtEachChangeAndEveryHalfMinute() {
        var report = SharedSoundReport()
        let said = run(&report, window(), sharing, seconds: 61)
        XCTAssertEqual(said.lines.count, 2)
        XCTAssertTrue(said.lines[0].contains("captured 50 blocks a second, loudest -6 dB"), said.lines[0])
        XCTAssertTrue(said.lines[0].contains("handed to the call 100 blocks a second, loudest -6 dB"), said.lines[0])
        XCTAssertTrue(said.lines[0].hasSuffix("voice held no; original sound off."), said.lines[0])
        var held = sharing
        held.voiceHeld = true
        XCTAssertEqual(run(&report, window(), held, from: 61, seconds: 1).lines.count, 1)
    }

    func testSilenceAndNothingAreSaidApart() {
        XCTAssertTrue(SharedSoundReport.line(window(captured: 0, handed: nil), over: 1, sharing)
            .contains("loudest silent; handed to the call 0 blocks a second, loudest none"))
    }

    func testNothingIsSaidWithNothingShared() {
        var report = SharedSoundReport()
        XCTAssertEqual(run(&report, window(), .init(), seconds: 40).lines, [])
    }

    func testCapturedAndNeverHandedIsAFaultAfterTenSeconds() {
        var report = SharedSoundReport()
        XCTAssertEqual(run(&report, window(handed: nil), sharing, seconds: 10).retries, 0)
        XCTAssertFalse(report.stuck)
        XCTAssertEqual(run(&report, window(handed: nil), sharing, from: 10, seconds: 1).retries, 1)
        XCTAssertTrue(report.stuck)
        XCTAssertFalse(report.spent)
    }

    func testSilenceHandedInPlaceOfSoundIsTheSameFault() {
        var report = SharedSoundReport()
        XCTAssertEqual(run(&report, window(handed: 0), sharing, seconds: 11).retries, 1)
    }

    func testThreeTriesThenItIsOnlySaid() {
        var report = SharedSoundReport()
        XCTAssertEqual(run(&report, window(handed: nil), sharing, seconds: 120).retries, SharedSoundReport.limit)
        XCTAssertTrue(report.spent)
        report.startOver()
        XCTAssertFalse(report.stuck)
        XCTAssertEqual(run(&report, window(handed: nil), sharing, from: 120, seconds: 11).retries, 1)
    }

    func testItIsClearedOnceSoundArrivesAgain() {
        var report = SharedSoundReport()
        run(&report, window(handed: nil), sharing, seconds: 11)
        run(&report, window(), sharing, from: 11, seconds: 1)
        XCTAssertFalse(report.stuck)
    }

    func testNoFaultWhereTheCallIsNotMeantToTakeIt() {
        var report = SharedSoundReport()
        var mutedInTheCall = sharing
        mutedInTheCall.expected = false
        XCTAssertEqual(run(&report, window(handed: nil), mutedInTheCall, seconds: 60).retries, 0)
        XCTAssertFalse(report.stuck)
        XCTAssertEqual(run(&report, window(captured: 0, handed: nil), sharing, from: 60, seconds: 60).retries, 0)
    }

    // MARK: Muted, through the router, the ring and the block the call is sent

    private final class IntoTheRing: SoundSinkAdapter {
        let core: OwnSoundMicCore
        init(_ core: OwnSoundMicCore) { self.core = core }
        func deliver(_ block: SoundBlock, to sink: SoundRoutes.Sink) { core.push(block.samples) }
        func retire(_ sink: SoundRoutes.Sink) { core.clearRing() }
    }

    private func path() -> (SoundRouter, OwnSoundMicCore, Int) {
        let core = OwnSoundMicCore()
        var generation = 0
        if case .begin(let g) = core.start(completion: { _ in }) { generation = g }
        _ = core.finish(generation: generation, ok: true)
        core.setSending(true)
        let router = SoundRouter(adapters: [.zoomMicrophone: IntoTheRing(core)])
        var facts = SoundRoutes.Facts()
        facts.share = .init(delivery: .asShare, sharesNothing: false, inMeeting: true, soundInMicrophone: true)
        facts.shareKind = .display
        facts.shareChannelRunning = true
        facts.microphoneRouteReady = true
        router.update(facts)
        return (router, core, generation)
    }

    private func samples(_ data: Data) -> [Int16] { data.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) } }

    func testMutedBeforeTheShareTheSharedSoundStillGoesAndTheVoiceDoesNot() throws {
        let (router, core, generation) = path()
        router.deliver(.ownShare, SoundBlock(samples: [0.25, 0.25], time: 1))
        let sent = try XCTUnwrap(core.mixed(mic: [0.5, 0.5], generation: generation, held: true))
        XCTAssertEqual(samples(sent.data), [8192, 8192])
        XCTAssertEqual(sent.share, [0.25, 0.25])
    }

    func testMutedDuringTheShareOnlyTheVoiceStops() throws {
        let (router, core, generation) = path()
        for (held, expected) in [(false, Int16(24_576)), (true, 8192), (false, 24_576)] {
            router.deliver(.ownShare, SoundBlock(samples: [0.25, 0.25], time: 1))
            let sent = try XCTUnwrap(core.block(mic: [0.5, 0.5], generation: generation, held: held))
            XCTAssertEqual(samples(sent), [expected, expected], "held \(held)")
        }
    }

    // MARK: The capture\u{2019}s apps

    func testTheAppsLineNamesBundleIdsOnce() {
        XCTAssertEqual(CaptureAppsLine.line(listed: ["b.two", "a.one", "b.two", ""], leftOut: []),
                       "The capture lists 3 ((no id), a.one, b.two); left out: 0.")
    }
}
