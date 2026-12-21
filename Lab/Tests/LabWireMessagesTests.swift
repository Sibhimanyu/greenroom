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

    func testSessionStartCarriesAPresetOrACustomProfile() throws {
        let a = try object(LabWire.sessionStart(id: "s1", camera: false, profile: .preset(.slow3G)))
        XCTAssertEqual(a["type"] as? String, "session.start")
        XCTAssertEqual(a["profile"] as? NSDictionary, ["preset": "slow_3g"] as NSDictionary)
        XCTAssertEqual(a["camera"] as? Bool, false)
        XCTAssertEqual(a["fps"] as? Int, 30)
        XCTAssertEqual(a["max_dimension"] as? Int, 1920)
        let custom = LabCustomProfile(name: "Hotel", values: NetworkProfileValues(downKbps: 2000, upKbps: 500, delayMs: 60, jitterMs: 30, lossPercent: 3))
        let b = try object(LabWire.profileSet(.custom(custom)))
        XCTAssertEqual(b["profile"] as? NSDictionary, ["name": "Hotel", "down_kbps": 2000, "up_kbps": 500, "delay_ms": 60, "jitter_ms": 30, "loss_pct": 3] as NSDictionary)
    }

    func testAllFourPresetsHaveTheAgentsKeys() {
        XCTAssertEqual(LabNetworkPreset.allCases.map(LabWire.presetKey), ["good_wifi", "slow_3g", "patchy_wifi", "offline"])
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
        XCTAssertEqual(try object(LabWire.profileClear), ["type": "profile.clear"] as NSDictionary)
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
            guard case .relayed = LabAgentMessage.parse(text) else { XCTFail("not read: \(text)"); continue }
        }
    }

    // MARK: Agent to host

    func testHello() throws {
        let text = #"{"type":"hello","v":1,"device_id":"913276a17af9ae91","name":"Lab Mac 1","os":"macos","agent_version":"0.1.0","wired":{"interface":"en5","ok":true},"shaping":{"interface":"en0","available":true},"helper_connected":true,"session_id":null,"clock_us":48213377}"#
        guard case .hello(let h) = LabAgentMessage.parse(text) else { return XCTFail() }
        XCTAssertEqual(h.deviceID, "913276a17af9ae91")
        XCTAssertEqual(h.wired, LabWiredStatus(interface: "en5", ok: true))
        XCTAssertEqual(h.shaping, LabShapingStatus(interface: "en0", available: true))
        XCTAssertTrue(h.helperConnected)
        XCTAssertNil(h.sessionID)
        XCTAssertEqual(h.clockUs, 48213377)
        // A cable out.
        let out = text.replacingOccurrences(of: #""ok":true"#, with: #""ok":false"#)
        guard case .hello(let h2) = LabAgentMessage.parse(out) else { return XCTFail() }
        XCTAssertFalse(h2.wired.ok)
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

    func testProfileConfirmedKeepsFractionsOfAPercent() {
        let text = #"{"type":"profile.confirmed","profile":{"name":"Slow 3G","down_kbps":400,"up_kbps":400,"delay_ms":400,"jitter_ms":50,"loss_pct":0.5},"interface":"en0","applied":true,"dry_run":false}"#
        guard case .profileConfirmed(let c) = LabAgentMessage.parse(text) else { return XCTFail() }
        XCTAssertEqual(c.name, "Slow 3G")
        XCTAssertEqual(c.values, LabNetworkPreset.slow3G.values, "the host's Slow 3G is the agent's")
        XCTAssertEqual(c.values?.summary, "0.4 Mbps down \u{00B7} 400 ms \u{00B7} 0.5% loss")
        XCTAssertTrue(c.applied); XCTAssertFalse(c.dryRun)
        guard case .profileConfirmed(let cleared) = LabAgentMessage.parse(#"{"type":"profile.confirmed","profile":null,"interface":"en0","applied":false,"dry_run":true}"#) else { return XCTFail() }
        XCTAssertNil(cleared.values)
        XCTAssertTrue(cleared.dryRun)
    }

    func testPresetsAreTheAgentsValues() {
        XCTAssertEqual(LabNetworkPreset.goodWifi.values, NetworkProfileValues(downKbps: 30_000, upKbps: 15_000, delayMs: 10, jitterMs: 2, lossPercent: 0))
        XCTAssertEqual(LabNetworkPreset.patchyWifi.values, NetworkProfileValues(downKbps: 5_000, upKbps: 2_000, delayMs: 80, jitterMs: 60, lossPercent: 8))
        XCTAssertEqual(LabNetworkPreset.offline.values.lossPercent, 100)
    }

    func testPairingMessages() {
        let spake = Data(repeating: 0x42, count: 33)
        let text = #"{"type":"pair.spake","spake":"\#(spake.base64EncodedString())","fingerprint":"aa","device_id":"913276a17af9ae91","name":"Lab Mac 1"}"#
        XCTAssertEqual(LabAgentMessage.parse(text), .pairSpake(spake: spake, fingerprint: "aa", deviceID: "913276a17af9ae91", name: "Lab Mac 1"))
        XCTAssertEqual(LabAgentMessage.parse(#"{"type":"pair.confirm","mac":"ab"}"#), .pairConfirm(mac: "ab"))
        XCTAssertEqual(LabAgentMessage.parse(#"{"type":"pair.paired","device_id":"d"}"#), .pairPaired(deviceID: "d"))
        XCTAssertEqual(LabAgentMessage.parse(#"{"type":"pair.failed","reason":"wrong_code","tries_left":2}"#), .pairFailed(reason: "wrong_code", triesLeft: 2))
    }
}
