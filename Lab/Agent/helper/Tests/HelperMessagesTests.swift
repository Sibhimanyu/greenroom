import XCTest

/// The wire contract. `tests/fixtures/helper_ipc.json` is also parsed by the Rust side (tests/helper_fixture.rs).
final class HelperMessagesTests: XCTestCase {
    private func fixture(_ name: String = "helper_ipc") throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()   // Tests/
            .deletingLastPathComponent().deletingLastPathComponent()            // Lab/Agent
            .appendingPathComponent("tests/fixtures/\(name).json")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    private func roundTrip<T: Codable>(_ type: T.Type, _ object: Any, file: StaticString = #filePath, line: UInt = #line) throws {
        let data = try JSONSerialization.data(withJSONObject: object)
        let text = String(decoding: data, as: UTF8.self)
        let message = try HelperJSON.decode(T.self, from: text)
        let written = try JSONSerialization.jsonObject(with: Data(HelperJSON.encode(message).utf8))
        XCTAssertEqual(written as? NSDictionary, object as? NSDictionary, "changed in a round trip: \(text)", file: file, line: line)
    }

    func testEveryServiceToHelperMessageRoundTrips() throws {
        let items = try XCTUnwrap(try fixture()["to_helper"] as? [Any])
        XCTAssertGreaterThanOrEqual(items.count, 20)
        for item in items { try roundTrip(ToHelper.self, item) }
    }

    func testEveryHelperToServiceMessageRoundTrips() throws {
        var items = try XCTUnwrap(try fixture()["from_helper"] as? [Any])
        items += try XCTUnwrap(try fixture("helper_ipc_controls")["from_helper"] as? [Any])
        XCTAssertGreaterThanOrEqual(items.count, 25)
        for item in items { try roundTrip(FromHelper.self, item) }
    }

    func testSharedMediaFramesDecode() throws {
        let frames = try XCTUnwrap(try fixture()["media"] as? [[String: Any]])
        XCTAssertEqual(frames.count, 2)
        for f in frames {
            let body = Data(hex: f["hex"] as! String)
            let (stream, wire) = try XCTUnwrap(HelperFraming.unwrapMedia(body))
            XCTAssertEqual(Int(stream.rawValue), f["stream"] as? Int)
            let header = try XCTUnwrap(WifiCamWire.parseFrameHeader(wire))
            XCTAssertEqual(Int(header.kind.rawValue), f["kind"] as? Int)
            XCTAssertEqual(header.timestampMicros, (f["t_us"] as? NSNumber)?.uint64Value)
            XCTAssertEqual(wire.dropFirst(WifiCamWire.FrameHeader.payloadOffset), Data(hex: f["payload_hex"] as! String))
        }
    }

    func testUnknownHostMessagesDoNotBreakDecoding() throws {
        let m = try HelperJSON.decode(HostMessage.self, from: #"{"type":"something.new","x":1}"#)
        XCTAssertEqual(m, .other(type: "something.new"))
        XCTAssertThrowsError(try HelperJSON.decode(ToHelper.self, from: #"{"type":"nope"}"#))
    }

    func testClickActionDefaultsToClick() throws {
        let m = try HelperJSON.decode(HostMessage.self, from: #"{"type":"control.click","x":0.5,"y":0.5,"button":"left"}"#)
        XCTAssertEqual(m, .controlClick(x: 0.5, y: 0.5, button: .left, action: .click))
    }

    func testHelloHasTheCapabilityNamesTheServiceExpects() throws {
        let hello = FromHelper.helperHello(v: 1, helperVersion: "0.1", uid: 501, capabilities: HelperCapabilities(screen: true, inputLog: true, inputInject: true), displayWidth: 10, displayHeight: 20)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(HelperJSON.encode(hello).utf8)) as? [String: Any])
        let caps = try XCTUnwrap(json["capabilities"] as? [String: Bool])
        XCTAssertEqual(Set(caps.keys), ["screen", "camera", "mic", "speaker", "overlay", "input_log", "input_inject"])
        XCTAssertEqual(json["display_width"] as? Int, 10)
    }
}

final class HelperFramingTests: XCTestCase {
    func testLayoutIsLengthKindBody() {
        XCTAssertEqual([UInt8](HelperFraming.encode(.text("ab"))), [0, 0, 0, 3, 1, 0x61, 0x62])
        XCTAssertEqual([UInt8](HelperFraming.encode(.binary(Data([9])))), [0, 0, 0, 2, 2, 9])
    }

    func testDecoderHandlesSplitAndBatchedChunks() throws {
        let a = HelperFraming.encode(.text("hello")), b = HelperFraming.encode(.binary(Data([1, 2, 3])))
        let all = a + b
        var d = HelperFraming.Decoder()
        var got: [HelperFrame] = []
        for byte in all { got += try d.feed(Data([byte])) }     // one byte at a time
        XCTAssertEqual(got, [.text("hello"), .binary(Data([1, 2, 3]))])
        var d2 = HelperFraming.Decoder()
        XCTAssertEqual(try d2.feed(all), [.text("hello"), .binary(Data([1, 2, 3]))])
    }

    func testDecoderRefusesGarbage() {
        var zero = HelperFraming.Decoder()
        XCTAssertThrowsError(try zero.feed(Data([0, 0, 0, 0])))
        var huge = HelperFraming.Decoder()
        XCTAssertThrowsError(try huge.feed(Data([0xFF, 0xFF, 0xFF, 0xFF, 1])))
        var odd = HelperFraming.Decoder()
        XCTAssertThrowsError(try odd.feed(Data([0, 0, 0, 2, 7, 1])))
        var bad = HelperFraming.Decoder()
        XCTAssertThrowsError(try bad.feed(Data([0, 0, 0, 2, 1, 0xFF])))
    }

    func testMediaTagWrapsAWifiCamWireFrame() throws {
        let wire = WifiCamWire.frameHeaderBytes(kind: .h264Key, timestampMicros: 5) + Data([1, 2])
        guard case .binary(let body) = HelperFraming.media(.camera, frame: wire) else { return XCTFail() }
        XCTAssertEqual(body.first, 2)
        let (stream, frame) = try XCTUnwrap(HelperFraming.unwrapMedia(body))
        XCTAssertEqual(stream, .camera)
        XCTAssertEqual(frame, wire)
        XCTAssertNil(HelperFraming.unwrapMedia(Data([9, 1])))
        XCTAssertNil(HelperFraming.unwrapMedia(Data()))
    }
}

extension Data {
    init(hex: String) {
        var d = Data()
        var it = hex.makeIterator()
        while let a = it.next(), let b = it.next() { d.append(UInt8(String([a, b]), radix: 16)!) }
        self = d
    }
}

final class HelperCardMessagesTests: XCTestCase {
    func testPairingUpdateAndIdentifyHaveTheDocumentedShape() throws {
        XCTAssertEqual(try HelperJSON.decode(ToHelper.self, from: #"{"type":"pairing.update","state":"wrong_code","tries_left":2}"#), .pairingUpdate(state: .wrongCode, triesLeft: 2))
        XCTAssertEqual(try HelperJSON.decode(ToHelper.self, from: #"{"type":"pairing.update","state":"paired"}"#), .pairingUpdate(state: .paired, triesLeft: nil))
        let closed = try JSONSerialization.jsonObject(with: Data(HelperJSON.encode(ToHelper.pairingUpdate(state: .closed, triesLeft: nil)).utf8)) as? NSDictionary
        XCTAssertEqual(closed, ["type": "pairing.update", "state": "closed"], "no tries_left when there is none")
        XCTAssertEqual(try HelperJSON.decode(ToHelper.self, from: #"{"type":"identify","device_name":"Lab-04","tester_label":"Tester 2"}"#), .identify(deviceName: "Lab-04", testerLabel: "Tester 2"))
        XCTAssertEqual(try HelperJSON.decode(HostMessage.self, from: #"{"type":"gaze.skipped","calibration_id":"g1"}"#), .gazeSkipped(calibrationID: "g1"))
    }

    /// The same JSON as `helper_ipc.rs` reads and writes.
    func testTheLabMessagesAreTheAgentsShapes() throws {
        let news = try HelperJSON.decode(ToHelper.self, from: #"{"type":"lab","event":"code","code":"482913","expires_in_s":600}"#)
        XCTAssertEqual(news, .lab(HelperLabNews(event: "code", code: "482913", expiresInS: 600)))
        XCTAssertEqual(try HelperJSON.decode(ToHelper.self, from: #"{"type":"lab","event":"state"}"#), .lab(HelperLabNews(event: "state")))
        let requests: [(HelperLabRequest, [String])] = [
            (.watch, [#""type":"lab.watch""#]), (.join, [#""type":"lab.join""#]), (.check, [#""type":"lab.check""#]), (.cancel, [#""type":"lab.cancel""#]),
            (.confirm(yes: true, auth: "abab"), [#""type":"lab.confirm""#, #""yes":true"#, #""auth":"abab""#]),
            (.confirm(yes: false, auth: nil), [#""yes":false"#]), (.leave(auth: "cdcd"), [#""type":"lab.leave""#, #""auth":"cdcd""#]),
        ]
        for (request, parts) in requests {
            let json = HelperJSON.encode(FromHelper.lab(request))
            for part in parts { XCTAssertTrue(json.contains(part), "\(part) in \(json)") }
            XCTAssertEqual(try HelperJSON.decode(FromHelper.self, from: json), .lab(request))
        }
        XCTAssertFalse(HelperJSON.encode(FromHelper.lab(.confirm(yes: false, auth: nil))).contains("auth"))
    }
}
