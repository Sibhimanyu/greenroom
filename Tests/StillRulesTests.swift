import XCTest

final class StillRulesTests: XCTestCase {
    private func flat(_ v: UInt8) -> StillSignature { StillSignature(luma: [UInt8](repeating: v, count: 64 * 36))! }
    private func rgba(_ w: Int, _ h: Int, _ f: (Int, Int) -> UInt8) -> [UInt8] {
        var a = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h { for x in 0..<w { let v = f(x, y), i = (y * w + x) * 4; a[i] = v; a[i + 1] = v; a[i + 2] = v } }
        return a
    }

    // MARK: signature

    func testSignatureAveragesBlocks() {
        let sig = StillSignature.make(rgba: rgba(256, 144) { x, _ in x < 128 ? 0 : 200 }, width: 256, height: 144, rowBytes: 1024)!
        XCTAssertEqual(sig.luma.count, 2304)
        XCTAssertEqual(sig.luma[0], 0); XCTAssertEqual(sig.luma[63], 200)
        XCTAssertNil(StillSignature.make(rgba: [0, 0, 0, 0], width: 1, height: 1, rowBytes: 4))
        XCTAssertNil(StillSignature(luma: [1, 2, 3]))
    }

    func testNoiseAndACursorAreNotAChangeButTextAndANewSlideAre() {
        let a = flat(120)
        XCTAssertFalse(a.differs(from: StillSignature(luma: a.luma.enumerated().map { $0.offset % 2 == 0 ? $0.element + 1 : $0.element - 1 })!))
        var cursor = a.luma; cursor[500] = 255; cursor[501] = 0
        XCTAssertFalse(a.differs(from: StillSignature(luma: cursor)!))
        var text = a.luma; for i in 0..<12 { text[i * 7] = 20 }
        XCTAssertTrue(a.differs(from: StillSignature(luma: text)!))
        XCTAssertTrue(a.differs(from: flat(135)))
        XCTAssertFalse(a.differs(from: flat(121)))
        XCTAssertTrue(a.differs(from: flat(122)))
    }

    func testTheThresholdsEqualThePages() {
        XCTAssertEqual(StillRules.meanMax, 1.5); XCTAssertEqual(StillRules.cellDelta, 24); XCTAssertEqual(StillRules.cellsMax, 3)
    }

    // MARK: which picture wins

    func testStillStaysForTheSamePictureAndGoesForADifferentOne() {
        let size = CGSize(width: 1920, height: 1080)
        XCTAssertTrue(StillRules.keepStill(still: flat(100), stillSize: size, frame: flat(101), frameSize: size))
        XCTAssertFalse(StillRules.keepStill(still: flat(100), stillSize: size, frame: flat(160), frameSize: size))
    }

    func testAnOtherShapeIsAnotherPictureButASmallerStepIsNot() {
        let still = CGSize(width: 1920, height: 1080)
        XCTAssertTrue(StillRules.keepStill(still: flat(100), stillSize: still, frame: flat(100), frameSize: CGSize(width: 1440, height: 810)))
        XCTAssertFalse(StillRules.keepStill(still: flat(100), stillSize: still, frame: flat(100), frameSize: CGSize(width: 1440, height: 900)))
        XCTAssertFalse(StillRules.keepStill(still: flat(100), stillSize: .zero, frame: flat(100), frameSize: still))
    }

    func testFramesAreLookedAtTenTimesASecond() {
        XCTAssertFalse(StillRules.checkDue(last: 10, now: 10.05))
        XCTAssertTrue(StillRules.checkDue(last: 10, now: 10.1))
    }

    func testConsoleLineSaysSharpStillOnlyWhileOneShows() {
        XCTAssertEqual(StillRules.lineWithSharp("1920\u{00D7}1080 \u{00B7} 30 fps", sharp: false), "1920\u{00D7}1080 \u{00B7} 30 fps")
        XCTAssertEqual(StillRules.lineWithSharp("1920\u{00D7}1080 \u{00B7} 30 fps", sharp: true), "1920\u{00D7}1080 \u{00B7} 30 fps \u{00B7} sharp still")
        XCTAssertEqual(StillRules.lineWithSharp("", sharp: true), "sharp still")
        XCTAssertEqual(StageConsoleRules.presenterSubtitle(quality: nil, fallback: "Streaming", sharp: true), "Streaming \u{00B7} sharp still")
        let q = StageConsoleRules.videoQuality(width: 1920, height: 1080, fps: 30, kbps: 4200, limit: nil, path: .data)
        XCTAssertEqual(StageConsoleRules.presenterSubtitle(quality: q, fallback: "", sharp: true), q.subtitle + " \u{00B7} sharp still")
    }

    // MARK: the still channel

    func testHeaderParsesAndRefusesNonsense() {
        let ok = StillHeader.parse(#"{"type":"still","seq":3,"w":1920,"h":1080,"bytes":500,"mime":"image/png"}"#)
        XCTAssertEqual(ok, StillHeader(seq: 3, width: 1920, height: 1080, bytes: 500, mime: "image/png"))
        XCTAssertNotNil(StillHeader.parse(#"{"type":"still","seq":3,"w":1920,"h":1080,"bytes":500,"mime":"image/jpeg"}"#))
        XCTAssertNil(StillHeader.parse(#"{"type":"still","seq":3,"w":1920,"h":1080,"bytes":500,"mime":"image/gif"}"#))
        XCTAssertNil(StillHeader.parse(#"{"type":"still","seq":3,"w":9000,"h":1080,"bytes":500,"mime":"image/png"}"#))
        XCTAssertNil(StillHeader.parse(#"{"type":"still","seq":3,"w":1920,"h":1080,"bytes":0,"mime":"image/png"}"#))
        XCTAssertNil(StillHeader.parse(#"{"type":"still","seq":3,"w":1920,"h":1080,"bytes":99999999,"mime":"image/png"}"#))
        XCTAssertNil(StillHeader.parse(#"{"type":"slide","seq":3}"#))
        XCTAssertNil(StillHeader.parse("nope"))
    }

    func testAssemblerPutsAStillBackTogetherAndAHeaderDropsAHalfOne() {
        var a = StillAssembler()
        let h = StillHeader(seq: 1, width: 10, height: 10, bytes: 30_000, mime: "image/png")
        XCTAssertEqual(a.receive(Data(count: 5)), .waiting, "bytes before any header are ignored")
        a.begin(h)
        XCTAssertEqual(a.receive(Data(count: 16 * 1024)), .waiting)
        a.begin(StillHeader(seq: 2, width: 10, height: 10, bytes: 100, mime: "image/png"))   // the page started again
        XCTAssertEqual(a.receive(Data(count: 100)), .picture(StillHeader(seq: 2, width: 10, height: 10, bytes: 100, mime: "image/png"), Data(count: 100)))
        XCTAssertEqual(a.receive(Data(count: 1)), .waiting, "done: nothing more is expected")
    }

    func testAssemblerRejectsMoreThanTheHeaderSaid() {
        var a = StillAssembler()
        a.begin(StillHeader(seq: 1, width: 10, height: 10, bytes: 10, mime: "image/png"))
        XCTAssertEqual(a.receive(Data(count: 11)), .rejected)
    }

    // MARK: the connection check

    func testVerdictThresholds() {
        typealias C = ConnectionCheckRules
        XCTAssertEqual(C.verdict(mbps: 6, rttMs: 79), .great)
        XCTAssertEqual(C.verdict(mbps: 18, rttMs: 12), .great)
        XCTAssertEqual(C.verdict(mbps: 6, rttMs: 80), .ok)
        XCTAssertEqual(C.verdict(mbps: 5.9, rttMs: 20), .ok)
        XCTAssertEqual(C.verdict(mbps: 2, rttMs: 300), .ok)
        XCTAssertEqual(C.verdict(mbps: 1.9, rttMs: 20), .weak)
        XCTAssertEqual(C.verdict(mbps: 50, rttMs: 301), .weak)
    }

    func testConsoleAndLogLines() {
        let r = ConnectionCheckRules.Result(mbps: 18.2, rttMs: 12.4, path: .sameNetwork)
        XCTAssertEqual(ConnectionCheckRules.line(r), "Connection: great \u{00B7} 18 Mbps \u{00B7} same Wi-Fi")
        XCTAssertEqual(ConnectionCheckRules.line(.init(mbps: 4.24, rttMs: 90, path: .internet)), "Connection: ok \u{00B7} 4.2 Mbps \u{00B7} over the internet")
        XCTAssertEqual(ConnectionCheckRules.logLine(r), "Connection check: great, 18 Mbps up, round trip 12 ms, same Wi-Fi")
    }

    func testCheckMessageFromThePage() {
        let msg = StageControlMessage.parse(#"{"type":"check","verdict":"great","mbps":18.2,"rtt":12,"path":"same-network"}"#)
        XCTAssertEqual(msg, .check(.init(mbps: 18.2, rttMs: 12, path: .sameNetwork)))
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"check","mbps":1,"rtt":1,"path":"moon"}"#), .unknown)
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"check","rtt":1,"path":"internet"}"#), .unknown)
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"ping","id":7}"#), .ping(7))
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"ping"}"#), .unknown)
        XCTAssertEqual(ConnectionCheckRules.pong(id: 7), #"{"id":7,"type":"pong"}"#)
    }

    func testCapsAnnounceStillsAndTheCheck() {
        XCTAssertTrue(StageControlWords.caps.contains(#""still":true"#))
        XCTAssertTrue(StageControlWords.caps.contains(#""check":true"#))
    }

    func testProbeCountsFromFirstByteToLastAndOnlyForItsOwnId() {
        var p = ConnectionProbe()
        XCTAssertEqual(ConnectionCheckRules.parseProbe(#"{"type":"probe","id":4}"#), .begin(4))
        XCTAssertEqual(ConnectionCheckRules.parseProbe(#"{"type":"probeEnd","id":4}"#), .end(4))
        XCTAssertNil(ConnectionCheckRules.parseProbe(#"{"type":"x","id":4}"#))
        p.received(bytes: 99, now: 1)   // before a begin: ignored
        p.begin(id: 4)
        p.received(bytes: 1_000_000, now: 10)
        p.received(bytes: 1_000_000, now: 10.4)
        p.received(bytes: 500_000, now: 11)
        XCTAssertNil(p.finish(id: 5), "another probe's end")
        let got = p.finish(id: 4)
        XCTAssertEqual(got?.bytes, 2_500_000)
        XCTAssertEqual(got?.ms ?? 0, 1000, accuracy: 0.001)
        XCTAssertEqual(ConnectionProbe.mbps(bytes: 2_500_000, ms: 1000), 20, accuracy: 0.001)
        XCTAssertNil(p.finish(id: 4), "counted once")
        XCTAssertEqual(ConnectionCheckRules.probeResult(id: 4, bytes: 5, ms: 12.34), #"{"bytes":5,"id":4,"ms":12,"type":"probeResult"}"#)
    }
}
