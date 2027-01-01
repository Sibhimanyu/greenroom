import XCTest

/// Day 27: the presenter's computer sound. Voices, music and silence here are made up: no real laptop and no real call.
final class RoomPresenterSoundTests: XCTestCase {

    func testTheSpeakersEngineIsLetGoOnceNothingHasFedIt() {
        XCTAssertFalse(PresenterSoundRules.earsIdle(lastBlock: nil, now: 100), "no engine was made")
        XCTAssertFalse(PresenterSoundRules.earsIdle(lastBlock: 98, now: 100), "a short gap keeps it")
        XCTAssertTrue(PresenterSoundRules.earsIdle(lastBlock: 96, now: 100), "off the stage: nothing feeds it")
    }

    // MARK: Made-up sound

    private struct Random: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// Something like speech: a pitch that wanders, two resonances that move with each syllable, and pauses.
    private static func voice(seed: UInt64, seconds: Double) -> [Float] {
        var random = Random(state: seed)
        var out: [Float] = []
        var phase: Float = 0
        var y = [(Float, Float)](repeating: (0, 0), count: 2)
        while out.count < Int(seconds * 48_000) {
            let length = Int(Float.random(in: 0.08...0.3, using: &random) * 48_000)
            let quiet = Float.random(in: 0...1, using: &random) < 0.2
            let pitch = Float.random(in: 90...240, using: &random), bend = Float.random(in: -30...30, using: &random)
            let formants = [Float.random(in: 300...800, using: &random), Float.random(in: 900...2200, using: &random)]
            for i in 0..<length {
                let t = Float(i) / Float(length)
                phase += (pitch + bend * t) / 48_000
                var pulse: Float = 0
                if phase >= 1 { phase -= 1; pulse = 1 }
                pulse += Float.random(in: -0.02...0.02, using: &random)
                var x = quiet ? 0 : pulse
                for k in 0..<2 {
                    let r: Float = 0.99, w = 2 * Float.pi * formants[k] / 48_000
                    let next = x + 2 * r * cos(w) * y[k].0 - r * r * y[k].1
                    y[k] = (next, y[k].0)
                    x = next * 0.05
                }
                out.append(x * sin(Float.pi * t))
            }
        }
        out = Array(out.prefix(Int(seconds * 48_000)))
        let peak = out.reduce(Float(0.001)) { max($0, abs($1)) }
        return out.map { $0 / peak * 0.5 }
    }

    /// Chords that change twice a second, with a beat.
    private static func music(seed: UInt64, seconds: Double) -> [Float] {
        var random = Random(state: seed)
        var out: [Float] = []
        let notes: [Float] = [110, 130.8, 146.8, 164.8, 196, 220, 261.6, 293.7, 329.6, 392, 440]
        while out.count < Int(seconds * 48_000) {
            let chord = (0..<3).map { _ in notes.randomElement(using: &random) ?? 220 }
            for i in 0..<24_000 {
                let t = Float(i) / 48_000
                var v: Float = 0
                for f in chord { v += sin(2 * Float.pi * f * t) + 0.4 * sin(4 * Float.pi * f * t) }
                out.append(v * 0.08 * (1 - t))
            }
        }
        return Array(out.prefix(Int(seconds * 48_000)))
    }

    private static func late(_ s: [Float], _ seconds: Double) -> [Float] {
        let n = Int(seconds * 48_000)
        return [Float](repeating: 0, count: n) + s.dropLast(n)
    }

    private static func add(_ a: [Float], _ b: [Float]) -> [Float] { zip(a, b).map(+) }

    private static func stereo(_ mono: ArraySlice<Float>) -> [Float] { mono.flatMap { [$0, $0] } }

    /// 10 ms at a time, as the Mac gets them. The verdicts, with the second each came at.
    private static func run(sent: [Float], call: [Float]? = nil, own: [Float]? = nil) -> [(at: Double, verdict: PresenterEchoDetector.Verdict)] {
        var detector = PresenterEchoDetector()
        var verdicts: [(Double, PresenterEchoDetector.Verdict)] = []
        for start in stride(from: 0, to: sent.count - 479, by: 480) {
            let time = 1_000 + Double(start) / 48_000
            if let call { detector.hear(.call, stereo(call[start..<start + 480]), at: time) }
            if let own { detector.hear(.own, stereo(own[start..<start + 480]), at: time) }
            if let v = detector.sent(stereo(sent[start..<start + 480]), at: time) { verdicts.append((Double(start) / 48_000, v)) }
        }
        return verdicts
    }

    private func assertEcho(_ verdicts: [(at: Double, verdict: PresenterEchoDetector.Verdict)], within seconds: Double,
                            _ what: String, line: UInt = #line) {
        let first = verdicts.first { $0.verdict == .echo }?.at
        XCTAssertNotNil(first, "\(what): the call in it was not found", line: line)
        XCTAssertLessThanOrEqual(first ?? 99, seconds, what, line: line)
    }

    private func assertNoEcho(_ verdicts: [(at: Double, verdict: PresenterEchoDetector.Verdict)], _ what: String, line: UInt = #line) {
        XCTAssertNil(verdicts.first { $0.verdict == .echo }?.at, "\(what): muted ordinary sound", line: line)
    }

    // MARK: The call in it

    func testTheCallsVoicesComingBackAreFoundAtAnyDelayAndLoudness() {
        for (seed, delay) in [(1, 0.12), (2, 0.45), (3, 0.9), (4, 1.4)] {
            let call = Self.voice(seed: UInt64(seed), seconds: 8)
            assertEcho(Self.run(sent: Self.late(call, delay).map { $0 * 0.3 }, call: call), within: 5, "voices \(delay) s late")
        }
    }

    func testVoicesUnderMusicAreStillFound() {
        for seed in [5, 6, 7] {
            let call = Self.voice(seed: UInt64(seed), seconds: 10)
            let sent = Self.add(Self.late(call, 0.5), Self.music(seed: UInt64(seed + 100), seconds: 10))
            assertEcho(Self.run(sent: sent, call: call), within: 7, "voices and music, \(seed)")
        }
    }

    func testAVolumeChangeAndNoiseDoNotHideIt() {
        let call = Self.voice(seed: 8, seconds: 8)
        var random = Random(state: 9)
        var sent = Self.late(call, 0.6)
        for i in sent.indices { sent[i] = sent[i] * (i > sent.count / 2 ? 0.1 : 1) + Float.random(in: -0.004...0.004, using: &random) }
        assertEcho(Self.run(sent: sent, call: call), within: 5, "volume and noise")
    }

    func testYourOwnVoiceThroughTheCallAndBackIsFound() {
        let own = Self.voice(seed: 10, seconds: 8)
        assertEcho(Self.run(sent: Self.late(own, 0.55), own: own), within: 5, "your voice, back")
    }

    // MARK: Ordinary slide sound

    func testSlideSoundIsNeverMutedWhileOthersTalk() {
        for seed in 0..<8 {
            let call = Self.voice(seed: UInt64(20 + seed), seconds: 12), own = Self.voice(seed: UInt64(40 + seed), seconds: 12)
            let talk = Self.voice(seed: UInt64(60 + seed), seconds: 12), song = Self.music(seed: UInt64(80 + seed), seconds: 12)
            assertNoEcho(Self.run(sent: talk, call: call, own: own), "a video with speech, \(seed)")
            assertNoEcho(Self.run(sent: song, call: call, own: own), "music, \(seed)")
            assertNoEcho(Self.run(sent: Self.add(song, talk), call: call, own: own), "speech over music, \(seed)")
        }
    }

    /// The laptop's own speakers in the room: your microphone hears the slides before the Mac gets them from the laptop.
    func testTheMicrophoneHearingTheLaptopsSpeakersIsNotAnEcho() {
        for (seed, lead) in [(11, 0.08), (12, 0.2)] {
            let slides = Self.add(Self.voice(seed: UInt64(seed), seconds: 10), Self.music(seed: UInt64(seed), seconds: 10))
            assertNoEcho(Self.run(sent: Self.late(slides, lead), own: slides.map { $0 * 0.2 }), "speakers \(lead) s ahead")
        }
        // The same when the microphone is behind (this Mac's own speakers playing it).
        let slides = Self.voice(seed: 13, seconds: 10)
        assertNoEcho(Self.run(sent: slides, own: Self.late(slides, 0.1)), "this Mac's speakers")
    }

    func testSilenceSaysNothing() {
        let nothing = [Float](repeating: 0, count: 48_000 * 6), call = Self.voice(seed: 14, seconds: 6)
        XCTAssertTrue(Self.run(sent: nothing, call: call).isEmpty)
        XCTAssertTrue(Self.run(sent: call, call: nothing).isEmpty)
        assertNoEcho(Self.run(sent: nothing, call: nothing), "silence")
    }

    // MARK: Where it goes

    private final class Heard {
        var call = 0, ears = 0, mix: [Float] = [], tracks = 0
        var name = ""
    }

    private func core(_ heard: Heard, room: PresenterSoundCore.Room) -> PresenterSoundCore {
        let core = PresenterSoundCore()
        var outlets = PresenterSoundCore.Outlets()
        outlets.call = { _ in heard.call += 1 }
        outlets.ears = { _ in heard.ears += 1 }
        outlets.record = { _, name, _, mix, _ in heard.tracks += 1; heard.mix = mix; heard.name = name }
        core.use(outlets)
        core.said(slot: 1, has: true, on: true)
        core.look(room)
        return core
    }

    private static let block = stereo(music(seed: 1, seconds: 0.01)[...])

    func testItGoesToTheCallYourEarsAndTheRecording() {
        let heard = Heard()
        let core = core(heard, room: .init(shared: 1, name: "Priya", zoomCall: true))
        core.take(slot: 1, Self.block, at: 10)
        XCTAssertEqual([heard.call, heard.ears, heard.tracks], [1, 1, 1])
        XCTAssertEqual(heard.name, "Priya")
    }

    func testOnlyTheLaptopWhoseScreenIsSharedIsHeard() {
        let heard = Heard()
        let core = core(heard, room: .init(shared: 2, zoomCall: true))
        core.take(slot: 1, Self.block, at: 10)
        core.look(.init(shared: nil))
        core.take(slot: 1, Self.block, at: 11)
        XCTAssertEqual([heard.call, heard.ears, heard.tracks], [0, 0, 0])
    }

    func testMuteStopsItEverywhereAndVolumeIsForTheMix() {
        let heard = Heard()
        let core = core(heard, room: .init(shared: 1))
        core.setVolume(0.5, slot: 1)
        core.take(slot: 1, Self.block, at: 10)
        XCTAssertEqual(heard.mix, Self.block.map { $0 * 0.5 })
        core.setMuted(true, slot: 1)
        core.take(slot: 1, Self.block, at: 11)
        XCTAssertEqual(heard.tracks, 1)
        XCTAssertEqual(core.shown[1], .init(muted: true, volume: 0.5, echo: false))
        core.said(slot: 1, has: true, on: false)
        XCTAssertTrue(core.shown.isEmpty)
        XCTAssertFalse(core.sending)
    }

    func testWithGuestsItGoesToThemAndToTheSpeakersBesideThem() {
        let heard = Heard()
        let core = core(heard, room: .init(shared: 1, guests: true))
        core.take(slot: 1, Self.block, at: 10)
        XCTAssertTrue(core.popForGuests().isEmpty, "30 ms are waited for first")
        core.take(slot: 1, Self.block, at: 10.01)
        core.take(slot: 1, Self.block, at: 10.02)
        XCTAssertEqual(core.popForGuests().count, 480)
        XCTAssertEqual(core.popForEars().count, 480)
        XCTAssertEqual(heard.ears, 0)
        XCTAssertEqual(heard.call, 0)
    }

    func testItWaitsOutOfTheCallWhileTheFirstLookIsPendingAndPeopleTalk() {
        let heard = Heard()
        let core = core(heard, room: .init(shared: 1, zoomCall: true))
        let loud = [Float](repeating: 0.2, count: 960)
        core.heard(.call, loud, at: 10)
        core.take(slot: 1, Self.block, at: 10)
        XCTAssertEqual([heard.call, heard.tracks, heard.ears], [0, 1, 1])
        core.take(slot: 1, Self.block, at: 12)   // quiet for long enough
        XCTAssertEqual(heard.call, 1)
    }

    func testWithNoCopyOfTheCallItMakesWayForWhoeverTalks() {
        let heard = Heard()
        let core = core(heard, room: .init(shared: 1, zoomCall: true))
        core.talking(at: 10)
        core.take(slot: 1, Self.block, at: 10.5)
        XCTAssertEqual(heard.call, 0)
        core.take(slot: 1, Self.block, at: 12)
        XCTAssertEqual(heard.call, 1)
    }

    func testAnEchoMutesItAndUnmuteIsBelieved() {
        let heard = Heard()
        let core = core(heard, room: .init(shared: 1, name: "Priya", zoomCall: true))
        let call = Self.voice(seed: 30, seconds: 14), sent = Self.late(call, 0.5)
        var mutedAt: Int?
        for start in stride(from: 0, to: 48_000 * 6, by: 480) {
            let time = 100 + Double(start) / 48_000
            core.heard(.call, Self.stereo(call[start..<start + 480]), at: time)
            core.take(slot: 1, Self.stereo(sent[start..<start + 480]), at: time)
            if mutedAt == nil && core.echoed != nil { mutedAt = heard.tracks }
        }
        XCTAssertEqual(core.echoed, "Priya")
        XCTAssertEqual(heard.tracks, mutedAt, "nothing after it was muted")
        XCTAssertEqual(heard.call, 0, "held from the first moment, then muted")
        core.unmuteEcho()
        XCTAssertNil(core.echoed)
        for start in stride(from: 48_000 * 6, to: 48_000 * 13, by: 480) {
            let time = 100 + Double(start) / 48_000
            core.heard(.call, Self.stereo(call[start..<start + 480]), at: time)
            core.take(slot: 1, Self.stereo(sent[start..<start + 480]), at: time)
        }
        XCTAssertNil(core.echoed)
        XCTAssertEqual(heard.call, 700)
    }

    // MARK: Words

    func testThePagesWordAndTheStereoAnswer() {
        XCTAssertEqual(PresenterSoundRules.parse(#"{"type":"sound","on":true,"has":true}"#).map { [$0.has, $0.on] }, [true, true])
        XCTAssertEqual(PresenterSoundRules.parse(#"{"type":"sound","on":true,"has":false}"#).map { [$0.has, $0.on] }, [false, false])
        XCTAssertNil(PresenterSoundRules.parse(#"{"type":"goto","n":1}"#))
        let sdp = "m=audio 9 UDP/TLS/RTP/SAVPF 111\r\na=rtpmap:111 opus/48000/2\r\na=fmtp:111 minptime=10;stereo=0\r\n"
        XCTAssertEqual(PresenterSoundRules.stereo(sdp: sdp),
                       "m=audio 9 UDP/TLS/RTP/SAVPF 111\r\na=rtpmap:111 opus/48000/2\r\na=fmtp:111 minptime=10;stereo=1;sprop-stereo=1;maxaveragebitrate=128000\r\n")
        XCTAssertTrue(PresenterSoundRules.stereo(sdp: "a=rtpmap:63 opus/48000/2\n").contains("a=fmtp:63 stereo=1"))
        XCTAssertEqual(PresenterSoundRules.trackName("Priya"), "Priya, computer sound")
        XCTAssertLessThanOrEqual(PresenterSoundRules.trackName(String(repeating: "a", count: 60)).count, 40)
        XCTAssertEqual(PresenterSoundRules.echoWords("Priya"), "Priya\u{2019}s computer sound has the call in it, so it is muted.")
    }

    // MARK: The recording

    func testItsOwnLaneInTheMixBesideTheGuests() {
        let mixer = AudioMixer()
        var out: [Float] = []
        mixer.onChunk = { out += $0.samples }
        mixer.add([Float](repeating: 0.25, count: 960), at: 10, from: .guests)
        mixer.add([Float](repeating: 0.5, count: 960), at: 10, from: .presenter)
        mixer.flush()
        XCTAssertEqual(out.first, 0.75)
    }
}

// MARK: - Nothing lost or repeated on our way through

extension RoomPresenterSoundTests {

    /// A 997 Hz tone is not whole in 10 ms, so a block lost, repeated or moved breaks the wave at its edge. A pure
    /// sine obeys x[n] = k x[n-1] - x[n-2]; `slack` covers the 16-bit rounding.
    private func breaks(_ mono: [Float], slack: Float = 0.001) -> Int {
        let k = Float(2 * cos(2 * Double.pi * 997 / 48_000))
        var found = 0, last = -1_000
        for i in 2..<max(2, mono.count) where abs(mono[i] - k * mono[i - 1] + mono[i - 2]) > slack {
            if i - last > 4 { found += 1 }
            last = i
        }
        return found
    }

    func testAToneGoesThroughRingCoreAndMixWholeWithADriftingPullAndLateWakes() {
        let core = PresenterSoundCore()
        var call: [Float] = [], track: [Float] = [], mixed: [Float] = []
        let mixer = AudioMixer()
        mixer.onChunk = { chunk in mixed += stride(from: 0, to: chunk.samples.count, by: 2).map { chunk.samples[$0] } }
        var outlets = PresenterSoundCore.Outlets()
        outlets.call = { samples in call += stride(from: 0, to: samples.count, by: 2).map { samples[$0] } }
        outlets.record = { _, _, raw, mix, time in
            track += stride(from: 0, to: raw.count, by: 2).map { raw[$0] }
            mixer.add(mix, at: time, from: .presenter)
        }
        core.use(outlets)
        core.said(slot: 1, has: true, on: true)
        core.look(.init(shared: 1, name: "Asha", zoomCall: true, guests: true))
        core.talking(at: -100)

        let ring = PresenterSoundRing()
        var random = Random(state: 11)
        func late(_ most: Double) -> Double { Double.random(in: 0...most, using: &random) }
        let block = UnsafeMutablePointer<Int16>.allocate(capacity: 960)
        defer { block.deallocate() }
        var guests: [Float] = []
        var n = 0, reader = 0.0, beat = 0
        for pull in 0..<3_200 {
            // The laptop's clock runs 100 parts in a million slow; the thread wakes up to 8 ms late.
            let now = 100 + Double(pull) * 0.01 * 1.000_1 + late(0.008)
            for i in 0..<480 {
                let v = Int16((8_000 * sin(2 * .pi * 997 * Double(n + i) / 48_000)).rounded())
                block[2 * i] = v; block[2 * i + 1] = v
            }
            n += 480
            ring.write(block, now: now)
            // The reader is held up to 100 ms now and then.
            if now >= reader {
                while let next = ring.take() { core.take(slot: 1, next.samples, at: next.time) }
                reader = now + (pull % 97 == 0 ? 0.1 : 0)
            }
            // The guests' own beat, on the Mac's clock, 2 ms either way of it.
            while 100.004 + Double(beat) * 0.01 + late(0.002) <= now {
                guests += core.popForGuests().map { Float($0) / 32_768 }
                beat += 1
            }
        }
        mixer.flush()
        for (name, heard) in [("call", call), ("own track", track), ("mix", mixed), ("guests", guests)] {
            XCTAssertGreaterThan(heard.count, 30 * 48_000, name)
            // The ends may be quiet (waiting to start, the mixer's last padding).
            let sounding = heard.drop { $0 == 0 }
            XCTAssertEqual(breaks(Array(sounding.dropLast(4_800))), 0, name)
        }
    }

    /// Two presenters swapping while each laptop's own thread is still in `take`, and the room closing under both.
    func testTwoLaptopsAtOnceAndARoomClosingDoNotShareTheEchoCheck() {
        let core = PresenterSoundCore()
        let block = Self.block
        let call = Self.stereo(Self.music(seed: 2, seconds: 0.01)[...])
        func open() {
            core.said(slot: 1, has: true, on: true)
            core.said(slot: 2, has: true, on: true)
            core.look(.init(shared: 1, name: "Asha", zoomCall: true))
        }
        open()
        DispatchQueue.concurrentPerform(iterations: 4) { who in
            for i in 0..<4_000 {
                let time = 10 + Double(i) * 0.01
                switch who {
                case 0, 1: core.take(slot: who + 1, block, at: time)
                case 2: core.heard(.call, call, at: time)
                default:
                    core.look(.init(shared: 1 + i % 2, name: "Asha", zoomCall: true))
                    if i % 500 == 499 { core.reset(); open() }
                    Thread.sleep(forTimeInterval: 0.000_05)
                }
            }
        }
    }

    func testTheCheckSeesALostAndARepeatedBlock() {
        let tone = (0..<48_000).map { Float(0.25 * sin(2 * .pi * 997 * Double($0) / 48_000)) }
        XCTAssertEqual(breaks(tone), 0)
        var lost = tone; lost.removeSubrange(4_800..<5_280)
        XCTAssertEqual(breaks(lost), 1)
        var repeated = tone; repeated.insert(contentsOf: tone[4_800..<5_280], at: 5_280)
        XCTAssertEqual(breaks(repeated), 1)
    }
}
