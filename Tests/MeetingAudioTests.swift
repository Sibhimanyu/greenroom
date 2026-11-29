import XCTest

// Spec: meeting-audio. Pure parts only: Zoom's PCM conversion, the stamp clock,
// the start rule and the refusal sentences. The feed itself needs a live meeting.

final class MeetingAudioPCMTests: XCTestCase {
    private func convert(_ samples: [Int16], rate: UInt32 = 48_000, channels: UInt32 = 2)
        -> Result<[Float], MeetingAudioPCM.Rejection> {
        samples.withUnsafeBytes { MeetingAudioPCM.floats(bytes: $0, sampleRate: rate, channels: channels) }
    }

    // Spec: meeting-audio R4.1
    func testStereoInt16BecomesInterleavedFloat() throws {
        let out = try convert([16_384, -16_384, 32_767, -32_768]).get()
        XCTAssertEqual(out, [0.5, -0.5, 32_767.0 / 32_768.0, -1])
    }

    // Spec: meeting-audio R4.2
    func testMonoIsCopiedToBothChannels() throws {
        let out = try convert([16_384, -16_384], channels: 1).get()
        XCTAssertEqual(out, [0.5, 0.5, -0.5, -0.5])
    }

    // Spec: meeting-audio R4.2
    func testUnusableShapesAreRejected() {
        if case .failure(let why) = convert([], channels: 2) { XCTAssertEqual(why, .empty) } else { XCTFail() }
        if case .failure(let why) = convert([1, 2, 3, 4, 5, 6], channels: 6) { XCTAssertEqual(why, .channels(6)) } else { XCTFail() }
        if case .failure(let why) = convert([1, 2], channels: 0) { XCTAssertEqual(why, .channels(0)) } else { XCTFail() }
        // One stereo frame needs two samples.
        if case .failure(let why) = convert([1], channels: 2) { XCTAssertEqual(why, .empty) } else { XCTFail() }
    }

    // Spec: meeting-audio R4.3
    func testOnly48kIsAccepted() {
        if case .failure(let why) = convert([1, 2], rate: 32_000) {
            XCTAssertEqual(why, .rate(32_000))
            XCTAssertEqual(why.words, "it arrived at 32000 Hz, not 48000 Hz")
        } else { XCTFail() }
    }

    // Spec: meeting-audio R4.4
    func testAHalfFrameAtTheEndIsDropped() throws {
        // 3 samples of stereo = one frame and a half.
        let out = try convert([16_384, 16_384, 8_192], channels: 2).get()
        XCTAssertEqual(out, [0.5, 0.5])
        // A trailing odd byte is never read.
        let bytes: [UInt8] = [0x00, 0x40, 0xFF]
        let mono = bytes.withUnsafeBytes { MeetingAudioPCM.floats(bytes: $0, sampleRate: 48_000, channels: 1) }
        XCTAssertEqual(try mono.get(), [0.5, 0.5])
    }
}

final class MeetingAudioClockTests: XCTestCase {
    // Spec: meeting-audio R5.1
    func testStampIsArrivalMinusTheBuffersLength() {
        var clock = MeetingAudioClock()
        XCTAssertEqual(clock.stamp(arrival: 100.010, frames: 480), 100.0, accuracy: 1e-9)
    }

    // Spec: meeting-audio R5.2
    func testJitterIsAbsorbedAndBuffersStayContiguous() {
        var clock = MeetingAudioClock()
        var stamps: [Double] = []
        let jitter = [0.0, 0.004, -0.003, 0.012, -0.008, 0.002, 0.0, 0.03, -0.02, 0.0]
        for (i, j) in jitter.enumerated() { stamps.append(clock.stamp(arrival: 50.01 + Double(i) * 0.01 + j, frames: 480)) }
        for i in 1..<stamps.count { XCTAssertEqual(stamps[i] - stamps[i - 1], 0.01, accuracy: 1e-9) }
    }

    // Spec: meeting-audio R5.2
    func testAStallRestartsFromTheStamp() {
        var clock = MeetingAudioClock()
        _ = clock.stamp(arrival: 10.01, frames: 480)
        _ = clock.stamp(arrival: 10.02, frames: 480)
        // Half a second of nothing, then audio again.
        XCTAssertEqual(clock.stamp(arrival: 10.53, frames: 480), 10.52, accuracy: 1e-9)
        XCTAssertEqual(clock.stamp(arrival: 10.54, frames: 480), 10.53, accuracy: 1e-9)
    }

    func testResetForgetsThePast() {
        var clock = MeetingAudioClock()
        _ = clock.stamp(arrival: 10.01, frames: 480)
        clock.reset()
        XCTAssertEqual(clock.stamp(arrival: 99.01, frames: 480), 99.0, accuracy: 1e-9)
    }
}

final class MeetingAudioRulesTests: XCTestCase {
    // Spec: meeting-audio R2.1, R2.2, R2.3
    func testTheFeedStartsOnlyForARecordingInALiveMeetingWithTheSettingOn() {
        func go(meeting: Bool = true, recordOnly: Bool = false, on: Bool = true, recording: Bool = true) -> Bool {
            MeetingAudioRules.shouldStart(meetingLive: meeting, recordOnly: recordOnly, settingOn: on, recording: recording)
        }
        XCTAssertTrue(go())
        XCTAssertFalse(go(meeting: false))
        XCTAssertFalse(go(recordOnly: true))
        XCTAssertFalse(go(on: false))
        XCTAssertFalse(go(recording: false), "the clip buffer alone never starts it")
    }

    // Spec: meeting-audio R8.2, R8.3
    func testRefusalSentences() {
        let lead = "Recording without the meeting\u{2019}s audio: "
        XCTAssertEqual(MeetingAudioRefusal.notHost.sentence,
                       lead + "only the host can record the meeting\u{2019}s audio.")
        XCTAssertEqual(MeetingAudioRefusal.notAllowed.sentence,
                       lead + "Zoom didn\u{2019}t allow it. Turn on Record to computer files on zoom.us, Settings, Recording.")
        XCTAssertEqual(MeetingAudioRefusal.wouldNotStart.sentence,
                       lead + "Zoom would not start sending it.")
        XCTAssertEqual(MeetingAudioRefusal.badFormat("it arrived at 32000 Hz, not 48000 Hz").sentence,
                       lead + "Zoom sent it in a format Greenroom cannot use (it arrived at 32000 Hz, not 48000 Hz).")
    }

    // Spec: meeting-audio R8.2
    func testNotAllowedBecomesNotHostWhenWeKnowWeAreNotTheHost() {
        XCTAssertEqual(MeetingAudioRefusal.whenZoomRefuses(isHost: false), .notHost)
        XCTAssertEqual(MeetingAudioRefusal.whenZoomRefuses(isHost: true), .notAllowed)
        XCTAssertEqual(MeetingAudioRefusal.whenZoomRefuses(isHost: nil), .notAllowed)
    }
}

final class AudioMixerMeetingLaneTests: XCTestCase {
    private func tone(_ v: Float, frames: Int) -> [Float] { [Float](repeating: v, count: frames * 2) }

    // Spec: meeting-audio R6.1, R6.2
    func testMeetingMicAndMacSoundEachHaveTheirOwnLane() {
        let m = AudioMixer()
        var chunks: [AudioMixer.Chunk] = []
        m.onChunk = { chunks.append($0) }
        for i in 0..<100 {
            let t = 3000 + Double(i) * 0.01
            m.add(tone(0.1, frames: 480), at: t, from: .microphone)
            m.add(tone(0.2, frames: 480), at: t, from: .meeting)
            m.add(tone(0.4, frames: 480), at: t, from: .system)
        }
        m.flush()
        let all = chunks.flatMap(\.samples)
        XCTAssertEqual(all.count, 48_000 * 2)
        XCTAssertEqual(all[2 * 20_000], 0.7, accuracy: 1e-6, "all three are added, none replaces another")
    }

    // Spec: meeting-audio R6.4
    func testASilentMeetingLaneDoesNotStallTheMicrophone() {
        let m = AudioMixer()
        var count = 0
        m.onChunk = { _ in count += 1 }
        m.add(tone(0.1, frames: 480), at: 0, from: .meeting)
        for i in 0..<100 { m.add(tone(0.2, frames: 480), at: Double(i) * 0.01, from: .microphone) }
        XCTAssertGreaterThan(count, 80)
    }

    // Spec: meeting-audio R5.2, R6.2
    func testContiguousMeetingStampsPassThroughUntouched() {
        let m = AudioMixer()
        var all: [Float] = []
        m.onChunk = { all.append(contentsOf: $0.samples) }
        var clock = MeetingAudioClock()
        // 10 ms buffers arriving with up to 8 ms of jitter; the ramp must come out intact.
        var n = 0
        for i in 0..<100 {
            let jitter = [0.0, 0.008, -0.006, 0.003][i % 4]
            let stamp = clock.stamp(arrival: 7000.01 + Double(i) * 0.01 + jitter, frames: 480)
            var block = [Float](); block.reserveCapacity(960)
            for _ in 0..<480 { let v = Float(n % 1000) / 2000; block += [v, v]; n += 1 }
            m.add(block, at: stamp, from: .meeting)
        }
        m.flush()
        XCTAssertEqual(all.count, 48_000 * 2)
        for k in stride(from: 0, to: 48_000, by: 997) { XCTAssertEqual(all[2 * k], Float(k % 1000) / 2000, accuracy: 1e-6) }
    }
}
