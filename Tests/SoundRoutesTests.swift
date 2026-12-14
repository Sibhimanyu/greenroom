import XCTest

// Spec: meeting-audio, one router for every sound; studio-recording R69.5.
final class SoundRoutesTests: XCTestCase {
    private typealias R = SoundRoutes

    private func facts(_ edit: (inout R.Facts) -> Void = { _ in }) -> R.Facts {
        var f = R.Facts()
        f.share = ShareDeliveryRules.State(delivery: .asShare, session: .meeting, sharesNothing: false, cameraOff: false, inMeeting: true)
        f.shareKind = .display
        f.meetingLive = true
        f.recording = true
        f.includeMeetingAudio = true
        f.recordsMacSound = true
        f.feedFlowing = true
        f.shareChannelRunning = true
        edit(&f)
        return f
    }

    private func sinks(_ f: R.Facts, _ s: R.Source) -> [R.Sink] { R.routes(f)[s] ?? [] }

    // The Mac's sound: the take's mix when the setting is on, nothing else, even before a take rolls (the clip buffer).
    func testMacSoundGoesToTheMixOnlyWithTheSetting() {
        XCTAssertEqual(sinks(facts(), .macSound), [.mixMac])
        XCTAssertEqual(sinks(facts { $0.recording = false }, .macSound), [.mixMac])
        XCTAssertEqual(sinks(facts { $0.recordsMacSound = false }, .macSound), [])
    }

    // The owner's shared sound, as a share: Zoom's share audio and the take, once each.
    func testOwnShareAsAShareGoesToZoomShareAudioAndTheMix() {
        XCTAssertEqual(sinks(facts { $0.saveEachVoice = false }, .ownShare), [.zoomShareAudio, .mixShare])
    }

    // In my video: into the microphone, never also the share audio; until the route is up, out of the meeting.
    func testOwnShareInMyVideoGoesToTheMicrophoneOnceItIsReady() {
        let inMyVideo: (inout R.Facts) -> Void = { $0.share.delivery = .inMyVideo; $0.microphoneRouteReady = true }
        XCTAssertEqual(sinks(facts(inMyVideo), .ownShare), [.zoomMicrophone, .mixShare])
        XCTAssertEqual(sinks(facts { inMyVideo(&$0); $0.microphoneRouteReady = false }, .ownShare), [.mixShare])
    }

    func testOwnShareHasNoShareChannelNoZoomSink() {
        XCTAssertEqual(sinks(facts { $0.shareChannelRunning = false }, .ownShare), [.mixShare])
    }

    // Record mode: nothing goes to Zoom; the take has "Shared sound - You" only with the voices setting.
    func testRecordModeKeepsTheOwnShareForTheTakeOnly() {
        let record: (inout R.Facts) -> Void = { $0.recordOnly = true; $0.meetingLive = false; $0.share.session = .record; $0.share.inMeeting = false; $0.shareChannelRunning = false }
        XCTAssertEqual(sinks(facts(record), .ownShare), [.mixShare])
        XCTAssertEqual(sinks(facts { record(&$0); $0.saveEachVoice = true }, .ownShare), [.mixShare, .trackOwnShare])
        XCTAssertEqual(sinks(facts { record(&$0); $0.includeMeetingAudio = false; $0.saveEachVoice = true }, .ownShare), [])
    }

    // The share is nothing, or a whiteboard: no capture, so no route.
    func testNothingSharedMeansNoOwnShareRoute() {
        XCTAssertEqual(sinks(facts { $0.shareKind = .nothing }, .ownShare), [])
        XCTAssertEqual(sinks(facts { $0.shareKind = .whiteboard }, .ownShare), [])
        XCTAssertEqual(sinks(facts { $0.shareKind = .app }, .ownShare), [.zoomShareAudio, .mixShare])
    }

    // The meeting's audio, voices and others' shared sound: only with the feed, and with the settings.
    func testMeetingAudioRoutes() {
        let f = facts { $0.saveEachVoice = true }
        XCTAssertEqual(sinks(f, .meeting), [.mixMeeting])
        XCTAssertEqual(sinks(f, .voice), [.trackVoice])
        XCTAssertEqual(sinks(f, .othersShare), [.mixShare, .trackSharedSound])
        XCTAssertEqual(sinks(f, .ownShare), [.zoomShareAudio, .mixShare, .trackOwnShare])
        let plain = facts()
        XCTAssertEqual(sinks(plain, .voice), [])
        XCTAssertEqual(sinks(plain, .othersShare), [.mixShare])
    }

    func testNoMeetingAudioSettingMeansNothingFromTheMeeting() {
        let f = facts { $0.includeMeetingAudio = false; $0.saveEachVoice = true }
        for s: R.Source in [.meeting, .voice, .othersShare] { XCTAssertEqual(sinks(f, s), [], "\(s)") }
        XCTAssertEqual(sinks(f, .ownShare), [.zoomShareAudio])
    }

    // Permission halted the feed, or it refused: the meeting's sources go quiet; the own share keeps the mix.
    func testFeedLostDropsTheMeetingSources() {
        let f = facts { $0.saveEachVoice = true; $0.feedFlowing = false }
        for s: R.Source in [.meeting, .voice, .othersShare] { XCTAssertEqual(sinks(f, s), [], "\(s)") }
        XCTAssertEqual(sinks(f, .ownShare), [.zoomShareAudio, .mixShare, .trackOwnShare])
        let dropped = facts { $0.saveEachVoice = true; $0.voicesDropped = true }
        XCTAssertEqual(sinks(dropped, .voice), [])
        XCTAssertEqual(sinks(dropped, .othersShare), [.mixShare])
        XCTAssertEqual(sinks(dropped, .ownShare), [.zoomShareAudio, .mixShare])
        XCTAssertEqual(sinks(dropped, .meeting), [.mixMeeting])
    }

    // Pause: the take's own files take nothing; the mix drops paused time downstream; Zoom hears on.
    func testPauseDropsTheTracksOnly() {
        let f = facts { $0.saveEachVoice = true; $0.paused = true }
        XCTAssertEqual(sinks(f, .voice), [])
        XCTAssertEqual(sinks(f, .othersShare), [.mixShare])
        XCTAssertEqual(sinks(f, .ownShare), [.zoomShareAudio, .mixShare])
        XCTAssertEqual(sinks(f, .meeting), [.mixMeeting])
    }

    // Before a take rolls, only the Mac's sound and Zoom's sinks route.
    func testNoTakeNoRecorderSinksExceptMacSound() {
        let f = facts { $0.recording = false; $0.saveEachVoice = true }
        for s in R.Source.allCases {
            XCTAssertTrue(sinks(f, s).allSatisfy { !R.recorderSinks.contains($0) || ($0 == .mixMac) }, "\(s)")
        }
        XCTAssertEqual(sinks(f, .ownShare), [.zoomShareAudio])
    }

    func testTakePlanMatchesTheOldRuleCalls() {
        let f = facts { $0.saveEachVoice = true }
        let plan = R.takePlan(f)
        XCTAssertTrue(plan.meetingAudio); XCTAssertTrue(plan.voices); XCTAssertTrue(plan.shareSoundMix)
        XCTAssertFalse(plan.ownShareTrackAlone)
        let rec = R.takePlan(facts { $0.recordOnly = true; $0.meetingLive = false; $0.saveEachVoice = true })
        XCTAssertFalse(rec.meetingAudio); XCTAssertFalse(rec.voices); XCTAssertTrue(rec.ownShareTrackAlone)
    }

    // Every combination: a sink is never on a route twice, Zoom never gets both ways, the take never gets a Zoom sink.
    func testEveryCombinationIsSane() {
        var count = 0
        for bits in 0..<(1 << 11) {
            func b(_ i: Int) -> Bool { bits & (1 << i) != 0 }
            for kind in [OwnSharedSoundRules.ShareKind.display, .app, .window, .whiteboard, .nothing] {
                for delivery in [ShareDelivery.asShare, .inMyVideo] {
                    let f = facts {
                        $0.recording = b(0); $0.paused = b(1); $0.recordOnly = b(2); $0.recordsMacSound = b(3)
                        $0.includeMeetingAudio = b(4); $0.saveEachVoice = b(5); $0.feedFlowing = b(6); $0.voicesDropped = b(7)
                        $0.shareChannelRunning = b(8); $0.microphoneRouteReady = b(9)
                        $0.meetingLive = !b(2)
                        $0.share = ShareDeliveryRules.State(delivery: delivery, session: b(2) ? .record : .meeting, sharesNothing: kind == .nothing, cameraOff: false, inMeeting: !b(2) && b(10))
                        $0.shareKind = kind
                    }
                    let table = R.routes(f)
                    for source in R.Source.allCases {
                        let list = table[source] ?? []
                        XCTAssertEqual(list.count, Set(list).count, "twice: \(source) \(f)")
                        XCTAssertFalse(list.contains(.zoomShareAudio) && list.contains(.zoomMicrophone), "both ways: \(f)")
                        if source != .ownShare { XCTAssertFalse(list.contains { $0 == .zoomShareAudio || $0 == .zoomMicrophone }, "\(source)") }
                        if f.paused { XCTAssertFalse(list.contains { R.trackSinks.contains($0) }, "paused: \(source)") }
                        if !f.recording && source != .macSound { XCTAssertFalse(list.contains { R.recorderSinks.contains($0) }, "no take: \(source)") }
                    }
                    if f.recordOnly { XCTAssertEqual(table[.meeting], []); XCTAssertEqual(table[.voice], []) }
                    count += 1
                }
            }
        }
        XCTAssertEqual(count, (1 << 11) * 10)
    }
}
