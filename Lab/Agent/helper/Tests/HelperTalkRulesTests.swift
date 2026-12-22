import XCTest

final class HelperTalkRulesTests: XCTestCase {
    func testTheQueueHoldsWhatArrivesWhileTheSpeakerOpens() {
        XCTAssertTrue(TalkRules.accepts(queuedFrames: 0))
        XCTAssertTrue(TalkRules.accepts(queuedFrames: 48_000 * 2), "two seconds of backlog after a slow start is kept")
        XCTAssertFalse(TalkRules.accepts(queuedFrames: 48_000 * 4))
    }

    func testSilentOutput() {
        XCTAssertTrue(TalkRules.outputIsSilent(muted: true, volume: 0.8))
        XCTAssertTrue(TalkRules.outputIsSilent(muted: false, volume: 0))
        XCTAssertFalse(TalkRules.outputIsSilent(muted: false, volume: 0.5))
        XCTAssertFalse(TalkRules.outputIsSilent(muted: nil, volume: nil), "an output that cannot say is not called muted")
    }

    func testTheFirstChannelOfAManyChannelInputIsTaken() {
        var voice: [Float] = [0.1, 0.2, 0.3], other: [Float] = [0.9, 0.9, 0.9]
        voice.withUnsafeMutableBufferPointer { v in
            other.withUnsafeMutableBufferPointer { o in
                var channels = [v.baseAddress!] + Array(repeating: o.baseAddress!, count: 8)
                channels.withUnsafeMutableBufferPointer { c in
                    XCTAssertEqual(TalkRules.firstChannel(c.baseAddress!, frames: 3, interleavedStride: 1), [0.1, 0.2, 0.3])
                }
            }
        }
    }

    /// The control room's encoder into the tester's decoder: a tone comes out as sound, one 20 ms block per packet.
    func testEncodedVoiceDecodesToSound() throws {
        let encoder = try XCTUnwrap(OpusEncoder()), decoder = try XCTUnwrap(OpusPacketDecoder(channels: 1))
        for i in 0..<10 {
            let block = (0..<960).map { Float(0.5 * sin(2 * Double.pi * 440 * Double(i * 960 + $0) / 48_000)) }
            let out = decoder.decode(try XCTUnwrap(encoder.encode(block)))
            guard i > 0 else { continue }      // the codec's own priming
            XCTAssertEqual(out.count, 960)
            XCTAssertGreaterThan((out.reduce(Float(0)) { $0 + $1 * $1 } / Float(out.count)).squareRoot(), 0.25)
        }
    }
}
