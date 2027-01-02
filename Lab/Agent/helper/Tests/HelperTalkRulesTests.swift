import XCTest

final class HelperTalkRulesTests: XCTestCase {
    private let word = [Float](repeating: 0.3, count: 960)
    private let quiet = [Float](repeating: 0, count: 960)

    /// A made-up queue: 20 ms arrive while 20 ms play, after `backlog` blocks that came at once. Returns what still waits
    /// (frames) after each block, and what was played.
    private func run(backlog: Int, then: [[Float]]) -> (waiting: [Int], played: Int) {
        var queued = 0, played = 0, waiting: [Int] = []
        for (i, block) in (Array(repeating: word, count: backlog) + then).enumerated() {
            if i >= backlog { queued = max(0, queued - 960) }
            let plan = TalkRules.plan(queuedFrames: queued, block: block)
            var out = block.count
            if case .skip = plan { out = 0 }
            if case .shorter(let n) = plan { out = TalkRules.shortened(block, by: n).count }
            queued += out
            played += out
            waiting.append(queued)
        }
        return (waiting, played)
    }

    func testALateOpeningKeepsTheFirstWordAndCatchesUp() {
        XCTAssertEqual(TalkRules.plan(queuedFrames: 0, block: quiet), .all)
        let r = run(backlog: 50, then: Array(repeating: word, count: 200))      // a second queued, then talk with no pause
        XCTAssertGreaterThan(r.waiting[49], 48_000 / 2, "nothing of what was said while opening is thrown away")
        XCTAssertLessThanOrEqual(r.waiting.last!, Int(TalkRules.highSeconds * 48_000) + 960, "the mark, and the block in hand")
        XCTAssertLessThan(r.waiting[49 + 150], 48_000 / 5, "caught up within three seconds of talk")
    }

    func testSilenceGoesFirstAndAHiccupIsMadeUp() {
        XCTAssertEqual(TalkRules.plan(queuedFrames: 48_000, block: quiet), .skip)
        XCTAssertEqual(TalkRules.plan(queuedFrames: 48_000 / 10, block: word), .all, "a bad network may keep this much")
        let r = run(backlog: 15, then: Array(repeating: quiet, count: 20))
        XCTAssertLessThanOrEqual(r.waiting.last!, Int(TalkRules.targetSeconds * 48_000) + 960)
    }

    func testALongTalkNeverGrows() {
        let r = run(backlog: 1, then: Array(repeating: word, count: 3_000))
        XCTAssertLessThanOrEqual(r.waiting.max()!, 960)
        XCTAssertEqual(r.played, 3_001 * 960, "nothing is touched when nothing waits")
        XCTAssertEqual(TalkRules.plan(queuedFrames: 48_000 * 4, block: word), .skip)
    }

    func testShorteningCrossFadesTheMiddle() {
        let ramp = (0..<960).map { Float($0) / 960 }
        let out = TalkRules.shortened(ramp, by: 192)
        XCTAssertEqual(out.count, 768)
        XCTAssertEqual(out.first, 0)
        XCTAssertEqual(out.last, ramp.last)
        XCTAssertFalse(zip(out, out.dropFirst()).contains { abs($1 - $0) > 0.01 }, "no step to click on")
        XCTAssertEqual(TalkRules.shortened(ramp, by: 0), ramp)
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
