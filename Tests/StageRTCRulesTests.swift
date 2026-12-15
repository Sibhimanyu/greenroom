import XCTest
@testable import GreenroomTests

/// docs/specs/stage-webrtc.md: signals, the event stream, the data channels, the upload, the host's state machine.
final class StageRTCRulesTests: XCTestCase {
    private func data(_ s: String) -> Data { Data(s.utf8) }

    // MARK: signals

    func testDecodesAnOfferForTheHost() {
        let s = StageSignalRules.decode(data(#"{"to":"host","type":"offer","data":{"type":"offer","sdp":"v=0"},"seq":4}"#))
        XCTAssertEqual(s, StageSignal(payload: .offer(sdp: "v=0"), seq: 4))
    }

    func testSignalForThePresenterIsIgnoredAndMissingToIsAccepted() {
        XCTAssertNil(StageSignalRules.decode(data(#"{"to":"presenter","type":"bye"}"#)))
        XCTAssertEqual(StageSignalRules.decode(data(#"{"type":"joined"}"#))?.payload, .joined)
    }

    func testIceCandidateAndTheEndMarker() {
        let s = StageSignalRules.decode(data(#"{"to":"host","type":"ice","data":{"candidate":"candidate:1 1 udp 1 abcd.local 5000 typ host","sdpMid":"0","sdpMLineIndex":0}}"#))
        XCTAssertEqual(s?.payload, .ice(candidate: "candidate:1 1 udp 1 abcd.local 5000 typ host", sdpMid: "0", sdpMLineIndex: 0))
        XCTAssertEqual(StageSignalRules.decode(data(#"{"type":"ice","data":{}}"#))?.payload, .ice(candidate: "", sdpMid: nil, sdpMLineIndex: 0))
    }

    func testRejectsBadSignals() {
        XCTAssertNil(StageSignalRules.decode(data("not json")))
        XCTAssertNil(StageSignalRules.decode(data(#"{"type":"offer","data":{}}"#)))                       // no sdp
        XCTAssertNil(StageSignalRules.decode(data(#"{"type":"offer","data":{"sdp":""}}"#)))
        XCTAssertNil(StageSignalRules.decode(data(#"{"type":"nope"}"#)))
        XCTAssertNil(StageSignalRules.decode(data(#"{"type":"ice","data":{"candidate":"x","sdpMLineIndex":500}}"#)))
        let huge = String(repeating: "a", count: StageSignalRules.maxSDPBytes + 1)
        XCTAssertNil(StageSignalRules.decode(data(#"{"type":"offer","data":{"sdp":"\#(huge)"}}"#)))
    }

    func testEncodeAnswerAndCandidateForThePresenter() throws {
        let a = try JSONSerialization.jsonObject(with: StageSignalRules.encode(.answer(sdp: "v=0"))) as? [String: Any]
        XCTAssertEqual(a?["to"] as? String, "presenter")
        XCTAssertEqual(a?["type"] as? String, "answer")
        XCTAssertEqual((a?["data"] as? [String: Any])?["sdp"] as? String, "v=0")
        let i = try JSONSerialization.jsonObject(with: StageSignalRules.encode(.ice(candidate: "c", sdpMid: "0", sdpMLineIndex: 1))) as? [String: Any]
        XCTAssertEqual((i?["data"] as? [String: Any])?["sdpMLineIndex"] as? Int, 1)
    }

    func testPollingReadsArraysAndWrappersAndNewestSeq() {
        let json = #"{"signals":[{"seq":2,"to":"host","type":"joined"},{"seq":3,"signal":{"to":"host","type":"bye"}},{"seq":4,"to":"presenter","type":"bye"},{"junk":1}]}"#
        let r = StageSignalRules.decodePoll(data(json))
        XCTAssertEqual(r.signals.map(\.payload), [.joined, .bye])
        XCTAssertEqual(r.signals.map(\.seq), [2, 3])
        XCTAssertEqual(r.newestSeq, 4)
        XCTAssertEqual(StageSignalRules.decodePoll(data(#"[{"seq":9,"type":"joined"}]"#)).newestSeq, 9)
        XCTAssertTrue(StageSignalRules.decodePoll(data("???")).signals.isEmpty)
    }

    // MARK: addresses and codes

    func testURLs() {
        let u = StageSignalRules.url(origin: "https://x.example/", path: ["ABC234", "stream"], query: [("role", "host")])
        XCTAssertEqual(u?.absoluteString, "https://x.example/api/stage/ABC234/stream?role=host")
        XCTAssertEqual(StageSignalRules.url(origin: "https://x.example", path: ["session"])?.path, "/api/stage/session")
    }

    func testPresenterCode() {
        XCTAssertEqual(StageSignalRules.decodePresenterCode(data(#"{"presenterCode":"ABC234"}"#)), "ABC234")
        XCTAssertNil(StageSignalRules.decodePresenterCode(data(#"{"presenterCode":"a b"}"#)))
        XCTAssertNil(StageSignalRules.decodePresenterCode(data(#"{}"#)))
        XCTAssertEqual(StageSignalRules.displayCode("ABC234"), "ABC 234")
    }

    func testIceServersAreTheContractsTwoStunAndNoTurn() {
        XCTAssertEqual(StageSignalRules.iceServerURLs, ["stun:stun.l.google.com:19302", "stun:stun1.l.google.com:19302"])
    }

    func testGoneAndRetry() {
        XCTAssertTrue(StageSignalRules.isGone(status: 404))
        XCTAssertFalse(StageSignalRules.isGone(status: 500))
        XCTAssertEqual((0...8).map { StageSignalRules.retryDelay(failures: $0) }, [1, 1, 2, 4, 8, 16, 30, 30, 30])
    }

    // MARK: server-sent events

    func testSSEParserClosesAnEventAtABlankLine() {
        var p = SSEParser()
        XCTAssertNil(p.feed(": keep-alive"))
        XCTAssertNil(p.feed("id: 7"))
        XCTAssertNil(p.feed("event: signal"))
        XCTAssertNil(p.feed("data: {\"type\":\"joined\"}"))
        XCTAssertEqual(p.feed(""), SSEParser.Event(name: "signal", data: #"{"type":"joined"}"#, id: "7"))
        XCTAssertNil(p.feed(""))   // nothing pending
        XCTAssertNil(p.feed("data:two"))
        XCTAssertNil(p.feed("data: lines"))
        XCTAssertEqual(p.feed("")?.data, "two\nlines")
    }

    // MARK: control, slides, chunks

    func testControlMessages() {
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"hello","mode":"pdf"}"#), .hello(mode: "pdf"))
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"hello","mode":"other"}"#), .unknown)
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"goto","slide":3}"#), .goTo(3))
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"goto","slide":-1}"#), .unknown)
        XCTAssertEqual(StageControlMessage.parse("nonsense"), .unknown)
        XCTAssertEqual(StageControlWords.loaded(count: 12), #"{"count":12,"type":"loaded"}"#)
        XCTAssertEqual(StageControlWords.png(n: 2, size: 10), #"{"n":2,"size":10,"type":"png"}"#)
    }

    func testSlideRequest() {
        XCTAssertEqual(StageSlideRequest.parse(#"{"type":"slide","n":4,"w":1280}"#), StageSlideRequest(n: 4, width: 1280))
        XCTAssertEqual(StageSlideRequest.parse(#"{"type":"slide","n":0,"w":99999}"#)?.width, 4096)
        XCTAssertEqual(StageSlideRequest.parse(#"{"type":"slide","n":0}"#)?.width, 1920)
        XCTAssertNil(StageSlideRequest.parse(#"{"type":"slide","n":-1}"#))
        XCTAssertNil(StageSlideRequest.parse(#"{"type":"png"}"#))
    }

    func testChunkRanges() {
        XCTAssertEqual(StageChunking.ranges(count: 0), [])
        XCTAssertEqual(StageChunking.ranges(count: 10, chunk: 4), [0..<4, 4..<8, 8..<10])
        let r = StageChunking.ranges(count: 40_000)
        XCTAssertEqual(r.count, 3)
        XCTAssertTrue(r.allSatisfy { $0.count <= 16 * 1024 })
        XCTAssertEqual(r.reduce(0) { $0 + $1.count }, 40_000)
    }

    // MARK: upload

    func testUploadAssemblesAWholeFile() {
        var a = StageUploadAssembler()
        XCTAssertEqual(a.receive(text: #"{"type":"file","name":"../deck.pdf","size":30,"mime":"application/pdf"}"#), .begin(name: "deck.pdf", size: 30))
        XCTAssertEqual(a.receive(binary: 16), .write)
        XCTAssertEqual(a.receive(binary: 14), .write)
        XCTAssertEqual(a.receive(text: #"{"type":"end"}"#), .finished(received: 30))
        XCTAssertFalse(a.isOpen)
    }

    func testUploadRefusals() {
        var a = StageUploadAssembler()
        guard case .reject = a.receive(text: #"{"type":"file","name":"a.pdf","size":0}"#) else { return XCTFail() }
        guard case .reject = a.receive(text: #"{"type":"file","name":"a.pdf","size":\#(StageUploadAssembler.maxBytes + 1)}"#) else { return XCTFail() }
        // short file
        _ = a.receive(text: #"{"type":"file","name":"a.pdf","size":20}"#)
        _ = a.receive(binary: 10)
        guard case .reject = a.receive(text: #"{"type":"end"}"#) else { return XCTFail() }
        XCTAssertFalse(a.isOpen)
        // too many bytes
        _ = a.receive(text: #"{"type":"file","name":"a.pdf","size":5}"#)
        guard case .reject = a.receive(binary: 6) else { return XCTFail() }
        // a second header while one is open
        _ = a.receive(text: #"{"type":"file","name":"a.pdf","size":5}"#)
        guard case .reject = a.receive(text: #"{"type":"file","name":"b.pdf","size":5}"#) else { return XCTFail() }
        // stray messages
        XCTAssertEqual(a.receive(binary: 3), .nothing)
        XCTAssertEqual(a.receive(text: #"{"type":"end"}"#), .nothing)
    }

    // MARK: the host's link

    func testHostLinkWalk() {
        typealias L = StageHostLink
        var s = L.State.noCode
        s = L.reduce(s, .presenterJoined); XCTAssertEqual(s, .noCode)          // nothing without a code
        s = L.reduce(s, .codeReady); XCTAssertEqual(s, .waiting)
        s = L.reduce(s, .presenterJoined); XCTAssertEqual(s, .connecting)
        s = L.reduce(s, .offerReceived); XCTAssertEqual(s, .connecting)
        s = L.reduce(s, .iceConnected); XCTAssertEqual(s, .connected)
        s = L.reduce(s, .offerReceived); XCTAssertEqual(s, .connected)          // renegotiation keeps it
        s = L.reduce(s, .iceDisconnected); XCTAssertEqual(s, .connecting)
        s = L.reduce(s, .iceConnected); XCTAssertEqual(s, .connected)
        s = L.reduce(s, .presenterJoined); XCTAssertEqual(s, .connecting)       // a new presenter replaces the old
        s = L.reduce(s, .iceFailed); XCTAssertEqual(s, .waiting)
        s = L.reduce(s, .offerReceived); XCTAssertEqual(s, .connecting)
        s = L.reduce(s, .bye); XCTAssertEqual(s, .waiting)
        s = L.reduce(s, .codeReady); XCTAssertEqual(s, .waiting)                // a new code drops everyone
        s = L.reduce(.connected, .codeReady); XCTAssertEqual(s, .waiting)
        s = L.reduce(.connected, .codeLost); XCTAssertEqual(s, .noCode)
    }

    func testStatusOverrideOnlyWhileConnecting() {
        XCTAssertEqual(StageHostLink.statusOverride(link: .connecting, feedIsWaiting: true), "Connecting\u{2026}")
        XCTAssertNil(StageHostLink.statusOverride(link: .connecting, feedIsWaiting: false))
        XCTAssertNil(StageHostLink.statusOverride(link: .waiting, feedIsWaiting: true))
    }
}
