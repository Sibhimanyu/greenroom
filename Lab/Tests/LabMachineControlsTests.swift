import XCTest

/// PROTOCOL.md 6.14 to 6.17 on the host: reading the reports, what may be asked, matching answers, and waking.
final class LabMachineControlsTests: XCTestCase {
    private func object(_ text: String) throws -> NSDictionary {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? NSDictionary)
    }

    // MARK: Reading

    func testHelloAndStatusCarryCapabilitiesAndAnOldAgentHasNone() {
        guard case .hello(let h) = LabAgentMessage.parse(#"{"type":"hello","device_id":"d","clock_us":1,"capabilities":["preview","apps.list"]}"#) else { return XCTFail() }
        XCTAssertTrue(h.capabilities.has(.preview))
        XCTAssertTrue(h.capabilities.supports(.listApps))
        XCTAssertFalse(h.capabilities.supports(.lock))
        guard case .hello(let old) = LabAgentMessage.parse(#"{"type":"hello","device_id":"d","clock_us":1}"#) else { return XCTFail() }
        XCTAssertTrue(old.capabilities.isEmpty)
        XCTAssertEqual(LabAgentMessage.parse(#"{"type":"status","helper_connected":true,"capabilities":["power.lock"]}"#),
                       .status(helperConnected: true, sessionID: nil, capabilities: ["power.lock"]))
    }

    func testABusyErrorNamesTheHolderAndReplacedIsRead() {
        XCTAssertEqual(LabAgentMessage.parse(#"{"type":"error","code":"busy","message":"x","fatal":true,"holder":"Control room B"}"#),
                       .error(code: "busy", message: "x", fatal: true, holder: "Control room B"))
        XCTAssertEqual(LabAgentMessage.parse(#"{"type":"session.stopped","session_id":"p1","reason":"replaced"}"#),
                       .sessionStopped(sessionID: "p1", reason: "replaced"))
    }

    func testDeviceInfoHasBothHalvesAndEverythingIsOptional() {
        let text = #"{"type":"device.info","model_name":"MacBook Air (13-inch, M3, 2024)","model_id":"Mac15,12","chip":"Apple M3","memory_bytes":17179869184,"os_version":"15.2","disk_free_bytes":100000000000,"disk_total_bytes":500000000000,"battery_percent":80,"charging":true,"on_ac":true,"wifi":{"ssid":"Lab","rssi_dbm":-52,"noise_dbm":-91,"tx_rate_mbps":866},"displays":[{"id":1,"width":1440,"height":900,"pixel_width":2880,"pixel_height":1800,"scale":2.0,"main":true,"builtin":true}],"captured_display":1,"screen_locked":false,"on_console":true,"secure_input":false,"appearance":"light","night_shift":false,"keep_awake":false,"input_volume":0.6,"mac":"aa:bb:cc:dd:ee:ff","interface":"en0","at_login_window":false,"controller":"Control room A","control_active":false}"#
        guard case .deviceInfo(let i) = LabAgentMessage.parse(text) else { return XCTFail() }
        XCTAssertEqual(i.batteryPercent, 80)
        XCTAssertEqual(i.wifi?.rssiDBm, -52)
        XCTAssertEqual(i.displays?.first?.pixelWidth, 2880)
        XCTAssertEqual(i.inputVolume, 0.6)
        XCTAssertEqual(i.mac, "aa:bb:cc:dd:ee:ff")
        XCTAssertEqual(i.interface, "en0")
        XCTAssertEqual(i.controller, "Control room A")
        XCTAssertEqual(i.atLoginWindow, false)
        XCTAssertEqual(i.controlActive, false)
        XCTAssertEqual(LabAgentMessage.parse(#"{"type":"device.info"}"#), .deviceInfo(LabDeviceInfo()))
    }

    func testResultsAndProgressFromTheProtocolExamples() {
        guard case .relayed(.commandResult(let ok)) = LabAgentMessage.parse(#"{"type":"command.result","request_id":"r1","name":"apps.open","ok":true}"#),
              case .relayed(.commandResult(let no)) = LabAgentMessage.parse(#"{"type":"command.result","request_id":"r1","name":"apps.open","ok":false,"code":"not_found","reason":"That app is not installed."}"#),
              case .relayed(.testProgress(let p)) = LabAgentMessage.parse(#"{"type":"test.progress","request_id":"p1","phase":"prepare","step":"quit_apps","status":"skipped","index":1,"total":8,"reason":"Skipped Notes: unsaved changes","app":"Notes"}"#)
        else { return XCTFail() }
        XCTAssertTrue(ok.ok)
        XCTAssertEqual(no.code, "not_found")
        XCTAssertEqual(p.status, .skipped)
        XCTAssertEqual(p.total, 8)
    }

    // MARK: Writing

    private func body(_ command: LabCommand) throws -> NSDictionary {
        try object(LabWire.host(.command(command.request(id: "r1", confirm: { "token-123" }))))
    }

    func testCommandsAreWrittenAsTheProtocolSays() throws {
        XCTAssertEqual(try body(.openApp(bundleID: "com.apple.Safari")),
                       ["type": "command", "request_id": "r1", "name": "apps.open", "bundle_id": "com.apple.Safari"] as NSDictionary)
        XCTAssertEqual(try body(.keepAwake(true))["on"] as? Bool, true)
        XCTAssertEqual(try body(.appearance(.dark))["mode"] as? String, "dark")
        XCTAssertEqual(try body(.selectDisplay(id: 2))["display_id"] as? Int, 2)
        XCTAssertEqual(try body(.setAudioOutput(id: "uid1"))["device"] as? String, "uid1")
        XCTAssertNil(try body(.lock)["confirm"])
        let preset = try XCTUnwrap(try body(.prepare(LabPreset(quitApps: true, keep: ["com.apple.Terminal"], openURL: "https://example.com")))["preset"] as? [String: Any])
        XCTAssertEqual(preset["quit_apps"] as? Bool, true)
        XCTAssertEqual(preset["skip_unsaved"] as? Bool, true)
        XCTAssertEqual(preset["open_url"] as? String, "https://example.com")
        let after = try XCTUnwrap(try body(.finish(LabAfterTest(dndOff: true)))["after"] as? [String: Any])
        XCTAssertEqual(after["dnd_off"] as? Bool, true)
    }

    func testOnlyTheDestructivePowerCommandsCarryAFreshConfirmToken() throws {
        for command in [LabCommand.restart, .shutDown, .logOut] {
            XCTAssertTrue(command.needsConfirm)
            XCTAssertEqual(try body(command)["confirm"] as? String, "token-123")
        }
        XCTAssertFalse(LabCommand.sleep.needsConfirm)
        let tokens = (0..<100).map { _ in LabConfirmToken.make() }
        XCTAssertEqual(Set(tokens).count, 100)
        XCTAssertTrue(tokens.allSatisfy { (8...128).contains($0.count) && $0.allSatisfy { $0.isASCII && !$0.isWhitespace } })
    }

    func testEveryCommandHasItsOwnCapabilityName() {
        let commands: [LabCommand] = [.lock, .displaySleep, .sleep, .restart, .shutDown, .logOut, .keepAwake(true), .listApps,
                                      .openApp(bundleID: "a"), .openURL("u"), .quitApp(bundleID: "a"), .forceQuitApp(bundleID: "a"),
                                      .hideOtherApps(), .nightShift(true), .appearance(.light), .selectDisplay(id: 1), .listAudioOutputs,
                                      .setAudioOutput(id: "x"), .setInputVolume(1), .doNotDisturb(true), .typeText("t"),
                                      .setClipboard("t"), .getClipboard, .prepare(LabPreset()), .finish(LabAfterTest()), .askPermission(.camera),
                                      .powerMode("low"), .displayWake]
        XCTAssertEqual(Set(commands.map(\.capability)).count, commands.count)
        XCTAssertEqual(commands.count, LabCapability.allCases.count - 4, "everything but preview, system_audio, pointer and bluetooth")
    }

    func testThePreviewFlagIsSentOnlyWhenAsked() throws {
        XCTAssertNil(try object(LabWire.sessionStart(id: "s1"))["preview"])
        XCTAssertEqual(try object(LabWire.sessionStart(id: "p1", camera: false, mic: false, fps: 3, maxDimension: 640, preview: true))["preview"] as? Bool, true)
    }

    // MARK: Matching answers (the fake connection is the send closure)

    private final class Fake {
        let queue = DispatchQueue(label: "fake")
        lazy var channel = LabCommandChannel(queue: queue)
        var sent: [CommandRequest] = []
        var results: [LabCommandResult] = []
        var steps: [LabTestProgress] = []

        func run(_ command: LabCommand, timeout: TimeInterval? = nil, done: XCTestExpectation? = nil) {
            queue.sync {
                channel.run(command, timeout: timeout, send: { text in
                    if case .command(let r)? = try? HelperJSON.decode(HostMessage.self, from: text) { sent.append(r) }
                }, progress: { self.steps.append($0) }, done: { self.results.append($0); done?.fulfill() })
            }
        }
    }

    func testAnswersMatchByRequestIDInAnyOrder() {
        let fake = Fake()
        fake.run(.lock)
        fake.run(.listApps)
        let ids = fake.sent.map(\.requestID)
        XCTAssertEqual(Set(ids).count, 2)
        fake.queue.sync {
            fake.channel.result(CommandOutcome(requestID: ids[1], name: "apps.list", ok: true))
            fake.channel.result(CommandOutcome(requestID: "someone else", name: "power.lock", ok: false))
            fake.channel.result(CommandOutcome(requestID: ids[0], name: "power.lock", ok: true))
            fake.channel.result(CommandOutcome(requestID: ids[0], name: "power.lock", ok: false))   // a repeat is ignored
        }
        XCTAssertEqual(fake.results.map(\.name), ["apps.list", "power.lock"])
        XCTAssertTrue(fake.results.allSatisfy(\.ok))
        XCTAssertEqual(fake.channel.waiting, 0)
    }

    func testNoAnswerTimesOutAndProgressPushesTheDeadlineBack() async {
        XCTAssertEqual(LabCommand.lock.timeout, 10)
        XCTAssertEqual(LabCommand.prepare(LabPreset()).timeout, 60)
        let fake = Fake()
        let silent = expectation(description: "timeout")
        fake.run(.lock, timeout: 0.05, done: silent)
        await fulfillment(of: [silent], timeout: 10)
        XCTAssertEqual(fake.results.map(\.code), ["timeout"])

        let slow = expectation(description: "prepared")
        // Three gaps of 0.8 s outlast the 2 s deadline, so only progress can keep it alive; each has 1.2 s to spare.
        fake.run(.prepare(LabPreset()), timeout: 2, done: slow)
        let id = fake.sent[1].requestID
        for i in 1...3 {
            try? await Task.sleep(nanoseconds: 800_000_000)
            fake.queue.sync { fake.channel.progress(StepProgress(requestID: id, phase: "prepare", step: "volume", status: .ok, index: i, total: 3)) }
        }
        fake.queue.sync { fake.channel.result(CommandOutcome(requestID: id, name: "test.prepare", ok: true)) }
        await fulfillment(of: [slow], timeout: 10)
        XCTAssertEqual(fake.results.last?.ok, true)
        XCTAssertEqual(fake.steps.map(\.index), [1, 2, 3])
    }

    func testALostLinkFailsEverythingWaiting() {
        let fake = Fake()
        fake.run(.lock)
        fake.run(.sleep)
        fake.queue.sync { fake.channel.failAll("gone") }
        XCTAssertEqual(fake.results.map(\.code), ["disconnected", "disconnected"])
        XCTAssertEqual(fake.channel.waiting, 0)
    }

    // MARK: The hub

    @MainActor
    func testTheHubGatesWhatAnUnlinkedOrUnknownDeviceCanDo() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("labctl-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let store = LabDeviceStore(directory: dir)
        store.save([LabPairedDevice(id: "d1", name: "Lab 1", pairedAt: 0, mac: "aa:bb:cc:dd:ee:ff")])
        let hub = LabDeviceHub(store: store, trust: LabTrustStore(keychain: LabMemoryKeychain()), network: false)
        XCTAssertTrue(hub.capabilities(for: "d1").isEmpty)
        XCTAssertEqual(hub.blockReason(.lock, on: "d1"), "Lab 1 is not connected.")
        XCTAssertTrue(hub.canWake("d1"), "the address is kept across launches")
        XCTAssertFalse(hub.canWake("nope"))
        let result = await hub.run(.lock, on: "d1")
        XCTAssertEqual(result.code, "not_connected")
        let unknown = await hub.run(.lock, on: "nope")
        XCTAssertFalse(unknown.ok)
    }

    // MARK: Wake-on-LAN

    func testTheMagicPacket() {
        let mac: [UInt8] = [0xAA, 0xBB, 0xCC, 0x0D, 0xEE, 0x01]
        let packet = LabWakeOnLAN.magicPacket(mac: "aa:bb:cc:d:ee:01")
        XCTAssertEqual(packet?.count, 102)
        XCTAssertEqual(packet, Data([UInt8](repeating: 0xFF, count: 6) + Array([[UInt8]](repeating: mac, count: 16).joined())))
        XCTAssertEqual(LabWakeOnLAN.magicPacket(mac: "AA-BB-CC-0D-EE-01"), packet)
        for bad in ["", "aa:bb:cc:dd:ee", "aa:bb:cc:dd:ee:gg", "aaa:bb:cc:dd:ee:ff"] { XCTAssertNil(LabWakeOnLAN.magicPacket(mac: bad), bad) }
    }

    func testWakeGoesToEveryBroadcastAddressOnBothPorts() {
        var sent: [String] = []
        XCTAssertTrue(LabWakeOnLAN.wake(mac: "aa:bb:cc:dd:ee:ff", broadcasts: ["192.168.1.255"]) { _, host, port in sent.append("\(host):\(port)"); return true })
        XCTAssertEqual(sent, ["192.168.1.255:9", "192.168.1.255:7", "255.255.255.255:9", "255.255.255.255:7"])
        XCTAssertFalse(LabWakeOnLAN.wake(mac: "nonsense", broadcasts: []) { _, _, _ in true })
        XCTAssertFalse(LabWakeOnLAN.wake(mac: "aa:bb:cc:dd:ee:ff", broadcasts: []) { _, _, _ in false })
    }
}
