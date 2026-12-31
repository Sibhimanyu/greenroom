import AVFoundation
import XCTest

/// Step 9: a call and the Stage's parts in one room (plans/rooms/briefs/step9-design.md).
final class RoomEngineTests: XCTestCase {

    // MARK: Who the helpers' service runs for

    func testTodaysStageHostsPeopleAsItDid() {
        for call in [false, true] {
            for live in [false, true] {
                XCTAssertTrue(RoomPeopleRules.hostsPeople(stageSessionUp: true, roomIsOpen: false, roomIsCall: call, callIsLive: live))
                XCTAssertFalse(RoomPeopleRules.hostsPeople(stageSessionUp: false, roomIsOpen: false, roomIsCall: call, callIsLive: live))
            }
        }
    }

    func testARoomWithGuestsHostsPeopleOnceItsCallIsLive() {
        XCTAssertTrue(RoomPeopleRules.hostsPeople(stageSessionUp: false, roomIsOpen: true, roomIsCall: true, callIsLive: true))
        XCTAssertFalse(RoomPeopleRules.hostsPeople(stageSessionUp: false, roomIsOpen: true, roomIsCall: true, callIsLive: false))
    }

    // MARK: Questions at Stop

    func testStopKeepsAskingOpenForALaptopOrHelp() {
        for call in [false, true] {
            XCTAssertEqual(RoomPeopleRules.questionsAtStop(laptopAsked: true, crewAsked: false, isCall: call), .keepOpen)
            XCTAssertEqual(RoomPeopleRules.questionsAtStop(laptopAsked: false, crewAsked: true, isCall: call), .keepOpen)
        }
    }

    func testStopKeepsTheGuestsLinkAndEndsItOtherwise() {
        XCTAssertEqual(RoomPeopleRules.questionsAtStop(laptopAsked: false, crewAsked: false, isCall: true), .pause)
        XCTAssertEqual(RoomPeopleRules.questionsAtStop(laptopAsked: false, crewAsked: false, isCall: false), .end)
    }

    // MARK: The chat

    /// The user, 25 Dec: no question link for people on the call, for now.
    func testNoPostHasALinkWhoeverJoinsAndWhen() {
        XCTAssertFalse(RoomAskPosts.postsLink)
        var posts = RoomAskPosts()
        var said: [RoomAskPosts.Post] = []
        said += posts.step(link: "https://L", others: [])
        said += posts.step(link: "https://L", others: [1, 2])
        said += posts.step(link: "https://L", others: [1, 2, 3])
        posts.callEnded()
        said += posts.step(link: "https://L", others: [4])
        said += posts.step(link: nil, others: [4])
        said += posts.step(link: "https://M", others: [4, 5])
        XCTAssertEqual(said, [], "a question put up posts nothing")
    }

    func testTheLinkGoesToEveryoneThenToEachLatecomer() {
        var posts = RoomAskPosts(postsLink: true)
        XCTAssertEqual(posts.step(link: nil, others: [1]), [])
        XCTAssertEqual(posts.step(link: "L", others: []), [])
        XCTAssertEqual(posts.step(link: "L", others: [1, 2]), [.everyone("Ask a question: L")])
        XCTAssertEqual(posts.step(link: "L", others: [1, 2]), [])
        XCTAssertEqual(posts.step(link: "L", others: [1, 2, 3]), [.one(3, "Ask a question: L")])
    }

    func testTheNextOpeningPostsTheLinkAgain() {
        var posts = RoomAskPosts(postsLink: true)
        _ = posts.step(link: "L", others: [1])
        _ = posts.step(link: nil, others: [1])
        XCTAssertEqual(posts.step(link: "L", others: [1]), [.everyone("Ask a question: L")])
    }
}

/// What the guests are sent while a question is up.
final class RoomGuestPictureTests: XCTestCase {

    private var everyState: [ShareDeliveryRules.State] {
        var out: [ShareDeliveryRules.State] = []
        for delivery in ShareDelivery.allCases {
            for session in [SessionMode.meeting, .record, .stage] {
                for nothing in [false, true] {
                    for off in [false, true] {
                        for meeting in [false, true] {
                            out.append(.init(delivery: delivery, session: session, sharesNothing: nothing, cameraOff: off, inMeeting: meeting))
                        }
                    }
                }
            }
        }
        return out
    }

    func testShowingTheSceneChangesOnlyTheVideo() {
        for state in everyState {
            var scene = state
            scene.showsScene = true
            XCTAssertEqual(ShareDeliveryRules.meetingVideo(scene), .yourScene)
            XCTAssertEqual(ShareDeliveryRules.effective(scene), ShareDeliveryRules.effective(state))
            XCTAssertEqual(ShareDeliveryRules.startsZoomShare(scene), ShareDeliveryRules.startsZoomShare(state))
            for up in [false, true] {
                XCTAssertEqual(ShareDeliveryRules.soundDestination(scene, shareChannelRunning: up),
                               ShareDeliveryRules.soundDestination(state, shareChannelRunning: up))
            }
        }
        XCTAssertFalse(ShareDeliveryRules.State().showsScene)
    }

    func testOnlyARoomWithGuestsAndNothingSharedSendsTheScene() {
        for open in [false, true] {
            for call in [false, true] {
                for shown in [false, true] {
                    for nothing in [false, true] {
                        XCTAssertEqual(RoomSessionRules.sendsSceneToGuests(roomIsOpen: open, roomIsCall: call, cardUp: shown, sharesNothing: nothing),
                                       open && call && shown && nothing)
                    }
                }
            }
        }
    }
}

/// Guests added to an open room, and the call ending under it: the same session, and a take nothing touches.
final class RoomCallPhaseTests: XCTestCase {

    private func run(_ events: [SessionPhase.Event], from start: SessionPhase = SessionPhase()) -> SessionPhase {
        var phase = start
        for event in events { phase.apply(event) }
        return phase
    }

    private var room: SessionPhase { run([.recordStartRequested, .recordPictureUp, .recordStartTaskFinished(startID: 1)]) }

    func testAnOpenRoomBecomesACallAndBack() {
        let call = run([.recordBecameMeeting], from: room)
        XCTAssertEqual(call.session, .live(.meeting))
        XCTAssertTrue(call.isMeetingFullyLive)
        XCTAssertFalse(call.recordOnlyActive)
        XCTAssertEqual(run([.meetingBecameRecord], from: call).session, .live(.record))
    }

    func testTheTakeIsNotTouchedEitherWay() {
        for take in [[SessionPhase.Event](), [.takeBegan], [.takeBegan, .takePaused], [.takeBegan, .takeFinishing]] {
            let before = run(take, from: room)
            let call = run([.recordBecameMeeting], from: before)
            XCTAssertEqual(call.take, before.take)
            XCTAssertEqual(call.isRecording, before.isRecording)
            XCTAssertEqual(call.isRecordingPaused, before.isRecordingPaused)
            XCTAssertEqual(run([.meetingBecameRecord], from: call).take, before.take)
        }
    }

    /// Nothing else is changed by either event: not an idle app, a start in flight or a stop.
    func testNeitherEventMovesAnyOtherState() {
        let others: [[SessionPhase.Event]] = [
            [], [.recordStartRequested], [.recordStartRequested, .recordPictureUp], [.meetingStartRequested],
            [.meetingStartRequested, .meetingPictureUp],
            [.recordStartRequested, .recordPictureUp, .recordStartTaskFinished(startID: 1), .stopRequested],
            [.meetingStartRequested, .meetingPictureUp, .meetingStartTaskFinished(startID: 1), .stopRequested],
        ]
        for events in others {
            let before = run(events)
            XCTAssertEqual(run([.recordBecameMeeting], from: before).session, before.session, "\(events)")
            XCTAssertEqual(run([.meetingBecameRecord], from: before).session, before.session, "\(events)")
        }
    }

    func testAnUpgradedRoomEndsAsAnyMeetingDoes() {
        let ended = run([.recordBecameMeeting, .stopRequested, .meetingTornDown], from: room)
        XCTAssertEqual(ended.session, .idle)
    }

    func testADroppedRoomEndsAsAnyRecordSessionDoes() {
        let meeting = run([.meetingStartRequested, .meetingPictureUp, .meetingStartTaskFinished(startID: 1), .takeBegan])
        let alone = run([.meetingBecameRecord], from: meeting)
        XCTAssertTrue(alone.isRecording)
        let ended = run([.stopRequested, .takeFinishing, .recordPictureDown, .takeSaved, .recordStopFinished], from: alone)
        XCTAssertEqual(ended.session, .idle)
        XCTAssertEqual(ended.take, .none)
    }
}

@MainActor
private final class FakeAttach: RoomAttachHost {
    enum Point: CaseIterable { case create, join, notUp }
    var failAt: Point?
    /// The room is closed right after this step.
    var closeAt: Point?
    var wanted = true
    var waits = 0
    var calls: [String] = []

    struct Failed: LocalizedError { var errorDescription: String? { "no" } }

    var attachStillWanted: Bool { wanted }
    func createCallMeeting() async throws {
        calls.append("create")
        if closeAt == .create { wanted = false }
        if failAt == .create { throw Failed() }
    }
    func joinCallMeeting() async throws {
        calls.append("join")
        if closeAt == .join { wanted = false }
        if failAt == .join { throw Failed() }
    }
    var callMeetingIsUp: Bool { failAt != .notUp }
    var takeIsBetweenStates: Bool { waits > 0 }
    func pauseForTake() async { waits -= 1; calls.append("wait") }
    func becomeCall() { calls.append("call") }
    func leaveCallMeeting() { calls.append("leave") }
}

@MainActor
final class RoomAttachTests: XCTestCase {

    func testTheCallIsTakenUpOnceItIsUp() async {
        let host = FakeAttach()
        let outcome = await RoomAttach.run(host)
        XCTAssertEqual(outcome, .attached)
        XCTAssertEqual(host.calls, ["create", "join", "call"])
    }

    /// Whatever fails, the room never becomes a call, and what was made is undone.
    func testAFailureAtEachPointLeavesTheRoomAlone() async {
        for point in FakeAttach.Point.allCases {
            let host = FakeAttach()
            host.failAt = point
            let outcome = await RoomAttach.run(host)
            guard case .failed = outcome else { XCTFail("\(point): \(outcome)"); continue }
            XCTAssertFalse(host.calls.contains("call"), "\(point)")
            XCTAssertEqual(host.calls.last, "leave", "\(point)")
        }
    }

    func testClosingTheRoomMeanwhileAbandonsIt() async {
        for point in [FakeAttach.Point.create, .join] {
            for fails in [false, true] {
                let host = FakeAttach()
                host.closeAt = point
                host.failAt = fails ? point : nil
                let outcome = await RoomAttach.run(host)
                XCTAssertEqual(outcome, .abandoned, "\(point) \(fails)")
                XCTAssertFalse(host.calls.contains("call"))
                XCTAssertEqual(host.calls.last, "leave")
            }
        }
    }

    func testARoomAlreadyClosedStartsNothing() async {
        let host = FakeAttach()
        host.wanted = false
        let outcome = await RoomAttach.run(host)
        XCTAssertEqual(outcome, .abandoned)
        XCTAssertEqual(host.calls, [])
    }

    /// A countdown or a file closing is let finish before the session changes under it.
    func testTheTakeIsWaitedFor() async {
        let host = FakeAttach()
        host.waits = 2
        _ = await RoomAttach.run(host)
        XCTAssertEqual(host.calls, ["create", "join", "wait", "wait", "call"])
    }
}

/// The take's sound can move to the mixer part-way, as it does when the first guest comes into a recording room.
final class RoomLateMixerTests: XCTestCase {

    func testAMixedSecondHalfFollowsThePlainFirstHalf() {
        let mixer = AudioMixer()
        var chunks: [AudioMixer.Chunk] = []
        mixer.onChunk = { chunks.append($0) }
        // The first half went straight to the file, up to 10.0 s. The mixer is made then.
        let block = [Float](repeating: 0.25, count: 960 * 2)   // 20 ms
        for i in 0..<20 { mixer.add(block, at: 10.0 + Double(i) * 0.02, from: .microphone) }
        for i in 0..<10 { mixer.add(block, at: 10.2 + Double(i) * 0.02, from: .meeting) }
        mixer.flush()
        XCTAssertEqual(chunks.first?.start ?? 0, 10.0, accuracy: 0.0001)   // nothing earlier than the file has
        XCTAssertEqual(chunks.first?.samples.first ?? 0, 0.25, accuracy: 0.001)
        XCTAssertEqual(chunks.reduce(0) { $0 + $1.frames }, 20 * 960)
        XCTAssertTrue(chunks.contains { abs(($0.samples.first ?? 0) - 0.5) < 0.001 })   // the guest, on top
    }
}

/// After a drop: what is offered, and that leaving never ends a meeting this Mac is not in.
final class RoomLostCallTests: XCTestCase {

    func testOneButtonThatStaysOfferedUntilTheGuestsAreBack() {
        XCTAssertNil(RoomGuests.none.problem)
        for state in [RoomGuests.dropped, .comingBack, .notBack] {
            XCTAssertEqual(state.problem?.button, "Restart call")
        }
        XCTAssertTrue(RoomGuests.dropped.canTry)
        XCTAssertTrue(RoomGuests.notBack.canTry)
        XCTAssertFalse(RoomGuests.comingBack.canTry)
        XCTAssertEqual(RoomGuests.comingBack.problem?.text, "Restarting the call\u{2026}")
        XCTAssertNotNil(RoomGuests.comingBack.problem?.unavailable)
        XCTAssertNil(RoomGuests.notBack.problem?.unavailable)
        XCTAssertEqual(RoomGuests.dropped.attempting, .comingBack)
        XCTAssertEqual(RoomGuests.comingBack.ended(joined: false), .notBack)
        XCTAssertEqual(RoomGuests.comingBack.ended(joined: true), RoomGuests.none)
    }

    func testARoomEndsItsMeetingOnlyFromInsideIt() {
        XCTAssertTrue(RoomSessionRules.endsCallOnLeaving(roomIsOpen: true, inTheCall: true))
        XCTAssertFalse(RoomSessionRules.endsCallOnLeaving(roomIsOpen: true, inTheCall: false))
        XCTAssertTrue(RoomSessionRules.endsCallOnLeaving(roomIsOpen: false, inTheCall: false))
        XCTAssertTrue(RoomSessionRules.endsCallOnLeaving(roomIsOpen: false, inTheCall: true))
    }

    func testTheNextCallIsToldTheLink() {
        var posts = RoomAskPosts(postsLink: true)
        _ = posts.step(link: "L", others: [1])
        posts.callEnded()
        XCTAssertEqual(posts.step(link: "L", others: [1]), [.everyone("Ask a question: L")])
    }
}

private final class DropRecorder: TakeRecorder {
    var isPaused = false
    var recordingURL: URL?
    var elapsedMilliseconds: Int?
    var pausedSeconds: TimeInterval = 0
    var refuses = false
    var holdsTheClose = false
    var stops = 0
    func configure(_ settings: TakeSettings) {}
    func start(in folder: URL) throws {
        if refuses { throw RecorderError.writerRejected("test") }
        recordingURL = folder.appendingPathComponent("take.mp4")
    }
    func pause() -> Bool { isPaused = true; return true }
    func resume() -> Bool { isPaused = false; return true }
    func stop() async -> URL? {
        while holdsTheClose { try? await Task.sleep(nanoseconds: 2_000_000) }
        stops += 1
        return recordingURL
    }
}

@MainActor
private final class DropHost: SessionRunHost {
    var phase = SessionPhase()
    var sessionFolder: URL? = URL(fileURLWithPath: "/made-up/room")
    var finished: [String] = []
    var closed = 0
    var didNotStart = 0
    func apply(_ event: SessionPhase.Event) { phase.apply(event) }
    func log(_ line: String) {}
    func notify(title: String, body: String) {}
    func announceTakeStarted() {}
    func checkFreeSpace() {}
    func prepareTake() -> TakeSettings { TakeSettings() }
    func takeIsRolling(wantsMeetingAudio: Bool) {}
    func stopMeetingAudio() {}
    func stopLayerEvents() {}
    func refreshSoundRoutes() {}
    func noteLayerPause(_ paused: Bool) {}
    func adoptPendingClips(recordedAt path: String) -> Int { 0 }
    func recordingFinished(path: String) { finished.append(path) }
    func savedBody(_ base: String) -> String { base }
    func takeDidNotStart() { didNotStart += 1 }
    func takeClosed(in folder: URL) { closed += 1 }
}

/// The call ends under the room at each moment of a take. The coordinator sends the phase one event
/// (`meetingBecameRecord`) and touches nothing of the take.
@MainActor
final class RoomDropDuringATakeTests: XCTestCase {

    private func call() -> (SessionRun, DropHost, DropRecorder) {
        let host = DropHost()
        for event in [SessionPhase.Event.meetingStartRequested, .meetingPictureUp, .meetingStartTaskFinished(startID: 1)] {
            host.phase.apply(event)
        }
        let run = SessionRun(host: host), recorder = DropRecorder()
        run.attach(recorder)
        return (run, host, recorder)
    }

    private func drop(_ host: DropHost) {
        host.apply(.meetingBecameRecord)
        XCTAssertEqual(host.phase.session, .live(.record))
    }

    private func assertSavedOnce(_ host: DropHost, _ recorder: DropRecorder, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(recorder.stops, 1, file: file, line: line)
        XCTAssertEqual(host.closed, 1, file: file, line: line)
        XCTAssertEqual(host.phase.take, .none, file: file, line: line)
        XCTAssertEqual(host.phase.session, .live(.record), "the room stays", file: file, line: line)
    }

    /// The countdown is not the phase's: the take begins after the drop, as a room's own.
    func testDroppedDuringACountdown() async throws {
        let (run, host, recorder) = call()
        drop(host)
        try run.beginTake()
        XCTAssertTrue(host.phase.isRecording)
        _ = await run.stopTake(.recordTake)
        assertSavedOnce(host, recorder)
    }

    /// Rolling, with no first picture written yet.
    func testDroppedAsTheTakeStarts() async throws {
        let (run, host, recorder) = call()
        try run.beginTake()
        XCTAssertNil(recorder.elapsedMilliseconds)
        drop(host)
        XCTAssertTrue(host.phase.isRecording)
        _ = await run.stopTake(.recordTake)
        assertSavedOnce(host, recorder)
    }

    func testDroppedAsTheTakeFailsToStart() {
        let (run, host, recorder) = call()
        drop(host)
        recorder.refuses = true
        XCTAssertThrowsError(try run.beginTake())
        XCTAssertEqual(host.didNotStart, 1)
        XCTAssertEqual(host.phase.take, .none)
        XCTAssertEqual(host.phase.session, .live(.record))
    }

    func testDroppedWhilePaused() async throws {
        for resumes in [false, true] {
            let (run, host, recorder) = call()
            try run.beginTake()
            run.togglePause()
            drop(host)
            XCTAssertEqual(host.phase.take, .paused)
            if resumes {
                run.togglePause()
                XCTAssertEqual(host.phase.take, .rolling)
            }
            _ = await run.stopTake(.recordTake)
            assertSavedOnce(host, recorder)
        }
    }

    func testDroppedWhileTheTakeIsBeingSaved() async throws {
        let (run, host, recorder) = call()
        try run.beginTake()
        recorder.holdsTheClose = true
        let stopping = Task { await run.stopTake(.meetingButton) }
        while !host.phase.isSavingRecording { await Task.yield() }
        drop(host)
        XCTAssertTrue(host.phase.isSavingRecording)
        recorder.holdsTheClose = false
        let saved = await stopping.value
        XCTAssertEqual(host.finished, [saved ?? "nothing"])
        assertSavedOnce(host, recorder)
    }
}

/// The meeting's lane opens in the middle of a file: the real encoder and mixer, in the recorder's order.
final class RoomOpensMeetingLaneTests: XCTestCase {

    func testOnlyARollingTakeWithoutTheLaneOpensIt() {
        XCTAssertTrue(AudioMixer.opensMeetingLane(rolling: true, open: false))
        XCTAssertFalse(AudioMixer.opensMeetingLane(rolling: true, open: true))
        XCTAssertFalse(AudioMixer.opensMeetingLane(rolling: false, open: false))
    }

    private func tone(_ hz: Double, from time: Double, level: Float) -> [Float] {
        var out: [Float] = []
        for i in 0..<960 {   // 20 ms
            let v = level * Float(sin(2 * .pi * hz * (time + Double(i) / 48_000)))
            out.append(v); out.append(v)
        }
        return out
    }

    func testGuestsStartMidFileWithNoGapInPictureOrMicrophone() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("lane-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        let size = CGSize(width: 320, height: 180)
        let encoder = try StageEncoder(output: .file(url), size: size, frameRate: 50, withAudio: true)
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &made)
        let picture = try XCTUnwrap(made)
        let start = 100.0
        encoder.start(at: CMTime(seconds: start, preferredTimescale: 48_000))
        func write(_ samples: [Float], at time: Double) {
            let stamp = CMTime(value: Int64((time * 48_000).rounded()), timescale: 48_000)
            if let buffer = AudioMixer.sampleBuffer(samples: samples, at: stamp) { encoder.appendAudio(buffer) }
        }
        var mixer: AudioMixer?
        for i in 0..<150 {   // 3 s in 20 ms steps
            let t = start + Double(i) * 0.02
            if i == 75 {   // the first guest: the lane opens, the mixer is made
                let made = AudioMixer()
                made.onChunk = { write($0.samples, at: $0.start) }
                mixer = made
            }
            XCTAssertTrue(encoder.appendVideo(picture, at: CMTime(value: Int64((t * 48_000).rounded()), timescale: 48_000)))
            let mic = tone(440, from: t, level: 0.2)
            if let mixer {
                mixer.add(mic, at: t, from: .microphone)
                if i >= 80 { mixer.add(tone(1_000, from: t, level: 0.4), at: t, from: .meeting) }
            } else {
                write(mic, at: t)
            }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        mixer?.flush()
        let finished = await encoder.finish()
        XCTAssertTrue(finished)
        XCTAssertLessThanOrEqual(encoder.audioOverlapDropped, 1)

        let asset = AVURLAsset(url: url)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        let video = try await asset.loadTracks(withMediaType: .video)
        XCTAssertEqual(audio.count, 1)
        XCTAssertEqual(video.count, 1)
        let length = try await asset.load(.duration).seconds
        XCTAssertEqual(length, 3, accuracy: 0.1)

        // Every picture, one frame apart.
        let reader = try AVAssetReader(asset: asset)
        let frames = AVAssetReaderTrackOutput(track: video[0], outputSettings: nil)
        let sound = AVAssetReaderTrackOutput(track: audio[0], outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsNonInterleaved: false, AVLinearPCMIsBigEndianKey: false,
        ])
        reader.add(frames); reader.add(sound)
        XCTAssertTrue(reader.startReading())
        var times: [Double] = []
        while let sample = frames.copyNextSampleBuffer() {
            if CMSampleBufferGetNumSamples(sample) > 0 { times.append(CMSampleBufferGetPresentationTimeStamp(sample).seconds) }
        }
        var samples: [Float] = []
        while let buffer = sound.copyNextSampleBuffer() {
            if let converted = AudioMixer.floats(from: buffer) { samples += converted.samples }
        }
        times.sort()
        XCTAssertEqual(times.count, 150)
        XCTAssertLessThan(zip(times.dropFirst(), times).map(-).max() ?? 1, 0.03)

        // Loudness in 20 ms windows: the microphone is never missing, and the guest is on top from 1.6 s.
        func level(_ from: Double, _ to: Double) -> [Float] {
            stride(from: from, to: to, by: 0.02).map { t in
                let a = Int(t * 48_000) * 2, b = min(a + 1_920, samples.count)
                guard b > a else { return 0 }
                return (samples[a..<b].reduce(0) { $0 + $1 * $1 } / Float(b - a)).squareRoot()
            }
        }
        XCTAssertGreaterThan(level(0.1, 2.9).min() ?? 0, 0.08)
        XCTAssertLessThan(level(0.1, 1.4).max() ?? 1, 0.2)
        XCTAssertGreaterThan(level(1.8, 2.8).min() ?? 0, 0.25)
    }
}

/// Step 17, part A: the flow bugs a fresh reader found.
final class RoomFlowTests: XCTestCase {

    private func open(keeps: Bool, chosen: Bool = false, record: Bool, ready: Bool = true, midTake: Bool = true) -> (RoomGuests, Bool) {
        let start = RoomGuests.onOpen(keepsLink: keeps, chosen: chosen, recordOnOpen: record, accountReady: ready,
                                      addsWhileRecording: midTake)
        return (start.guests, start.recordNow)
    }

    /// 8: every room opens on its own, records at once, and its guests follow.
    func testARoomThatOnceHadAGuestRecordsAtOnceAndAddsThemAfter() {
        XCTAssertTrue(open(keeps: false, record: true) == (.none, true))
        XCTAssertTrue(open(keeps: true, record: true) == (.wanted(thenRecord: false), true))
        XCTAssertTrue(open(keeps: true, record: false) == (.wanted(thenRecord: false), false))
        // No account: nothing to wait for.
        XCTAssertTrue(open(keeps: true, record: true, ready: false, midTake: false) == (.wanted(thenRecord: false), true))
        // Where a guest may not join a recording, Record on open follows them.
        XCTAssertTrue(open(keeps: true, record: true, midTake: false) == (.wanted(thenRecord: true), false))
        XCTAssertTrue(RoomGuests.wanted(thenRecord: true).attempting.thenRecord)
    }

    func testGuestsWhoCannotJoinAreSaidOnceWithTryAgain() {
        let failed = RoomGuests.wanted(thenRecord: false).attempting.ended(joined: false)
        XCTAssertEqual(failed, .failed)
        XCTAssertEqual(failed.problem?.text, "Participants can\u{2019}t join right now.")
        XCTAssertEqual(failed.problem?.button, "Try again")
        XCTAssertEqual(failed.attempting, .retrying)
        XCTAssertNotNil(failed.attempting.problem?.unavailable)
        XCTAssertNil(RoomGuests.joining(thenRecord: false).problem, "nothing is said while it first joins")
    }

    /// 2: what was missing is waited for, and the link shows meanwhile.
    func testAGuestChosenBeforeTheRoomIsReadyStaysWanted() {
        XCTAssertTrue(open(keeps: false, chosen: true, record: false) == (.wanted(thenRecord: false), false))
        XCTAssertTrue(RoomGuests.wanted(thenRecord: false).expectsACall)
        XCTAssertFalse(RoomGuests.failed.expectsACall)
    }

    /// 9
    func testQuestionsOpenWhenTheSignInArrivesMidTake() {
        XCTAssertTrue(RoomPeopleRules.opensQuestionsLate(recording: true, questionsOn: true, signedIn: true, openedAlready: false))
        XCTAssertFalse(RoomPeopleRules.opensQuestionsLate(recording: true, questionsOn: true, signedIn: false, openedAlready: false))
        XCTAssertFalse(RoomPeopleRules.opensQuestionsLate(recording: true, questionsOn: true, signedIn: true, openedAlready: true))
        XCTAssertFalse(RoomPeopleRules.opensQuestionsLate(recording: false, questionsOn: true, signedIn: true, openedAlready: false))
    }

    /// 10: a recording's Try again never adds a guest.
    func testEachLineDoesItsOwnThing() {
        XCTAssertEqual(RoomPeopleRules.fix(for: .recordFailed), .record)
        XCTAssertEqual(RoomPeopleRules.fix(for: .remoteLost), .guests)
        XCTAssertNil(RoomPeopleRules.fix(for: .offline))
    }

    /// 11: only the error says anything.
    func testAFailedOrBlockedOpenDoesNotSayItIsOpening() {
        for kind in [RoomPictureNotice.Kind.failed, .cameraBlocked] {
            let words = RoomPeopleRules.busy(up: false, waitingForTheLastRoom: false, saving: false,
                                             takeBusy: false, notice: kind)
            XCTAssertEqual(words, "The room isn\u{2019}t open")
        }
        XCTAssertEqual(RoomPeopleRules.busy(up: false, waitingForTheLastRoom: false, saving: false,
                                            takeBusy: false, notice: nil), "Opening the room")
    }

    /// 1: the next room says it is waiting, and never waits for long.
    func testARoomWaitingForTheLastOneSaysJustAMoment() {
        XCTAssertEqual(RoomPeopleRules.busy(up: false, waitingForTheLastRoom: true, saving: false,
                                            takeBusy: false, notice: nil), "Just a moment")
    }

    @MainActor
    func testClosingGivesUpOnAServiceThatDoesNotAnswer() async {
        let quick = await RoomDeadline.finish(within: 5) {}
        XCTAssertTrue(quick)
        let began = Date()
        let slow = await RoomDeadline.finish(within: 0.05) { try? await Task.sleep(nanoseconds: 600_000_000) }
        XCTAssertFalse(slow)
        XCTAssertLessThan(Date().timeIntervalSince(began), 0.5)
    }
}
