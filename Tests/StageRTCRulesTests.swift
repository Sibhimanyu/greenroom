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

    func testSignalForThePresenterIsIgnored() {
        // The server's bye to a replaced presenter (data.reason); never meant for the host.
        XCTAssertNil(StageSignalRules.decode(data(#"{"seq":5,"to":"presenter","type":"bye","data":{"reason":"replaced"}}"#)))
    }

    // Copied from the live service (a real `joined`, `ice` and `bye` as the SSE stream and the polling answer send them).
    private let liveICE = #"{"seq":2,"to":"host","type":"ice","data":{"candidate":"candidate:1 1 udp 2113937151 1b2c3d4e-0000-4000-8000-aabbccddeeff.local 51234 typ host generation 0 ufrag Zk3q network-cost 999","sdpMid":"0","sdpMLineIndex":0,"usernameFragment":"Zk3q"}}"#

    func testJoinedIsEmptyDataAndByeFromThePageHasNoReason() {
        XCTAssertEqual(StageSignalRules.decode(data(#"{"seq":1,"to":"host","type":"joined","data":{}}"#)), StageSignal(payload: .joined, seq: 1))
        XCTAssertEqual(StageSignalRules.decode(data(#"{"seq":3,"to":"host","type":"bye","data":{}}"#)), StageSignal(payload: .bye, seq: 3))
    }

    func testIceCandidateInitWithUsernameFragment() {
        let s = StageSignalRules.decode(data(liveICE))
        XCTAssertEqual(s?.payload, .ice(candidate: "candidate:1 1 udp 2113937151 1b2c3d4e-0000-4000-8000-aabbccddeeff.local 51234 typ host generation 0 ufrag Zk3q network-cost 999",
                                       sdpMid: "0", sdpMLineIndex: 0, usernameFragment: "Zk3q"))
        XCTAssertEqual(s?.seq, 2)
        // A null sdpMid is allowed by RTCIceCandidateInit; the line index then decides.
        XCTAssertEqual(StageSignalRules.decode(data(#"{"type":"ice","data":{"candidate":"candidate:2 1 udp 1 10.0.0.2 5 typ host","sdpMid":null,"sdpMLineIndex":1}}"#))?.payload,
                       .ice(candidate: "candidate:2 1 udp 1 10.0.0.2 5 typ host", sdpMid: nil, sdpMLineIndex: 1, usernameFragment: nil))
    }

    func testThereIsNoEndOfCandidatesMarker() {
        // The page sends none; an empty candidate is junk, not a marker.
        XCTAssertNil(StageSignalRules.decode(data(#"{"type":"ice","data":{}}"#)))
        XCTAssertNil(StageSignalRules.decode(data(#"{"type":"ice","data":{"candidate":""}}"#)))
    }

    func testUsernameFragmentIsReadFromTheCandidateLine() {
        XCTAssertEqual(StageSignalRules.usernameFragment(in: "candidate:1 1 udp 2122 10.0.0.2 5000 typ host generation 0 ufrag abcd network-id 1"), "abcd")
        XCTAssertNil(StageSignalRules.usernameFragment(in: "candidate:1 1 udp 2122 10.0.0.2 5000 typ host"))
        XCTAssertNil(StageSignalRules.usernameFragment(in: "candidate:1 ufrag"))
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
        let i = try JSONSerialization.jsonObject(with: StageSignalRules.encode(.ice(candidate: "candidate:1 1 udp 2122 10.0.0.2 5000 typ host generation 0 ufrag abcd network-id 1", sdpMid: "0", sdpMLineIndex: 1, usernameFragment: nil))) as? [String: Any]
        XCTAssertEqual(i?["to"] as? String, "presenter")
        let d = i?["data"] as? [String: Any]
        XCTAssertEqual(d?["sdpMLineIndex"] as? Int, 1)
        XCTAssertEqual(d?["sdpMid"] as? String, "0")
        XCTAssertEqual(d?["usernameFragment"] as? String, "abcd")   // an RTCIceCandidateInit the page can add as it is
        XCTAssertEqual((d?["candidate"] as? String)?.hasPrefix("candidate:1"), true)
    }

    func testPollingAnswerIsSignalsAndLast() {
        // The live answer of GET /api/stage/<code>/signals?role=host&after=0, verbatim.
        let live = #"{"signals":[{"seq":1,"to":"host","type":"joined","data":{}},\#(liveICE),{"seq":3,"to":"host","type":"bye","data":{}}],"last":3}"#
        let r = StageSignalRules.decodePoll(data(live))
        XCTAssertEqual(r.signals.map(\.seq), [1, 2, 3])
        XCTAssertEqual(r.signals.map { $0.payload == .joined || $0.payload == .bye }, [true, false, true])
        XCTAssertEqual(r.newestSeq, 3)
        // Nothing new: an empty list, and `last` still says where the mailbox is.
        let empty = StageSignalRules.decodePoll(data(#"{"signals":[],"last":7}"#))
        XCTAssertTrue(empty.signals.isEmpty)
        XCTAssertEqual(empty.newestSeq, 7)
    }

    func testPollingSkipsWhatItCannotReadAndGuessesNothing() {
        let r = StageSignalRules.decodePoll(data(#"{"signals":[{"seq":2,"to":"host","type":"nope","data":{}},{"junk":1},{"seq":4,"to":"host","type":"joined","data":{}}],"last":4}"#))
        XCTAssertEqual(r.signals.map(\.seq), [4])
        XCTAssertEqual(r.newestSeq, 4)
        XCTAssertTrue(StageSignalRules.decodePoll(data("???")).signals.isEmpty)
        // Not the service's shape: a bare array or other wrapper names are not read.
        XCTAssertTrue(StageSignalRules.decodePoll(data(#"[{"seq":9,"to":"host","type":"joined"}]"#)).signals.isEmpty)
        XCTAssertTrue(StageSignalRules.decodePoll(data(#"{"events":[{"seq":9,"to":"host","type":"joined"}]}"#)).signals.isEmpty)
    }

    func testTheLiveStreamEventIsReadWithItsId() {
        // As on the wire, including the `retry:` line the server opens with.
        var p = SSEParser()
        var events: [SSEParser.Event] = []
        for line in ["retry: 3000", "", "id: 1", "event: signal", #"data: {"seq":1,"to":"host","type":"joined","data":{}}"#, ""] {
            if let e = p.feed(line) { events.append(e) }
        }
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(events[0].name, "signal")
        XCTAssertEqual(events[0].id, "1")
        XCTAssertEqual(StageSignalRules.decode(Data(events[0].data.utf8), fallbackSeq: Int(events[0].id ?? ""))?.payload, .joined)
    }

    func testSessionAnswerAndGone() {
        XCTAssertEqual(StageSignalRules.decodePresenterCode(data(#"{"presenterCode":"483920"}"#)), "483920")
        // What a forgotten code answers (a restart of the service): 404 {"error":"not found"}.
        XCTAssertTrue(StageSignalRules.isGone(status: 404))
    }

    // MARK: addresses and codes

    func testURLs() {
        let u = StageSignalRules.url(origin: "https://x.example/", path: ["483920", "stream"], query: [("role", "host")])
        XCTAssertEqual(u?.absoluteString, "https://x.example/api/stage/483920/stream?role=host")
        XCTAssertEqual(StageSignalRules.url(origin: "https://x.example", path: ["session"])?.path, "/api/stage/session")
    }

    func testPresenterCode() {
        XCTAssertEqual(StageSignalRules.decodePresenterCode(data(#"{"presenterCode":"483920"}"#)), "483920")
        XCTAssertNil(StageSignalRules.decodePresenterCode(data(#"{"presenterCode":"a b"}"#)))
        XCTAssertNil(StageSignalRules.decodePresenterCode(data(#"{"presenterCode":"ABC234"}"#)), "codes are digits")
        XCTAssertNil(StageSignalRules.decodePresenterCode(data(#"{}"#)))
        XCTAssertEqual(StageSignalRules.displayCode("483920"), "483 920")
    }

    func testIceServersAreTheContractsTwoStunAndNoTurn() {
        XCTAssertEqual(StageSignalRules.iceServerURLs, ["stun:stun.l.google.com:19302", "stun:stun1.l.google.com:19302"])
    }

    func testGoneAndRetry() {
        XCTAssertTrue(StageSignalRules.isGone(status: 404))
        XCTAssertFalse(StageSignalRules.isGone(status: 500))
        XCTAssertEqual((0...8).map { StageSignalRules.retryDelay(failures: $0) }, [1, 1, 2, 4, 8, 16, 30, 30, 30])
        XCTAssertFalse(StageSignalRules.isHealthyClose(openFor: 0.4), "a stream that dies at once is a failure")
        XCTAssertTrue(StageSignalRules.isHealthyClose(openFor: 46), "a stream closed after its minute is just reopened")
        XCTAssertLessThan(StageSignalRules.reconnectAfterClose, 1)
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
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"hello","mode":"stream"}"#), .hello(mode: "stream"))
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"hello","mode":"other"}"#), .unknown)
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"goto","slide":3}"#), .goTo(3))
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"goto","slide":-1}"#), .unknown)
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"stop"}"#), .stop)
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"room","state":"lost"}"#), .room(lost: true))
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"room","state":"ok"}"#), .room(lost: false))
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"room","state":"x"}"#), .unknown)
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"room"}"#), .unknown)
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"share","kind":"screen"}"#), .share(.screen))
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"share","kind":"greenroomTab"}"#), .share(.greenroomTab))
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"share","kind":"pdf"}"#), .share(.unknown))
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"banana"}"#), .unknown)
        XCTAssertEqual(StageControlMessage.parse("nonsense"), .unknown)
        XCTAssertEqual(StageControlWords.loaded(count: 12), #"{"count":12,"type":"loaded"}"#)
        XCTAssertEqual(StageControlWords.error("x"), #"{"message":"x","type":"error"}"#)
        XCTAssertEqual(PresenterRules.deckMessage(count: 3), #"{"type":"deck","count":3}"#)
        XCTAssertEqual(StageControlWords.png(n: 2, size: 10), #"{"n":2,"size":10,"type":"png"}"#)
    }

    func testSlideRequest() {
        XCTAssertEqual(StageSlideRequest.parse(#"{"type":"slide","n":4,"w":1280}"#), StageSlideRequest(n: 4, width: 1280))
        XCTAssertEqual(StageSlideRequest.parse(#"{"type":"slide","n":0,"w":99999}"#)?.width, 4096)
        XCTAssertEqual(StageSlideRequest.parse(#"{"type":"slide","n":0}"#)?.width, 1920)
        // The page's reconnect probe asks one pixel under its usual width; the Mac snaps both to one bucket.
        XCTAssertEqual(PresentationRules.widthBucket(StageSlideRequest.parse(#"{"type":"slide","n":0,"w":1919}"#)!.width),
                       PresentationRules.widthBucket(StageSlideRequest.parse(#"{"type":"slide","n":0,"w":1920}"#)!.width))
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

    // MARK: knocks (stage-webrtc.md S12)

    func testDecodesAKnockWithItsLabel() {
        let s = StageSignalRules.decode(data(#"{"to":"host","type":"knock","data":{"id":"k1","label":"Maya"},"seq":7}"#))
        XCTAssertEqual(s, StageSignal(payload: .knock(id: "k1", label: "Maya"), seq: 7))
    }

    func testKnockLabelIsCleanedAndFallsBack() {
        XCTAssertEqual(StageKnockRules.cleanLabel("  Maya \n Lee "), "Maya Lee")
        XCTAssertEqual(StageKnockRules.cleanLabel(nil), "Someone")
        XCTAssertEqual(StageKnockRules.cleanLabel("   "), "Someone")
        XCTAssertEqual(StageKnockRules.cleanLabel(String(repeating: "a", count: 90)).count, 40)
        let s = StageSignalRules.decode(data(#"{"to":"host","type":"knock","data":{"id":"k1"}}"#))
        XCTAssertEqual(s?.payload, .knock(id: "k1", label: "Someone"))
    }

    func testKnockWithoutAnIdIsDropped() {
        XCTAssertNil(StageSignalRules.decode(data(#"{"to":"host","type":"knock","data":{"label":"Maya"}}"#)))
        XCTAssertNil(StageSignalRules.decode(data(#"{"to":"host","type":"knock-gone","data":{}}"#)))
    }

    func testDecodesKnockGone() {
        let s = StageSignalRules.decode(data(#"{"to":"host","type":"knock-gone","data":{"id":"k1"},"seq":8}"#))
        XCTAssertEqual(s, StageSignal(payload: .knockGone(id: "k1"), seq: 8))
    }

    func testPollingAnswerCarriesKnocks() {
        let poll = StageSignalRules.decodePoll(data(#"{"signals":[{"seq":1,"to":"host","type":"knock","data":{"id":"a","label":"Chrome on Windows"}},{"seq":2,"to":"host","type":"knock-gone","data":{"id":"a"}}],"last":2}"#))
        XCTAssertEqual(poll.signals.map(\.payload), [.knock(id: "a", label: "Chrome on Windows"), .knockGone(id: "a")])
        XCTAssertEqual(poll.newestSeq, 2)
    }

    func testKnocksWaitOldestFirstWithoutRepeatsUpToFive() {
        var list: [Knock] = []
        for i in 1...7 { list = StageKnockRules.applying(.knock(id: "k\(i)", label: "P\(i)"), to: list) }
        XCTAssertEqual(list.map(\.id), ["k1", "k2", "k3", "k4", "k5"])
        list = StageKnockRules.applying(.knock(id: "k2", label: "again"), to: list)
        XCTAssertEqual(list.count, 5)
        XCTAssertEqual(list[1].label, "P2")
    }

    func testKnockCarriesTheBrowserLabelAndAnOldKnockStillWorks() throws {
        let withBrowser = Data(#"{"seq":2,"to":"host","type":"knock","data":{"id":"k1","label":"Sibhi","browser":"  Chrome 131\n on   macOS ","canPresent":true}}"#.utf8)
        XCTAssertEqual(StageSignalRules.decode(withBrowser)?.payload, .knock(id: "k1", label: "Sibhi", browser: "Chrome 131 on macOS"))
        let old = Data(#"{"seq":3,"to":"host","type":"knock","data":{"id":"k2","label":"Maya"}}"#.utf8)
        XCTAssertEqual(StageSignalRules.decode(old)?.payload, .knock(id: "k2", label: "Maya", browser: ""))
        let list = StageKnockRules.applying(.knock(id: "k1", label: "Sibhi", browser: "Chrome 131 on macOS"), to: [])
        XCTAssertEqual(list, [Knock(id: "k1", label: "Sibhi", browser: "Chrome 131 on macOS")])
        XCTAssertEqual(StageKnockRules.cleanBrowser(String(repeating: "x", count: 90)).count, 40)
        XCTAssertEqual(StageKnockRules.browserLine(label: "Sibhi", browser: "Chrome 131 on macOS"), "Chrome 131 on macOS")
        XCTAssertNil(StageKnockRules.browserLine(label: "Sibhi", browser: ""))                              // an old page: no line
        XCTAssertNil(StageKnockRules.browserLine(label: "Chrome on Windows", browser: "Chrome on Windows"))  // the name already says it
    }

    func testKnockGoneAndAnswersRemoveOne() {
        let list = [Knock(id: "a", label: "A"), Knock(id: "b", label: "B")]
        XCTAssertEqual(StageKnockRules.applying(.knockGone(id: "a"), to: list).map(\.id), ["b"])
        XCTAssertEqual(StageKnockRules.removing("b", from: list).map(\.id), ["a"])
        XCTAssertEqual(StageKnockRules.applying(.joined, to: list), list)
    }

    func testAdmitBodyAndWhenAKnockLeavesTheList() throws {
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: StageSignalRules.admitBody(id: "k1", allow: true)) as? [String: Any])
        XCTAssertEqual(obj["id"] as? String, "k1")
        XCTAssertEqual(obj["allow"] as? Bool, true)
        XCTAssertTrue(StageSignalRules.admitRemovesKnock(status: 200))
        XCTAssertTrue(StageSignalRules.admitRemovesKnock(status: 404))
        XCTAssertFalse(StageSignalRules.admitRemovesKnock(status: 403))
        XCTAssertFalse(StageSignalRules.admitRemovesKnock(status: 0))
    }

    func testKnockWords() {
        XCTAssertEqual(StageKnockRules.wantsToPresent("Maya"), "Maya wants to present")
        XCTAssertEqual(StageKnockRules.chipValue(base: "Waiting", knocks: []), "Waiting")
        XCTAssertEqual(StageKnockRules.chipValue(base: "Waiting", knocks: [Knock(id: "a", label: "A")]), "Knocking")
        XCTAssertEqual(StageKnockRules.codeLine, "Presenters and the audience use this code at \(QuestionsRules.shortAddress).")
        XCTAssertEqual(StageKnockRules.renewTitle, "Make a new code?")
        XCTAssertEqual(StageKnockRules.renewMessage, "The old code stops working for anyone new. Presenters and co-hosts already let in stay.")
    }

    func testStreamIdleTimeoutOutlivesTwoMissedKeepAlivesOnly() {
        // The service's keep-alive is every 20 s: two missed beats is a dead stream, one is not.
        XCTAssertGreaterThan(StageSignalRules.streamIdleTimeout, 40)
        XCTAssertLessThan(StageSignalRules.streamIdleTimeout, 60)
    }

    // MARK: presenter video stats

    private typealias Entry = PresenterVideoStatsRules.Entry

    func testStatsMessageFromThePage() {
        let m = StageControlMessage.parse(#"{"type":"stats","w":1280,"h":720,"fps":12,"limit":"bandwidth","kbps":2000,"encoder":"X","scale":1.5}"#)
        guard case .stats(let s) = m else { return XCTFail() }
        XCTAssertEqual(s.width, 1280); XCTAssertEqual(s.limit, "bandwidth"); XCTAssertEqual(s.scale, 1.5); XCTAssertEqual(s.sentKbps, 2000)
        XCTAssertEqual(StageControlMessage.parse(#"{"type":"nonsense"}"#), .unknown)
    }

    func testSampleReadsInboundVideoAndTheSelectedPair() {
        let report = [
            Entry(id: "IV", type: "inbound-rtp", values: ["kind": "video", "frameWidth": 1920, "frameHeight": 1080, "framesPerSecond": 29.7, "bytesReceived": 5_000_000,
                                                        "packetsLost": 3, "jitter": 0.004, "decoderImplementation": "VideoToolbox", "codecId": "C1"]),
            Entry(id: "C1", type: "codec", values: ["mimeType": "video/H264"]),
            Entry(id: "T", type: "transport", values: ["selectedCandidatePairId": "P"]),
            Entry(id: "P", type: "candidate-pair", values: ["localCandidateId": "L", "remoteCandidateId": "R", "currentRoundTripTime": 0.012, "availableIncomingBitrate": 8_000_000]),
            Entry(id: "L", type: "local-candidate", values: ["candidateType": "host", "networkType": "wifi"]),
            Entry(id: "R", type: "remote-candidate", values: ["candidateType": "srflx"]),
        ]
        let s = PresenterVideoStatsRules.sample(from: report)
        XCTAssertEqual(s?.width, 1920); XCTAssertEqual(s?.codec, "video/H264"); XCTAssertEqual(s?.pairType, "host/srflx"); XCTAssertEqual(s?.rtt, 0.012)
        XCTAssertNil(PresenterVideoStatsRules.sample(from: [Entry(id: "A", type: "inbound-rtp", values: ["kind": "audio"])]))
    }

    func testRatesAndTheLogLine() {
        XCTAssertEqual(PresenterVideoStatsRules.kbps(bytesBefore: 0, bytesNow: 625_000, seconds: 1), 5000, accuracy: 0.01)
        XCTAssertEqual(PresenterVideoStatsRules.kbps(bytesBefore: 10, bytesNow: 5, seconds: 1), 0)
        XCTAssertEqual(PresenterVideoStatsRules.rate(kbps: 4200), "4.2 Mbps"); XCTAssertEqual(PresenterVideoStatsRules.rate(kbps: 640), "640 kbps")
        var s = PresenterVideoSample(); s.width = 1280; s.height = 720; s.fps = 12; s.codec = "video/H264"; s.pairType = "host"; s.localNetwork = "wifi"
        var page = StagePageStats(); page.width = 1280; page.height = 720; page.fps = 12; page.limit = "bandwidth"
        let line = PresenterVideoStatsRules.logLine(s, kbps: 900, lostDelta: 2, page: page)
        XCTAssertTrue(line.hasPrefix("Presenter video: got 1280x720@12 900 kbps, lost 2"))
        XCTAssertTrue(line.contains("path host (wifi)")); XCTAssertTrue(line.contains("sent 1280x720@12 limited by bandwidth"))
    }

    // MARK: a change of network (stage-mode S18)

    func testANetworkChangeStartsTheBackoffOver() {
        XCTAssertEqual(StageSignalRules.failuresAfterNetworkChange(5, reconnects: true), 0)
        XCTAssertEqual(StageSignalRules.retryDelay(failures: StageSignalRules.failuresAfterNetworkChange(5, reconnects: true)), 1)
        XCTAssertEqual(StageSignalRules.failuresAfterNetworkChange(5, reconnects: false), 5)
    }

    func testAnOutageGetsALineAfterFiveSeconds() {
        XCTAssertFalse(StageSignalRules.outageIsLong(since: nil, now: 100))
        XCTAssertFalse(StageSignalRules.outageIsLong(since: 100, now: 104.9))
        XCTAssertTrue(StageSignalRules.outageIsLong(since: 100, now: 105))
    }

    func testTheReconnectingCardWaitsForAThreeSecondDrop() {
        XCTAssertEqual(StageRTCRules.reconnectCardGrace, 3)
        XCTAssertGreaterThan(StageRTCRules.reconnectCardGrace, 1)
    }

    // MARK: several presenters (S28)

    func testASignalFromSlotThreeCarriesItsSlot() {
        let s = StageSignalRules.decode(data(#"{"seq":9,"to":"host","from":"presenter3","type":"joined","data":{}}"#))
        XCTAssertEqual(s, StageSignal(payload: .joined, seq: 9, from: .presenter, slot: 3))
        let one = StageSignalRules.decode(data(#"{"seq":9,"to":"host","type":"joined","data":{}}"#))
        XCTAssertEqual(one?.slot, 1, "slot 1 and an older service carry no mark")
        let hop = StageSignalRules.decode(data(#"{"seq":9,"to":"host","from":"hop","type":"joined","data":{}}"#))
        XCTAssertEqual(hop?.from, .hop); XCTAssertEqual(hop?.slot, 1)
        XCTAssertEqual(StageSignalRules.decode(data(#"{"seq":9,"to":"host","from":"presenter9","type":"bye","data":{}}"#))?.slot, 1)
    }

    func testASignalToSlotTwoIsAddressedToIt() throws {
        let body = StageSignalRules.encode(.answer(sdp: "v=0"), slot: 2)
        let obj = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(obj["to"] as? String, "presenter2")
        let first = try XCTUnwrap(try JSONSerialization.jsonObject(with: StageSignalRules.encode(.answer(sdp: "v=0"))) as? [String: Any])
        XCTAssertEqual(first["to"] as? String, "presenter")
    }

    func testAdmitSaysTheSlotOnlyWhenItIsNotTheFirst() throws {
        func obj(_ d: Data) throws -> [String: Any] { try XCTUnwrap(try JSONSerialization.jsonObject(with: d) as? [String: Any]) }
        XCTAssertEqual(try obj(StageSignalRules.admitBody(id: "k", allow: true, slot: 3))["slot"] as? Int, 3)
        XCTAssertNil(try obj(StageSignalRules.admitBody(id: "k", allow: true, slot: 1))["slot"])
        XCTAssertNil(try obj(StageSignalRules.admitBody(id: "k", allow: true))["slot"])
        XCTAssertNil(try obj(StageSignalRules.admitBody(id: "k", allow: false, slot: 3))["slot"])
    }

    func testKickNamesTheSlotAndTheReason() throws {
        func obj(_ d: Data) throws -> [String: String] { try XCTUnwrap(try JSONSerialization.jsonObject(with: d) as? [String: String]) }
        XCTAssertEqual(try obj(StageSignalRules.kickPresenterBody(slot: 3, reason: "room-screen")), ["role": "presenter3", "reason": "room-screen"])
        XCTAssertEqual(try obj(StageSignalRules.kickPresenterBody(slot: 1, reason: "removed")), ["reason": "removed"])
    }

    func testCapsSaysStandbyOnlyWhenAsked() {
        XCTAssertFalse(StageControlWords.capsAsking(fps: 30, projector: true).contains("standby"))
        XCTAssertTrue(StageControlWords.capsAsking(fps: 30, projector: true, standby: true).contains(#""standby":true"#))
        XCTAssertTrue(StageControlWords.capsAsking(fps: 30, projector: true, standby: false).contains(#""standby":false"#))
        let json = StageControlWords.capsAsking(fps: 60, projector: true, reason: "off", standby: true)
        XCTAssertNotNil(try? JSONSerialization.jsonObject(with: Data(json.utf8)), "still valid JSON")
    }
}
