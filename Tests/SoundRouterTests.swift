import XCTest

// Spec: meeting-audio, one router for every sound; studio-recording R69.5.
final class SoundRouterTests: XCTestCase {
    private final class FakeSink: SoundSinkAdapter {
        var got: [(SoundRoutes.Sink, SoundBlock)] = []
        var retired: [SoundRoutes.Sink] = []
        func deliver(_ block: SoundBlock, to sink: SoundRoutes.Sink) { got.append((sink, block)) }
        func retire(_ sink: SoundRoutes.Sink) { retired.append(sink) }
        func count(_ sink: SoundRoutes.Sink) -> Int { got.filter { $0.0 == sink }.count }
    }

    private func make() -> (SoundRouter, FakeSink, FakeSink, SoundRoutes.Facts) {
        let zoom = FakeSink(), take = FakeSink()
        var map: [SoundRoutes.Sink: SoundSinkAdapter] = [:]
        for s in SoundRoutes.Sink.allCases { map[s] = (s == .zoomShareAudio || s == .zoomMicrophone) ? zoom : take }
        var f = SoundRoutes.Facts()
        f.share = ShareDeliveryRules.State(delivery: .asShare, recordMode: false, sharesNothing: false, cameraOff: false, inMeeting: true)
        f.shareKind = .display; f.meetingLive = true; f.recording = true; f.includeMeetingAudio = true
        f.recordsMacSound = true; f.feedFlowing = true; f.shareChannelRunning = true; f.saveEachVoice = true
        let router = SoundRouter(adapters: map)
        router.update(f)
        return (router, zoom, take, f)
    }

    private let block = SoundBlock(samples: [0.1, 0.1], time: 1, speaker: 7)

    func testEachSoundReachesExactlyItsSinksOnce() {
        let (r, zoom, take, _) = make()
        r.deliver(.ownShare, block)
        XCTAssertEqual(zoom.count(.zoomShareAudio), 1)
        XCTAssertEqual(zoom.count(.zoomMicrophone), 0)
        XCTAssertEqual(take.count(.mixShare), 1)
        XCTAssertEqual(take.count(.trackOwnShare), 1)
        r.deliver(.macSound, block); r.deliver(.meeting, block); r.deliver(.voice, block); r.deliver(.othersShare, block)
        XCTAssertEqual(take.count(.mixMac), 1)
        XCTAssertEqual(take.count(.mixMeeting), 1)
        XCTAssertEqual(take.count(.trackVoice), 1)
        XCTAssertEqual(take.count(.trackSharedSound), 1)
        XCTAssertEqual(take.count(.mixShare), 2)   // own share and others' share share the lane, one block each
        XCTAssertEqual(take.got.last?.1.speaker, 7)
    }

    // Switching mid-session: the share audio stops, the microphone starts, never both; the old sink is told.
    func testSwitchingDeliveryMovesTheSoundAndRetires() {
        let (r, zoom, _, f) = make()
        var f2 = f; f2.share.delivery = .inMyVideo; f2.microphoneRouteReady = true
        r.update(f2)
        XCTAssertEqual(zoom.retired, [.zoomShareAudio])
        r.deliver(.ownShare, block)
        XCTAssertEqual(zoom.count(.zoomShareAudio), 0)
        XCTAssertEqual(zoom.count(.zoomMicrophone), 1)
        r.update(f)
        XCTAssertEqual(zoom.retired, [.zoomShareAudio, .zoomMicrophone])
        r.deliver(.ownShare, block)
        XCTAssertEqual(zoom.count(.zoomShareAudio), 1)
        XCTAssertEqual(zoom.count(.zoomMicrophone), 1)
    }

    func testShareKindChangedToNothingSilencesTheOwnShare() {
        let (r, zoom, take, f) = make()
        var f2 = f; f2.shareKind = .nothing
        r.update(f2)
        r.deliver(.ownShare, block)
        XCTAssertTrue(zoom.got.isEmpty); XCTAssertTrue(take.got.isEmpty)
        XCTAssertEqual(Set(zoom.retired), [.zoomShareAudio])
        XCTAssertEqual(Set(take.retired), [.trackOwnShare])   // the mix lane stays: others' shared sound still uses it
    }

    func testPauseDropsTheTracksAndResumeBringsThemBack() {
        let (r, _, take, _) = make()
        r.update { $0.paused = true }
        r.deliver(.voice, block); r.deliver(.ownShare, block); r.deliver(.othersShare, block)
        XCTAssertEqual(take.count(.trackVoice) + take.count(.trackOwnShare) + take.count(.trackSharedSound), 0)
        XCTAssertEqual(take.count(.mixShare), 2)
        r.update { $0.paused = false }
        r.deliver(.voice, block)
        XCTAssertEqual(take.count(.trackVoice), 1)
    }

    func testTheMeetingsFeedLostSilencesItsSourcesOnly() {
        let (r, zoom, take, _) = make()
        r.update { $0.feedFlowing = false }
        r.deliver(.meeting, block); r.deliver(.voice, block); r.deliver(.othersShare, block)
        XCTAssertTrue(take.got.isEmpty)
        r.deliver(.ownShare, block)
        XCTAssertEqual(zoom.count(.zoomShareAudio), 1)
        XCTAssertEqual(take.count(.mixShare), 1)
    }

    func testTheTakeEndingStopsTheRecorderSinks() {
        let (r, zoom, take, _) = make()
        r.update { $0.recording = false }
        r.deliver(.ownShare, block); r.deliver(.macSound, block); r.deliver(.meeting, block)
        XCTAssertEqual(take.count(.mixMac), 1)
        XCTAssertEqual(take.got.count, 1)
        XCTAssertEqual(zoom.count(.zoomShareAudio), 1)
    }

    func testASinkWithNoAdapterIsAHoleNotACrash() {
        let router = SoundRouter(adapters: [:])
        var f = SoundRoutes.Facts(); f.recordsMacSound = true
        router.update(f)
        router.deliver(.macSound, block)
    }

    func testUnchangedFactsRetireNothing() {
        let (r, zoom, take, f) = make()
        r.update(f); r.update(f)
        XCTAssertTrue(zoom.retired.isEmpty && take.retired.isEmpty)
    }

    func testUnmixableIsLoggedOnce() {
        var lines: [String] = []
        let r = SoundRouter(adapters: [:], log: { lines.append($0) })
        r.noteUnmixable(); r.noteUnmixable()
        XCTAssertEqual(lines.count, 1)
    }
}
