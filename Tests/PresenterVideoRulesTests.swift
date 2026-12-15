import XCTest

final class PresenterVideoRulesTests: XCTestCase {
    private func frame(_ n: Int, seq: UInt32, key: Bool = false) -> [PresenterVideoWire.Chunk] {
        let data = Data((0..<n).map { UInt8($0 % 251) })
        return PresenterVideoWire.messages(seq: seq, key: key, timestampMicros: 1_000_000 * UInt64(seq), frame: data).map { PresenterVideoWire.parse($0)! }
    }
    private func feed(_ a: inout PresenterVideoAssembler, _ chunks: [PresenterVideoWire.Chunk]) -> [PresenterVideoAssembler.Output] { chunks.map { a.receive($0) } }

    func testHeaderRoundTripsWithBigTimestamp() {
        let c = PresenterVideoWire.Chunk(seq: 4_000_000_000, key: true, index: 7, timestampMicros: 5_000_000_000_123, total: 99, payload: Data([1, 2, 3]))
        let packed = PresenterVideoWire.pack(c)
        XCTAssertEqual(packed.count, PresenterVideoWire.headerSize + 3)
        XCTAssertEqual(PresenterVideoWire.parse(packed), c)
        XCTAssertNil(PresenterVideoWire.parse(Data(count: PresenterVideoWire.headerSize)))   // no bytes after the header
        XCTAssertNil(PresenterVideoWire.parse(Data([1, 2, 3])))
    }

    func testHeaderIsBigEndianLikeThePage() {
        let packed = PresenterVideoWire.pack(.init(seq: 1, key: false, index: 2, timestampMicros: 3, total: 4, payload: Data([9])))
        XCTAssertEqual([UInt8](packed.prefix(20)), [0, 0, 0, 1, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 3, 0, 0, 0, 4])
    }

    func testFramesAreCutToSixteenKilobytes() {
        let msgs = PresenterVideoWire.messages(seq: 1, key: true, timestampMicros: 0, frame: Data(count: 50_000))
        XCTAssertEqual(msgs.count, 4)
        XCTAssertTrue(msgs.allSatisfy { $0.count <= 16 * 1024 })
    }

    func testReassemblesWholeFrames() {
        var a = PresenterVideoAssembler()
        let outs = feed(&a, frame(50_000, seq: 0, key: true))
        XCTAssertEqual(outs.dropLast(), [.waiting, .waiting, .waiting])
        guard case .frame(let f) = outs.last else { return XCTFail("no frame") }
        XCTAssertEqual(f.data.count, 50_000)
        XCTAssertTrue(f.key)
        XCTAssertEqual(f.data, Data((0..<50_000).map { UInt8($0 % 251) }))
        guard case .frame(let d) = feed(&a, frame(100, seq: 1)).last else { return XCTFail("delta not decoded after a key frame") }
        XCTAssertFalse(d.key)
    }

    func testDeltaBeforeKeyIsDropped() {
        var a = PresenterVideoAssembler()
        XCTAssertEqual(feed(&a, frame(100, seq: 0)), [.dropped(.deltaBeforeKey)])
        guard case .frame = feed(&a, frame(100, seq: 1, key: true)).last else { return XCTFail("key frame not accepted") }
    }

    func testMissingMiddleChunkDropsFrameAndWaitsForKey() {
        var a = PresenterVideoAssembler()
        _ = feed(&a, frame(100, seq: 0, key: true))
        var chunks = frame(50_000, seq: 1)
        chunks.remove(at: 1)
        let outs = feed(&a, chunks)
        XCTAssertEqual(outs.first, .waiting)
        XCTAssertEqual(outs[1], .dropped(.lostChunk))
        XCTAssertEqual(outs.last, .waiting)          // the rest of the dropped frame is quietly ignored
        XCTAssertTrue(a.waitingForKey)
        XCTAssertEqual(feed(&a, frame(100, seq: 2)), [.dropped(.deltaBeforeKey)])   // deltas are no good until a key frame
        guard case .frame = feed(&a, frame(100, seq: 3, key: true)).last else { return XCTFail("recovery on a key frame") }
        XCTAssertFalse(a.waitingForKey)
    }

    func testOutOfOrderChunksDropTheFrame() {
        var a = PresenterVideoAssembler()
        _ = feed(&a, frame(100, seq: 0, key: true))
        var chunks = frame(50_000, seq: 1)
        chunks.swapAt(1, 2)
        XCTAssertEqual(feed(&a, chunks)[1], .dropped(.lostChunk))
    }

    func testFrameThatEndsEarlyIsDroppedWhenTheNextBegins() {
        var a = PresenterVideoAssembler()
        _ = feed(&a, frame(100, seq: 0, key: true))
        let first = frame(50_000, seq: 1)
        _ = a.receive(first[0])
        XCTAssertEqual(a.receive(frame(100, seq: 2)[0]), .dropped(.incomplete))
    }

    func testSkippedFrameNumberIsAGapButAKeyFrameStillDecodes() {
        var a = PresenterVideoAssembler()
        _ = feed(&a, frame(100, seq: 0, key: true))
        XCTAssertEqual(feed(&a, frame(100, seq: 5)), [.dropped(.gap)])          // a delta after a gap
        guard case .frame = feed(&a, frame(100, seq: 9, key: true)).last else { return XCTFail("a key frame heals a gap") }
    }

    func testOversizeAndEmptyFramesAreRefused() {
        var a = PresenterVideoAssembler()
        let big = PresenterVideoWire.Chunk(seq: 0, key: true, index: 0, timestampMicros: 0, total: PresenterVideoWire.maxFrame + 1, payload: Data(count: 10))
        XCTAssertEqual(a.receive(big), .dropped(.oversize))
        let none = PresenterVideoWire.Chunk(seq: 1, key: true, index: 0, timestampMicros: 0, total: 0, payload: Data(count: 10))
        XCTAssertEqual(a.receive(none), .dropped(.oversize))
    }

    func testPayloadLongerThanTotalIsDropped() {
        var a = PresenterVideoAssembler()
        let c = PresenterVideoWire.Chunk(seq: 0, key: true, index: 0, timestampMicros: 0, total: 5, payload: Data(count: 10))
        XCTAssertEqual(a.receive(c), .dropped(.lostChunk))
    }

    func testSequenceNumbersWrap() {
        var a = PresenterVideoAssembler()
        _ = feed(&a, frame(10, seq: UInt32.max, key: true))
        guard case .frame = feed(&a, frame(10, seq: 0)).last else { return XCTFail("seq wraps without a gap") }
    }

    func testStatsReportRateSizeAndDrops() {
        var s = PresenterDataStats()
        XCTAssertNil(s.take(now: 0))                     // the first call only starts the clock
        s.pictureShown(width: 1920, height: 1080)
        for _ in 0..<60 { s.frameReceived(bytes: 20_000) }
        s.frameDropped(); s.keyRequested()
        let r = s.take(now: 2)
        XCTAssertEqual(r?.width, 1920); XCTAssertEqual(r?.fps, 30); XCTAssertEqual(r?.kbps, 4800); XCTAssertEqual(r?.dropped, 1); XCTAssertEqual(r?.keyRequests, 1)
        XCTAssertNil(s.take(now: 4))                     // nothing arrived: not flowing
    }

    func testPathWordsAndConsoleLine() {
        XCTAssertEqual(PresenterVideoPath.data.word, "steady")
        XCTAssertEqual(PresenterVideoPath.track.word, "adaptive")
        let q = StageConsoleRules.videoQuality(width: 1920, height: 1080, fps: 30, kbps: 5000, limit: "none", path: .data)
        XCTAssertEqual(q.subtitle, "1920\u{00D7}1080 \u{00B7} 30 fps \u{00B7} 5.0 Mbps \u{00B7} steady")
        XCTAssertTrue(StageConsoleRules.videoQuality(width: 1280, height: 720, fps: 12, kbps: 900, limit: "none", path: .track).subtitle.hasSuffix("\u{00B7} adaptive"))
        XCTAssertEqual(StageConsoleRules.videoQuality(width: 1920, height: 1080, fps: 30, kbps: 5000, limit: "none").subtitle, "1920\u{00D7}1080 \u{00B7} 30 fps \u{00B7} 5.0 Mbps")
    }

    func testControlMessagesForTheVideoPath() {
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"video","path":"data","w":1920}"#), .video(.data))
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"video","path":"track"}"#), .video(.track))
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"video","path":"x"}"#), .unknown)
        XCTAssertTrue(StageControlWords.caps.contains("videoData"))
    }

    func testLogLineSaysWhichPath() {
        let s = PresenterDataStats.Sample(width: 1920, height: 1080, fps: 29.6, kbps: 4900, dropped: 2, keyRequests: 1)
        let line = PresenterVideoWords.dataLogLine(s, kbpsText: "4.9 Mbps", page: nil)
        XCTAssertTrue(line.hasPrefix("Presenter video: got 1920x1080@30 4.9 Mbps, dropped 2, key requests 1"))
        XCTAssertTrue(line.hasSuffix("data link (steady)"))
        var sample = PresenterVideoSample(); sample.width = 1280; sample.height = 720
        XCTAssertTrue(PresenterVideoStatsRules.logLine(sample, kbps: 900, lostDelta: 0, page: nil).hasSuffix("media track (adaptive)"))
    }

    func testFirstIntervalNeverReportsNonsenseFPS() {
        var s = PresenterDataStats()
        XCTAssertNil(s.take(now: 10))
        s.pictureShown(width: 640, height: 412)
        for _ in 0..<135 { s.frameReceived(bytes: 1_000) }
        XCTAssertNil(s.take(now: 10.2), "under a second: the counts keep adding up, nothing is reported")
        let r = s.take(now: 11)
        XCTAssertEqual(r?.fps, 60, "a burst that waited in the channel is capped at the 60 fps that is asked for")
        for _ in 0..<20 { s.frameReceived(bytes: 1_000) }
        XCTAssertEqual(s.take(now: 12)?.fps, 20)
    }

    func testPageTimingLogLine() {
        let m = StageControlMessage.parse(#"{"type":"timing","ms":{"knock":120,"allowed":3000,"ice":3400,"firstEncoded":9400},"pair":"host/host","path":"data"}"#)
        guard case .timing(let t) = m else { return XCTFail("not a timing message") }
        XCTAssertEqual(t.logLine, "Presenter timing (page, from the code): knock sent 120 ms, allowed 3.0 s, connected 3.4 s (host/host), first encoded 9.4 s, data path")
    }

    func testMacFirstPictureClockLogsOncePerShare() {
        var c = FirstPictureClock(joinedAt: 100)
        XCTAssertNil(c.picture(now: 101), "no hello yet: nothing to time")
        c.hello(now: 104)
        XCTAssertEqual(c.picture(now: 105.5), "Presenter timing (Mac): join to first picture 5.50 s, hello to first picture 1.50 s")
        XCTAssertNil(c.picture(now: 106))
        c.hello(now: 200)
        XCTAssertNotNil(c.picture(now: 201))
    }

    func testCaptureNumbersAndTheSmallWindowNote() {
        let s = StagePageStats(["w": 640, "h": 412, "fps": 20, "capture": ["w": 640, "h": 413, "fps": 30, "surface": "window", "cfgW": 640, "cfgH": 412, "latency": "quality", "mode": "variable"], "small": true])
        XCTAssertEqual(s.captureWords, "capture 640x413@30 window, encoder set to 640x412 quality/variable, small window")
        XCTAssertTrue(s.small)
        XCTAssertNil(StagePageStats(["w": 1280]).captureWords)
        let q = StageConsoleRules.videoQuality(width: 640, height: 412, fps: 20, kbps: 100, limit: "none", path: .data, small: true)
        XCTAssertEqual(q.warning, StageConsoleRules.smallCaptureLine)
        XCTAssertEqual(StageConsoleRules.videoQuality(width: 1670, height: 1080, fps: 20, kbps: 500, limit: "none", path: .data).warning, nil)
    }
}
