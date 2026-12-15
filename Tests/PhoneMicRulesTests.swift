import XCTest

/// Spec: studio-recording R122 (the Wi-Fi phone's microphone as its own voice track).
final class PhoneMicRulesTests: XCTestCase {

    // R122.3: the voice is "<phone name> mic".
    func testVoiceName() {
        XCTAssertEqual(PhoneMicRules.voiceName(cardName: "Sibhi\u{2019}s iPhone (Wi-Fi)"), "Sibhi\u{2019}s iPhone mic")
        XCTAssertEqual(PhoneMicRules.voiceName(cardName: "  "), "Phone mic")
        XCTAssertEqual(PhoneMicRules.voiceName(cardName: "Pixel"), "Pixel mic")
    }

    // R122.4: any paired phone means a take opens its voice files.
    func testTakeWantsPhoneMic() {
        XCTAssertFalse(PhoneMicRules.takeWantsPhoneMic(pairedPhones: 0))
        XCTAssertTrue(PhoneMicRules.takeWantsPhoneMic(pairedPhones: 1))
    }

    func testPCMToFloats() {
        let data = Data([0x00, 0x00, 0xFF, 0x7F, 0x00, 0x80])   // 0, 32767, -32768
        let f = PhoneMicRules.floats(pcm16: data)
        XCTAssertEqual(f.count, 3)
        XCTAssertEqual(f[0], 0)
        XCTAssertEqual(f[1], 32767 / 32768, accuracy: 1e-6)
        XCTAssertEqual(f[2], -1, accuracy: 1e-6)
    }

    func testLevel() {
        XCTAssertEqual(PhoneMicRules.levelDB([0, 0]), -.infinity)
        XCTAssertEqual(PhoneMicRules.levelDB([0.5, -0.1]), -6.0206, accuracy: 0.001)
    }

    func testStretchedKeepsEndsAndLength() {
        let s: [Float] = (0..<100).map { Float($0) }
        let longer = PhoneMicRules.stretched(s, to: 101)
        XCTAssertEqual(longer.count, 101)
        XCTAssertEqual(longer.first, 0); XCTAssertEqual(longer.last!, 99, accuracy: 1e-4)
        XCTAssertEqual(PhoneMicRules.stretched(s, to: 100), s)
        XCTAssertEqual(PhoneMicRules.stretched(s, to: 99).count, 99)
    }

    // The wire: kinds 4 and 5 are audio; the format message and the "no microphone" message parse.
    func testWireAudio() {
        XCTAssertTrue(WifiCamWire.FrameKind.opus.isAudio)
        XCTAssertTrue(WifiCamWire.FrameKind.pcm16.isAudio)
        XCTAssertFalse(WifiCamWire.FrameKind.jpeg.isAudio)
        var d = WifiCamWire.frameHeaderBytes(kind: .opus, timestampMicros: 123_456)
        d.append(contentsOf: [1, 2, 3])
        let h = WifiCamWire.parseFrameHeader(d)
        XCTAssertEqual(h?.kind, .opus)
        XCTAssertEqual(h?.timestampMicros, 123_456)
        XCTAssertEqual(WifiCamWire.parsePhoneMessage(#"{"type":"audio","codec":"opus","rate":48000,"channels":1}"#),
                       .audio(.init(codec: "opus", rate: 48000, channels: 1)))
        XCTAssertEqual(WifiCamWire.parsePhoneMessage(#"{"type":"audio","codec":"mp3","rate":48000}"#), .unknown)
        XCTAssertEqual(WifiCamWire.parsePhoneMessage(#"{"type":"audioOff","reason":"denied"}"#), .audioOff("denied"))
    }
}

/// The drift math (R122.6): the file stays continuous, the phone's clock is followed, a real gap is kept.
final class PhoneAudioAlignerTests: XCTestCase {
    private let block = 960   // 20 ms

    /// Plays `count` blocks. The phone's audio clock runs `ppm` fast; arrival adds `jitter(i)` seconds on a base delay.
    private func run(count: Int, ppm: Double, jitter: (Int) -> Double = { _ in 0 }) -> (PhoneAudioAligner, [PhoneAudioAligner.Placement], Double) {
        var a = PhoneAudioAligner()
        var out: [PhoneAudioAligner.Placement] = []
        var stamp = 5.0
        var arrival = 100.0
        for i in 0..<count {
            // The phone's clock advances 20 ms of ITS time per block; ours advances by 20 ms / (1 + ppm).
            out.append(a.place(stampSeconds: stamp, frames: block, arrival: arrival + jitter(i)))
            stamp += 0.020
            arrival += 0.020 / (1 + ppm * 1e-6)
        }
        return (a, out, stamp)
    }

    func testFirstBlockSitsAtItsArrivalMappedStamp() {
        var a = PhoneAudioAligner()
        let p = a.place(stampSeconds: 5, frames: block, arrival: 100.01)
        XCTAssertEqual(p.hostStart, 100.01, accuracy: 1e-9)
        XCTAssertEqual(p.outFrames, block)
        XCTAssertFalse(p.reanchored)
    }

    // Jitter in arrival never shows: blocks are written back to back.
    func testJitterGivesContinuousBlocks() {
        let (_, placements, _) = run(count: 200, ppm: 0) { i in i % 3 == 0 ? 0.030 : (i % 5 == 0 ? 0.012 : 0) }
        for i in 1..<placements.count {
            let previous = placements[i - 1]
            let gap = placements[i].hostStart - (previous.hostStart + Double(previous.outFrames) / 48_000)
            XCTAssertEqual(gap, 0, accuracy: 1e-9, "block \(i)")
            XCTAssertFalse(placements[i].reanchored)
        }
    }

    // A phone clock 100 ppm fast (our clock slower): over 10 minutes the output length tracks the Mac's time within 20 ms.
    func testFastPhoneClockIsFollowed() {
        let blocks = 30_000   // 10 minutes of 20 ms
        let (a, placements, _) = run(count: blocks, ppm: 100)
        let written = placements.map(\.outFrames).reduce(0, +)
        XCTAssertEqual(written, a.written)
        let macSeconds = Double(blocks) * 0.020 / (1 + 100e-6)
        let outSeconds = Double(written) / 48_000
        XCTAssertEqual(outSeconds, macSeconds, accuracy: 0.03)
        // Nothing was a hard re-anchor, and no block was changed by more than 0.5 percent.
        XCTAssertTrue(placements.allSatisfy { !$0.reanchored })
        XCTAssertTrue(placements.allSatisfy { abs($0.outFrames - block) <= max(1, Int(Double(block) * PhoneAudioAligner.maxStretch)) })
    }

    // A slow phone clock too (squeeze the other way).
    func testSlowPhoneClockIsFollowed() {
        let blocks = 30_000
        let (a, _, _) = run(count: blocks, ppm: -100)
        XCTAssertEqual(Double(a.written) / 48_000, Double(blocks) * 0.020 / (1 - 100e-6), accuracy: 0.03)
    }

    // A stall of a second is a real gap: the next block lands at its stamp, so the file has the silence.
    func testStallReanchors() {
        var a = PhoneAudioAligner()
        var stamp = 5.0, arrival = 100.0
        for _ in 0..<50 { _ = a.place(stampSeconds: stamp, frames: block, arrival: arrival); stamp += 0.02; arrival += 0.02 }
        stamp += 1.0; arrival += 1.0   // the phone's stamps jump a second ahead
        // Arrival is also later; offset is unchanged, so the nominal host time is a second on.
        let p = a.place(stampSeconds: stamp, frames: block, arrival: arrival)
        XCTAssertTrue(p.reanchored)
        XCTAssertEqual(p.hostStart, 100.0 + 50 * 0.02 + 1.0, accuracy: 0.002)
    }

    // The least-delay offset only moves down at once and up slowly (a late first block does not shift everything later).
    func testOffsetFindsTheFastestArrival() {
        var a = PhoneAudioAligner()
        _ = a.place(stampSeconds: 5.00, frames: block, arrival: 100.050)   // late
        _ = a.place(stampSeconds: 5.02, frames: block, arrival: 100.025)   // best
        _ = a.place(stampSeconds: 5.04, frames: block, arrival: 100.080)   // late again
        XCTAssertEqual(a.currentOffset!, 95.005, accuracy: 0.0005)
    }
}

/// R122.7, R122.8: how the editor and the console treat the phone's voice.
final class PhoneMicVoiceTests: XCTestCase {
    private func entry(_ name: String, beside: Bool? = nil) -> VoiceEntry {
        VoiceEntry(name: name, userID: 0, file: "\(name).m4a", firstHeardMs: 0, secondsHeard: 1, beside: beside)
    }

    func testBesideListRoundTripsAndOldListsDecode() throws {
        let list = [entry("Sam (you)"), entry("Pixel mic", beside: true)]
        let back = try XCTUnwrap(VoiceStore.decode(try XCTUnwrap(VoiceStore.encode(list))))
        XCTAssertEqual(back, list)
        let old = #"[{"file":"A.m4a","firstHeardMs":0,"name":"A","secondsHeard":1,"userID":1}]"#
        XCTAssertNil(VoiceStore.decode(Data(old.utf8))?.first?.beside)
    }

    func testOnlyPhoneVoicesPlayBesideTheRecordingSound() {
        XCTAssertTrue(VoiceLaneOrder.besideRecordingSound([entry("Pixel mic", beside: true)]))
        XCTAssertFalse(VoiceLaneOrder.besideRecordingSound([entry("Sam (you)"), entry("Pixel mic", beside: true)]))
        XCTAssertFalse(VoiceLaneOrder.besideRecordingSound([entry("Shared sound - You")]))
        XCTAssertFalse(VoiceLaneOrder.besideRecordingSound([]))
    }

    func testPhoneVoiceStartsMuted() {
        XCTAssertTrue(VoiceLaneOrder.startsMuted(entry("Pixel mic", beside: true)))
        XCTAssertFalse(VoiceLaneOrder.startsMuted(entry("Sam (you)")))
    }

    func testConsoleRowAppearsWithThePhoneAndNamesItsNote() {
        XCTAssertEqual(StageConsoleRules.soundRows(recordsMacSound: false).map(\.id), ["microphone"])
        let rows = StageConsoleRules.soundRows(recordsMacSound: false, phoneMic: "Pixel mic")
        XCTAssertEqual(rows.map(\.id), ["microphone", "phoneMic"])
        XCTAssertEqual(rows.last?.title, "Pixel mic")
        XCTAssertEqual(rows.last?.note, "Recorded on its own track")
        XCTAssertNil(rows.first?.note)
        XCTAssertTrue(PhoneMicRules.showsRow(connected: true, sendingAudio: true))
        XCTAssertFalse(PhoneMicRules.showsRow(connected: true, sendingAudio: false))
    }

    func testCoHostLevelsIncludeThePhone() throws {
        typealias R = CoHostRules
        let body = try XCTUnwrap(R.levelsBody(microphone: 0.2, macSound: nil, phoneMic: 0.634, previous: (0.2, nil)))
        let levels = (try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any]))["levels"] as? [String: Double]
        XCTAssertEqual(levels?["phoneMic"] ?? 0, 0.63, accuracy: 0.0001)
        // Unchanged phone and mic: nothing to send.
        XCTAssertNil(R.levelsBody(microphone: 0.2, macSound: nil, phoneMic: 0.634, previousPhone: 0.63, previous: (0.2, nil)))
    }
}
