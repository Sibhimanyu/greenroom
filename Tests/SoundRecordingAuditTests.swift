import XCTest
import CoreMedia
import AudioToolbox

// Spec: studio-recording R104 (the recording half of the sound path never traps, never grows)

private func tone(_ v: Float, frames: Int) -> [Float] { [Float](repeating: v, count: frames * 2) }

/// A synthetic CoreAudio sample buffer: nothing here touches a device.
private func makeBuffer(frames: Int, channels: Int = 2, planar: Bool = false, float: Bool = true,
                        bits: UInt32 = 32, rate: Double = 48_000, pts: CMTime = CMTime(seconds: 100, preferredTimescale: 48_000),
                        fill: (Int, Int) -> Float = { _, c in c == 0 ? 0.25 : 0.5 }) -> CMSampleBuffer? {
    var flags: AudioFormatFlags = kAudioFormatFlagIsPacked
    if float { flags |= kAudioFormatFlagIsFloat } else { flags |= kAudioFormatFlagIsSignedInteger }
    if planar { flags |= kAudioFormatFlagIsNonInterleaved }
    let bytes = bits / 8
    var asbd = AudioStreamBasicDescription(
        mSampleRate: rate, mFormatID: kAudioFormatLinearPCM, mFormatFlags: flags,
        mBytesPerPacket: planar ? bytes : bytes * UInt32(channels), mFramesPerPacket: 1,
        mBytesPerFrame: planar ? bytes : bytes * UInt32(channels),
        mChannelsPerFrame: UInt32(channels), mBitsPerChannel: bits, mReserved: 0)
    var format: CMAudioFormatDescription?
    guard CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0,
                                         magicCookie: nil, extensions: nil, formatDescriptionOut: &format) == noErr,
          let format else { return nil }
    var data = [UInt8](repeating: 0, count: frames * channels * Int(bytes))
    data.withUnsafeMutableBytes { raw in
        for c in 0..<channels {
            for f in 0..<frames {
                let index = planar ? c * frames + f : f * channels + c
                if float && bits == 32 { raw.storeBytes(of: fill(f, c), toByteOffset: index * 4, as: Float.self) }
            }
        }
    }
    var block: CMBlockBuffer?
    guard CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: data.count, blockAllocator: nil,
                                             customBlockSource: nil, offsetToData: 0, dataLength: data.count, flags: 0,
                                             blockBufferOut: &block) == noErr, let block else { return nil }
    guard data.withUnsafeBytes({ CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: data.count) }) == noErr
    else { return nil }
    var out: CMSampleBuffer?
    guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block, formatDescription: format,
                                                               sampleCount: frames, presentationTimeStamp: pts,
                                                               packetDescriptions: nil, sampleBufferOut: &out) == noErr
    else { return nil }
    return out
}

// Spec: studio-recording R104.1
final class AudioMixerBadInputTests: XCTestCase {
    private func run(_ body: (AudioMixer) -> Void) -> (chunks: [AudioMixer.Chunk], mixer: AudioMixer) {
        let m = AudioMixer()
        var chunks: [AudioMixer.Chunk] = []
        m.onChunk = { chunks.append($0) }
        body(m)
        return (chunks, m)
    }

    func testStampsThatAreNotTimesAreRefusedNotTrapped() {
        let r = run { m in
            for t in [Double.nan, .infinity, -.infinity, -5, 1e300, 2e9] {
                m.add(tone(0.1, frames: 480), at: t, from: .microphone)
            }
            for i in 0..<30 { m.add(tone(0.1, frames: 480), at: 50 + Double(i) * 0.01, from: .microphone) }
            m.flush()
        }
        XCTAssertEqual(r.mixer.rejectedBlocks, 6)
        XCTAssertEqual(r.chunks.flatMap(\.samples).count, 30 * 480 * 2)
    }

    func testAnHourJumpForwardStartsOverInsteadOfEmittingAnHourOfSilence() {
        let r = run { m in
            for i in 0..<30 { m.add(tone(0.1, frames: 480), at: 50 + Double(i) * 0.01, from: .microphone) }
            for i in 0..<30 { m.add(tone(0.2, frames: 480), at: 3650 + Double(i) * 0.01, from: .microphone) }
            m.flush()
        }
        XCTAssertEqual(r.mixer.restarts, 1)
        XCTAssertLessThan(r.chunks.count, 100)
        XCTAssertEqual(r.chunks.last!.start, 3650.29, accuracy: 0.02, "the new run is stamped where it really was")
    }

    func testAClockThatGoesBackIsNotDroppedForever() {
        let r = run { m in
            for i in 0..<30 { m.add(tone(0.1, frames: 480), at: 5000 + Double(i) * 0.01, from: .meeting) }
            for i in 0..<60 { m.add(tone(0.3, frames: 480), at: 100 + Double(i) * 0.01, from: .meeting) }
            m.flush()
        }
        XCTAssertEqual(r.mixer.restarts, 1)
        XCTAssertEqual(r.chunks.flatMap(\.samples).filter { abs($0 - 0.3) < 1e-6 }.count, 60 * 480 * 2)
    }

    func testAHalfFrameCannotShiftTheChannels() {
        let r = run { m in
            var odd = tone(0.1, frames: 480); odd.append(0.9)         // half a frame at the end
            for i in 0..<20 { m.add(odd, at: 10 + Double(i) * 0.01, from: .system) }
            m.flush()
        }
        let all = r.chunks.flatMap(\.samples)
        XCTAssertEqual(all.count, 20 * 480 * 2)
        XCTAssertTrue(all.allSatisfy { abs($0 - 0.1) < 1e-6 }, "the stray half frame never reaches the mix")
    }

    func testNaNAndInfiniteSamplesComeOutSilentNotPoisoned() {
        let r = run { m in
            var bad = tone(0.1, frames: 480)
            bad[10] = .nan; bad[11] = .infinity; bad[12] = -.infinity
            for i in 0..<20 { m.add(bad, at: 10 + Double(i) * 0.01, from: .system) }
            m.flush()
        }
        XCTAssertTrue(r.chunks.flatMap(\.samples).allSatisfy(\.isFinite))
    }

    func testAnEmptyOrTinyBlockIsIgnored() {
        let r = run { m in
            m.add([], at: 10, from: .microphone)
            m.add([0.5], at: 10, from: .microphone)
        }
        XCTAssertTrue(r.chunks.isEmpty)
    }
}

// Spec: studio-recording R104.3
final class SampleBufferConversionTests: XCTestCase {
    func testPlanarBuffersComeOutInterleaved() throws {
        let b = try XCTUnwrap(makeBuffer(frames: 480, planar: true))
        let r = try XCTUnwrap(AudioMixer.floats(from: b))
        XCTAssertEqual(r.samples.count, 960)
        XCTAssertEqual(r.samples[0], 0.25); XCTAssertEqual(r.samples[1], 0.5)
        XCTAssertEqual(r.samples[958], 0.25); XCTAssertEqual(r.samples[959], 0.5)
    }

    func testInterleavedStereoAndMonoAndManyChannels() throws {
        let stereo = try XCTUnwrap(AudioMixer.floats(from: try XCTUnwrap(makeBuffer(frames: 100))))
        XCTAssertEqual(Array(stereo.samples[0..<2]), [0.25, 0.5])
        let mono = try XCTUnwrap(AudioMixer.floats(from: try XCTUnwrap(makeBuffer(frames: 100, channels: 1, fill: { _, _ in 0.3 }))))
        XCTAssertEqual(mono.samples.count, 200)
        XCTAssertEqual(Array(mono.samples[0..<2]), [0.3, 0.3])
        let six = try XCTUnwrap(AudioMixer.floats(from: try XCTUnwrap(makeBuffer(frames: 100, channels: 6, fill: { _, c in Float(c) / 10 }))))
        XCTAssertEqual(Array(six.samples[0..<2]), [0.0, 0.1])
    }

    func testFormatsThatCannotBeMixedAreDroppedNeverTrapped() throws {
        XCTAssertNil(AudioMixer.floats(from: try XCTUnwrap(makeBuffer(frames: 100, float: false, bits: 16))))
        XCTAssertNil(AudioMixer.floats(from: try XCTUnwrap(makeBuffer(frames: 100, float: false, bits: 32))))
        XCTAssertNil(AudioMixer.floats(from: try XCTUnwrap(makeBuffer(frames: 100, rate: 44_100))))
        XCTAssertNil(AudioMixer.floats(from: try XCTUnwrap(makeBuffer(frames: 100, bits: 64))))
    }

    func testABufferWithABrokenStampIsDropped() throws {
        // The framework will not build a buffer with an invalid stamp, but a captured one can still be NaN seconds or negative.
        for pts in [CMTime.invalid, .indefinite, .positiveInfinity] {
            if let b = makeBuffer(frames: 100, pts: pts) { XCTAssertNil(AudioMixer.floats(from: b)) }
        }
        XCTAssertNil(AudioMixer.floats(from: try XCTUnwrap(makeBuffer(frames: 100, pts: CMTime(seconds: -3, preferredTimescale: 48_000)))))
    }

    func testAZeroFrameBufferIsDropped() throws {
        if let b = makeBuffer(frames: 0) { XCTAssertNil(AudioMixer.floats(from: b)) }
    }
}

// Spec: studio-recording R104.2
final class SoundLaneBoundTests: XCTestCase {
    func testAStalledHandlerCannotMakeTheLaneGrowWithoutEnd() {
        let lane = SoundLane(name: "test.stall", stackSize: 1 << 20)
        let gate = DispatchSemaphore(value: 0)
        let started = expectation(description: "first item is running")
        lane.async { started.fulfill(); gate.wait() }
        wait(for: [started], timeout: 5)
        for _ in 0..<(SoundLane.maxPending * 5) { lane.async {} }
        XCTAssertEqual(lane.dropped, SoundLane.maxPending * 4, "only maxPending wait; the rest are counted and let go")
        gate.signal()
        lane.stop()
    }
}

// Spec: studio-recording R104.4
final class SoundBacklogTests: XCTestCase {
    func testTheBacklogStopsAtItsLimitAndFreesAsWorkRuns() {
        let b = SoundBacklog(limit: 3)
        XCTAssertTrue(b.enter()); XCTAssertTrue(b.enter()); XCTAssertTrue(b.enter())
        XCTAssertFalse(b.enter())
        XCTAssertEqual(b.droppedCount, 1)
        b.leave()
        XCTAssertTrue(b.enter())
        for _ in 0..<10 { b.leave() }
        XCTAssertEqual(b.waiting, 0, "an extra leave cannot go negative")
    }
}

// Spec: studio-recording R104.3
final class SoundGuardsTests: XCTestCase {
    func testAConversionToIntNeverTraps() {
        XCTAssertEqual(SoundGuards.clampedInt(.nan), 0)
        XCTAssertEqual(SoundGuards.clampedInt(.infinity), 4_503_599_627_370_496)
        XCTAssertEqual(SoundGuards.clampedInt(-1e300), -4_503_599_627_370_496)
        XCTAssertEqual(SoundGuards.clampedInt(12.0), 12)
        XCTAssertEqual(VoiceRules.frame(at: .nan), 0)
        XCTAssertGreaterThan(VoiceRules.frame(at: 1e300), 0)
    }

    func testAVoiceBlockFarPastTheTakeIsNotPlaced() {
        XCTAssertTrue(SoundGuards.voiceBlockIsPlaceable(seconds: 30, position: 30))
        XCTAssertTrue(SoundGuards.voiceBlockIsPlaceable(seconds: -2, position: 30))
        XCTAssertFalse(SoundGuards.voiceBlockIsPlaceable(seconds: .nan, position: 30))
        XCTAssertFalse(SoundGuards.voiceBlockIsPlaceable(seconds: 30 + 700, position: 30))
        XCTAssertFalse(SoundGuards.voiceBlockIsPlaceable(seconds: 1e12, position: 30))
    }

    func testAPauseOffsetThatIsNotANumberDropsTheBufferInsteadOfStampingItInvalid() throws {
        let b = try XCTUnwrap(makeBuffer(frames: 480))
        XCTAssertNil(PauseClock.retimed(b, by: .nan))
        XCTAssertNil(PauseClock.retimed(b, by: .infinity))
        XCTAssertNotNil(PauseClock.retimed(b, by: 1.5))
    }
}

// Spec: studio-recording R104.6
final class RecordingSoundSoakTests: XCTestCase {
    /// Minutes of sound (an hour with SOAK_STEPS=36000) at real buffer sizes (10 ms mic and Zoom blocks, 20 ms screen blocks), compressed in time. Every
    /// 100 ms of the hour, three threads deliver at once: two straight to the writer queue, one through a sound lane on its
    /// own thread, the way the app does it. The mixer runs only on the serial writer queue.
    func testMinutesOfSoundFromThreeThreadsNeitherCrashesNorGrow() {
        let finished = expectation(description: "soak done")
        let thread = Thread {
            let writer = DispatchQueue(label: "test.writer")
            let backlog = SoundBacklog(limit: 4_000)
            let mixer = AudioMixer()
            var emitted = 0
            var maxBacklog = 0
            mixer.onChunk = { chunk in emitted += chunk.frames }
            let began = Date()
            let lane = SoundLane(name: "test.soak", stackSize: 512 << 10)
            let steps = Int(ProcessInfo.processInfo.environment["SOAK_STEPS"] ?? "") ?? 1_800   // 100 ms each: three minutes (SOAK_STEPS=36000 for an hour; a Debug build mixes about 24x real time)
            let hostBase = 5_000.0
            let blocks: [(AudioMixer.Source, Int, Bool)] = [(.microphone, 480, false), (.meeting, 480, false), (.system, 960, true)]
            let payload = [tone(0.05, frames: 480), tone(0.05, frames: 480), tone(0.05, frames: 960)]

            // The three sources run on their own threads and meet at a barrier every 0.5 s, so they stay within
            // half a second of each other the way real sources stay within a few buffers.
            let barrierEvery = 5
            let group = DispatchGroup()
            for round in 0..<(steps / barrierEvery) {
                for n in 0..<3 {
                    group.enter()
                    DispatchQueue.global().async {
                        let (source, frames, viaLane) = blocks[n]
                        for i in 0..<(barrierEvery * 4_800 / frames) {
                            let t = hostBase + Double(round * barrierEvery) * 0.1 + Double(i * frames) / 48_000
                            let send = {
                                guard backlog.enter() else { return }
                                writer.async { defer { backlog.leave() }; mixer.add(payload[n], at: t, from: source) }
                            }
                            if viaLane { lane.async(send) } else { send() }
                        }
                        group.leave()
                    }
                }
                group.wait()
                if round % 20 == 0 { writer.sync { maxBacklog = max(maxBacklog, backlog.waiting) } }
            }
            writer.sync { mixer.flush() }
            lane.stop()
            print("SOAK steps=\(steps) took \(Date().timeIntervalSince(began)) emitted=\(emitted) maxBacklog=\(maxBacklog) dropped=\(backlog.droppedCount) lane=\(lane.dropped)")
            XCTAssertLessThanOrEqual(maxBacklog, 4_000)
            XCTAssertEqual(writer.sync { mixer.restarts }, 0, "no stamp in an hour of steady sound looked like a jump")
            XCTAssertGreaterThan(emitted, 48_000 * steps / 10 * 9 / 10, "nearly all of the sound came out")
            finished.fulfill()
        }
        thread.stackSize = 512 << 10
        thread.start()
        wait(for: [finished], timeout: 90)
    }
}
