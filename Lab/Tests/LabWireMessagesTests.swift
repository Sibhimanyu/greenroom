import XCTest

/// PROTOCOL.md sections 3 to 6: what the host says and what it reads.
final class LabWireMessagesTests: XCTestCase {
    private func object(_ text: String) throws -> NSDictionary {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? NSDictionary)
    }

    // MARK: Host to agent

    func testOpen() throws {
        XCTAssertEqual(try object(LabWire.open(stream: "control", hostID: "3f9c", hostName: "Control room A")),
                       ["type": "open", "v": 1, "stream": "control", "host_id": "3f9c", "host_name": "Control room A"] as NSDictionary)
        let media = try object(LabWire.open(stream: "screen", hostID: "3f9c", hostName: "A", sessionID: "s1"))
        XCTAssertEqual(media["session_id"] as? String, "s1")
        let long = try object(LabWire.open(stream: "control", hostID: String(repeating: "x", count: 100), hostName: String(repeating: "n", count: 100)))
        XCTAssertEqual((long["host_id"] as? String)?.count, 64)
        XCTAssertEqual((long["host_name"] as? String)?.count, 60)
    }

    func testSessionStart() throws {
        let a = try object(LabWire.sessionStart(id: "s1", camera: false))
        XCTAssertEqual(a["type"] as? String, "session.start")
        XCTAssertNil(a["profile"], "network shaping is gone")
        XCTAssertEqual(a["camera"] as? Bool, false)
        XCTAssertEqual(a["fps"] as? Int, 30)
        XCTAssertEqual(a["max_dimension"] as? Int, 1920)
    }

    func testPairRequestAndCancel() throws {
        let fp = String(repeating: "AB", count: 32)
        let r = try object(LabWire.pairRequest(hostName: "Observer Mac", fingerprint: fp))
        XCTAssertEqual(r, ["type": "pair.request", "host_name": "Observer Mac", "host_fingerprint": fp.lowercased()] as NSDictionary)
        XCTAssertEqual((try object(LabWire.pairRequest(hostName: String(repeating: "n", count: 90), fingerprint: fp))["host_name"] as? String)?.count, 60)
        XCTAssertEqual(try object(LabWire.pairCancel), ["type": "pair.cancel"] as NSDictionary)
    }

    func testPairing() throws {
        let spake = Data(repeating: 0x41, count: 33)
        let m = try object(LabWire.pairSpake(spake, fingerprint: String(repeating: "a", count: 64)))
        XCTAssertEqual(m["spake"] as? String, spake.base64EncodedString())
        XCTAssertEqual(m["type"] as? String, "pair.spake")
        XCTAssertEqual(try object(LabWire.pairConfirm(mac: "ab")), ["type": "pair.confirm", "mac": "ab"] as NSDictionary)
        XCTAssertEqual(try object(LabWire.pairDone), ["type": "pair.done"] as NSDictionary)
        XCTAssertEqual(try object(LabWire.clockPing(id: 7, t1: 1000200)), ["type": "clock.ping", "id": 7, "t1": 1000200] as NSDictionary)
        XCTAssertEqual(try object(LabWire.sessionStop(id: "s1")), ["type": "session.stop", "session_id": "s1"] as NSDictionary)
    }

    func testTalkBackFrameIsAWifiCamWireOpusMessageStampedOnTheHostClock() {
        // The same bytes the helper's fixture holds for an Opus silence packet at 77 us (after its stream tag).
        let frame = LabWire.opusFrame(Data([0xF8, 0xFF, 0xFE]), hostMicros: 77)
        XCTAssertEqual(frame.map { String(format: "%02x", $0) }.joined(), "04" + "000000000000004d" + "f8fffe")
        XCTAssertEqual(WifiCamWire.parseFrameHeader(frame)?.kind, .opus)
    }

    // MARK: The helper's fixture: one copy of the host messages

    private func fixture() throws -> NSDictionary {
        // Lab/Tests/X.swift -> Lab/Agent/tests/fixtures/helper_ipc.json
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Agent/tests/fixtures/helper_ipc.json")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? NSDictionary)
    }

    func testEveryHostMessageInTheHelperFixtureEncodesBackUnchanged() throws {
        let forwards = (try fixture()["to_helper"] as? [[String: Any]] ?? []).filter { $0["type"] as? String == "forward" }.compactMap { $0["message"] as? [String: Any] }
        XCTAssertGreaterThan(forwards.count, 15)
        for original in forwards {
            let data = try JSONSerialization.data(withJSONObject: original)
            let message = try JSONDecoder().decode(HostMessage.self, from: data)
            XCTAssertEqual(try object(LabWire.host(message)), original as NSDictionary, "\(original)")
        }
    }

    func testEveryAgentReportInTheFixtureIsReadAsARelay() throws {
        let relays = (try fixture()["from_helper"] as? [[String: Any]] ?? []).filter { $0["type"] as? String == "relay" }.compactMap { $0["message"] as? [String: Any] }
        XCTAssertGreaterThan(relays.count, 5)
        for original in relays {
            let text = String(decoding: try JSONSerialization.data(withJSONObject: original), as: UTF8.self)
            switch LabAgentMessage.parse(text) {
            case .relayed, .deviceInfo: break
            // The app in front and what was clicked in it (6.24) has a case of its own.
            case .activity where original["type"] as? String == "activity.event": break
            default: XCTFail("not read: \(text)")
            }
        }
    }

    func testGazeMessagesAndMovesAreReadAndWritten() throws {
        let calibrate = HostMessage.gazeCalibrate(calibrationID: "g1", points: [UnitPoint(x: 0.1, y: 0.1)], dwellMs: 1500)
        XCTAssertEqual(try object(LabWire.host(calibrate)), ["type": "gaze.calibrate", "calibration_id": "g1", "points": [["x": 0.1, "y": 0.1]], "dwell_ms": 1500] as NSDictionary)
        guard case .relayed(.gazeCalibrated("g1", let dots, true)) = LabAgentMessage.parse(#"{"type":"gaze.calibrated","calibration_id":"g1","dots":[{"x":0.1,"y":0.2,"start":5,"end":9}],"completed":true}"#) else { return XCTFail() }
        XCTAssertEqual(dots, [HostGazeDot(x: 0.1, y: 0.2, start: 5, end: 9)])
        guard case .relayed(.inputEvent(_, .move, let x?, let y?, _, _, _, _)) = LabAgentMessage.parse(#"{"type":"input.event","t":10,"kind":"move","x":0.3,"y":0.4}"#) else { return XCTFail() }
        XCTAssertEqual(x, 0.3); XCTAssertEqual(y, 0.4)
    }

    // MARK: Agent to host

    func testHello() throws {
        let text = #"{"type":"hello","v":1,"device_id":"913276a17af9ae91","name":"Lab Mac 1","os":"macos","agent_version":"0.1.0","helper_connected":true,"session_id":null,"clock_us":48213377}"#
        guard case .hello(let h) = LabAgentMessage.parse(text) else { return XCTFail() }
        XCTAssertEqual(h.deviceID, "913276a17af9ae91")
        XCTAssertTrue(h.helperConnected)
        XCTAssertNil(h.sessionID)
        XCTAssertEqual(h.clockUs, 48213377)
        XCTAssertEqual(h.name, "Lab Mac 1")
    }

    func testAnOlderHelloWithWiredAndShapingFieldsIsStillRead() {
        let text = #"{"type":"hello","v":1,"device_id":"913276a17af9ae91","name":"L","os":"macos","agent_version":"0.1.0","wired":{"interface":"en5","ok":false},"shaping":{"interface":"en0","available":true},"helper_connected":false,"clock_us":1}"#
        guard case .hello(let h) = LabAgentMessage.parse(text) else { return XCTFail() }
        XCTAssertEqual(h.deviceID, "913276a17af9ae91")
    }

    func testStatusCarriesHelperAndSession() {
        XCTAssertEqual(LabAgentMessage.parse(#"{"type":"status","helper_connected":true,"session_id":"s1"}"#), .status(helperConnected: true, sessionID: "s1"))
        XCTAssertEqual(LabAgentMessage.parse(#"{"type":"status","wired":{"ok":true},"shaping":{"available":false},"helper_connected":false}"#), .status(helperConnected: false, sessionID: nil))
    }

    func testClockSessionAndErrors() {
        XCTAssertEqual(LabAgentMessage.parse(#"{"type":"clock.pong","id":7,"t1":1000200,"t2":48213900,"t3":48213912}"#), .clockPong(id: 7, t1: 1000200, t2: 48213900, t3: 48213912))
        XCTAssertEqual(LabAgentMessage.parse(#"{"type":"session.started","session_id":"s1","streams":["screen","mic","talk"],"t_agent_us":48300000}"#),
                       .sessionStarted(sessionID: "s1", streams: ["screen", "mic", "talk"], tAgentUs: 48300000))
        XCTAssertEqual(LabAgentMessage.parse(#"{"type":"session.stopped","session_id":"s1","reason":"host_stopped"}"#), .sessionStopped(sessionID: "s1", reason: "host_stopped"))
        XCTAssertEqual(LabAgentMessage.parse(#"{"type":"error","code":"busy","message":"another host","fatal":true}"#), .error(code: "busy", message: "another host", fatal: true))
        XCTAssertEqual(LabAgentMessage.parse(#"{"type":"error","code":"no_session","message":"x"}"#), .error(code: "no_session", message: "x", fatal: false))
        XCTAssertEqual(LabAgentMessage.parse(#"{"type":"something.new"}"#), .unknown(type: "something.new"))
        XCTAssertNil(LabAgentMessage.parse("not json"))
        XCTAssertNil(LabAgentMessage.parse(#"{"no":"type"}"#))
    }

    func testPairingMessages() {
        let spake = Data(repeating: 0x42, count: 33)
        let text = #"{"type":"pair.spake","spake":"\#(spake.base64EncodedString())","fingerprint":"aa","device_id":"913276a17af9ae91","name":"Lab Mac 1"}"#
        XCTAssertEqual(LabAgentMessage.parse(text), .pairSpake(spake: spake, fingerprint: "aa", deviceID: "913276a17af9ae91", name: "Lab Mac 1"))
        XCTAssertEqual(LabAgentMessage.parse(#"{"type":"pair.confirm","mac":"ab"}"#), .pairConfirm(mac: "ab"))
        XCTAssertEqual(LabAgentMessage.parse(#"{"type":"pair.paired","device_id":"d"}"#), .pairPaired(deviceID: "d"))
        XCTAssertEqual(LabAgentMessage.parse(#"{"type":"pair.failed","reason":"wrong_code","tries_left":2}"#), .pairFailed(reason: "wrong_code", triesLeft: 2))
        XCTAssertEqual(LabAgentMessage.parse(#"{"type":"pair.waiting","expires_in_s":300}"#), .pairWaiting(expiresIn: 300))
        XCTAssertEqual(LabAgentMessage.parse(#"{"type":"pair.failed","reason":"no_display","tries_left":0}"#), .pairFailed(reason: "no_display", triesLeft: 0))
    }

    func testHelloAndStatusCarryWhatTheDeviceHasAllowed() {
        let p = #""permissions":{"screen":false,"camera":true,"mic":true,"accessibility":false,"input":false}"#
        let expected = HelperPermissions(screen: false, camera: true, mic: true, accessibility: false, input: false)
        guard case .hello(let h) = LabAgentMessage.parse(#"{"type":"hello","device_id":"913276a17af9ae91","clock_us":1,"# + p + "}") else { return XCTFail() }
        XCTAssertEqual(h.permissions, expected)
        XCTAssertEqual(LabAgentMessage.parse(#"{"type":"status","helper_connected":true,"# + p + "}"),
                       .status(helperConnected: true, sessionID: nil, permissions: expected))
        XCTAssertEqual(SetupRules.hostNotice(expected), "Needs permission on this Mac: Screen Recording, Accessibility, Input Monitoring")
        XCTAssertNil(SetupRules.hostNotice(nil), "a device that has not said is not accused of anything")
        XCTAssertEqual(LabWire.setupShow, #"{"type":"setup.show"}"#)
    }

    func testTheWordsAboutSetUpOnTheDevicesPage() {
        XCTAssertEqual(LabDeviceRules.nearbyDetail(settingUp: true), "Setting up permissions\u{2026}")
        XCTAssertEqual(LabDeviceRules.nearbyDetail(settingUp: false), "Ready to pair")
        XCTAssertEqual(LabDeviceRules.showSetupTitle(name: "Lab Mac 1"), "Show setup on Lab Mac 1")
        XCTAssertNil(LabDeviceRules.showSetupBlockReason(name: "Lab Mac 1", link: .ready, inSession: false))
        XCTAssertNotNil(LabDeviceRules.showSetupBlockReason(name: "Lab Mac 1", link: .ready, inSession: true), "the window never opens over a session")
        XCTAssertEqual(LabDeviceRules.showSetupBlockReason(name: "Lab Mac 1", link: .notConnected, inSession: false),
                       "Lab Mac 1 is not on the network. Switch it on, then press this.")
    }
}
