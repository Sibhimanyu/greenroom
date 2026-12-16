import XCTest

final class StillRulesTests: XCTestCase {
    // MARK: the page decides

    func testMotionIsTheOnlyWayTheMacDropsAStill() {
        XCTAssertTrue(StillRules.isMotion(#"{"type":"motion"}"#))
        XCTAssertFalse(StillRules.isMotion(#"{"type":"still","seq":1,"w":10,"h":10,"bytes":5,"mime":"image/png"}"#))
        XCTAssertFalse(StillRules.isMotion("nope"))
        XCTAssertNil(StillHeader.parse(#"{"type":"motion"}"#))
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

    func testAStillWithNoVideoIsThePicture() {
        func at(held: Bool = false, host: Bool = false, card: Bool = false, slide: Bool = false, video: Bool = false) -> StillRules.Placement {
            StillRules.placement(videoHeld: held, hostSlideUp: host, cardUp: card, macSlideUp: slide, hasVideo: video)
        }
        XCTAssertEqual(at(), .alone, "the page's encoder gave nothing: the console, the room and the cards still get a picture")
        XCTAssertEqual(at(video: true), .overVideo)
        XCTAssertEqual(at(card: true, slide: true, video: true), .alone, "a new share after Stop replaces the card")
        XCTAssertEqual(at(held: true, video: true), .drop, "after Stop, before the next hello")
        XCTAssertEqual(at(host: true, video: true), .drop)
        XCTAssertEqual(at(slide: true, video: true), .drop, "a late still never covers a PDF slide")
    }
}
