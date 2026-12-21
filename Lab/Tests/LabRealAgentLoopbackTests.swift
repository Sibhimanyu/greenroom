//
//  LabRealAgentLoopbackTests.swift
//
//  End to end on this Mac, no network and no GUI: the Swift host (`LabPairingClient`, `LabRealAgent`) against a real
//  `labagent run --loopback` process and the real Swift session helper in `--selftest` mode (synthetic screen, camera, mic,
//  overlay, injector and speaker; real VideoToolbox and Opus encoders). It pairs (a wrong code first), starts a session
//  with Slow 3G (dry run), decodes H.264 and Opus with Greenroom's own decoders, sends a mark, a take-control click and
//  talk-back, stops, and finally unpairs from the agent's side.
//
//  Skipped, with a message, when the binaries are not built: `Lab/scripts/check.sh` builds both. Override the places with
//  LABAGENT_BIN and LABHELPER_BIN.
//
import Network
import XCTest

private final class RecordingSink: LabMediaSink, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var pictures: [LabVideoTrack: [LabPicture]] = [:]
    private(set) var audio: [LabAudioBlock] = []
    private(set) var inputs: [LabInputEvent] = []
    private(set) var signals: [LabDeviceSignal] = []

    func labPicture(_ picture: LabPicture, track: LabVideoTrack, device: String) { lock.lock(); pictures[track, default: []].append(picture); lock.unlock() }
    func labAudio(_ block: LabAudioBlock, device: String) { lock.lock(); audio.append(block); lock.unlock() }
    func labInput(_ event: LabInputEvent, device: String) { lock.lock(); inputs.append(event); lock.unlock() }
    func labSignal(_ signal: LabDeviceSignal, device: String) { lock.lock(); signals.append(signal); lock.unlock() }

    func read<T>(_ f: (RecordingSink) -> T) -> T { lock.lock(); defer { lock.unlock() }; return f(self) }
}

final class LabRealAgentLoopbackTests: XCTestCase {
    private var processes: [Process] = []
    private var dir: URL!

    override func tearDown() {
        for p in processes where p.isRunning { p.terminate() }
        processes = []
        if let dir { try? FileManager.default.removeItem(at: dir) }
        super.tearDown()
    }

    // MARK: Helpers

    private static var labRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    }

    private func binary(env: String, relative: [String]) throws -> URL {
        if let p = ProcessInfo.processInfo.environment[env], FileManager.default.isExecutableFile(atPath: p) { return URL(fileURLWithPath: p) }
        for r in relative {
            let u = Self.labRoot.appendingPathComponent(r)
            if FileManager.default.isExecutableFile(atPath: u.path) { return u }
        }
        throw XCTSkip("\(env) not set and the binary is not built (run Lab/scripts/check.sh, which builds labagent and the helper): skipping the loopback test")
    }

    private func run(_ exe: URL, _ args: [String], capture: Bool = true) throws -> (Process, Pipe) {
        let p = Process()
        p.executableURL = exe
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        try p.run()
        processes.append(p)
        return (p, out)
    }

    /// Reads a pipe on a background thread into a buffer you can poll.
    private final class Tail: @unchecked Sendable {
        private let lock = NSLock()
        private var text = ""
        init(_ pipe: Pipe) {
            pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
                let d = h.availableData
                guard let self, !d.isEmpty else { h.readabilityHandler = nil; return }
                self.lock.lock(); self.text += String(decoding: d, as: UTF8.self); self.lock.unlock()
            }
        }
        var all: String { lock.lock(); defer { lock.unlock() }; return text }
    }

    private func waitUntil(_ seconds: Double, _ what: String, file: StaticString = #filePath, line: UInt = #line, _ cond: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end { if cond() { return }; try? await Task.sleep(nanoseconds: 50_000_000) }
        XCTFail("timed out waiting for \(what)", file: file, line: line)
    }

    private func firstMatch(_ pattern: String, in s: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern), let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              m.numberOfRanges > 1, let r = Range(m.range(at: 1), in: s) else { return nil }
        return String(s[r])
    }

    // MARK: The test

    func testPairsStreamsMarksControlsAndTalksAgainstARealAgentAndHelper() async throws {
        let agentBin = try binary(env: "LABAGENT_BIN", relative: ["Agent/target/debug/labagent"])
        let helperBin = try binary(env: "LABHELPER_BIN", relative: [
            "../.build/LabHelperDerivedData/Build/Products/Debug/GreenroomLabHelper.app/Contents/MacOS/GreenroomLabHelper",
            "Agent/helper/.build/Build/Products/Debug/GreenroomLabHelper.app/Contents/MacOS/GreenroomLabHelper",
        ])

        // Unix socket paths are short: keep the state directory out of the long DerivedData path.
        dir = URL(fileURLWithPath: "/private/tmp/labe2e-\(UUID().uuidString.prefix(6))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let state = dir.appendingPathComponent("agent").path
        let port = UInt16(40_000 + Int.random(in: 0..<20_000))

        let (_, agentOut) = try run(agentBin, ["--state-dir", state, "run", "--loopback", "--port", String(port), "--name", "Loopback Lab Mac"])
        let agentTail = Tail(agentOut)
        await waitUntil(10, "the agent to listen") { agentTail.all.contains("listening on") && agentTail.all.contains("helper socket") }
        guard let helperSocket = firstMatch(#"helper socket (\S+)"#, in: agentTail.all) else { return XCTFail("no helper socket in: \(agentTail.all)") }

        let (_, helperOut) = try run(helperBin, ["--selftest", "--socket", helperSocket])
        let helperTail = Tail(helperOut)

        // Pairing code from the admin socket, as an operator would.
        // (`labagent pair` stays up until a host pairs or the window closes, so read its first line, don't wait for it to exit.)
        let (_, pairOut) = try run(agentBin, ["--state-dir", state, "pair"])
        let pairTail = Tail(pairOut)
        await waitUntil(10, "the pairing code") { self.firstMatch(#"Pairing code for .*: (\d{6})"#, in: pairTail.all) != nil }
        guard let code = firstMatch(#"Pairing code for .*: (\d{6})"#, in: pairTail.all) else { return XCTFail("no pairing code in: \(pairTail.all)") }

        // The host: own identity in a temp folder, memory secrets, memory trust store.
        let identityDir = dir.appendingPathComponent("host")
        try FileManager.default.createDirectory(at: identityDir, withIntermediateDirectories: true)
        let defaults = UserDefaults(suiteName: "labe2e-\(UUID().uuidString)")!
        let host = try LabHostIdentity.load(directory: identityDir, secrets: .memory(), defaults: defaults)
        let endpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)

        // A wrong code is refused and counted; the right one pairs.
        let wrong = code == "000000" ? "111111" : "000000"
        let refused = await LabPairingClient(endpoint: endpoint, interface: .loopback, host: host, hostName: "Control room", code: wrong).run()
        guard case let .failure(.refused(reason, tries)) = refused else { return XCTFail("a wrong code should be refused, got \(refused); agent said: \(agentTail.all)") }
        XCTAssertEqual(reason, "wrong_code")
        XCTAssertEqual(tries, 2)

        let paired = await LabPairingClient(endpoint: endpoint, interface: .loopback, host: host, hostName: "Control room", code: code).run()
        guard case let .success(ok) = paired else { return XCTFail("pairing failed: \(paired)") }
        XCTAssertTrue(LabFingerprint.isValid(ok.agent.fingerprint))
        let trust = LabTrustStore(keychain: LabMemoryKeychain())
        XCTAssertTrue(trust.save(ok.agent))

        // The connection.
        let agent = LabRealAgent(deviceID: ok.agent.deviceID, name: ok.agent.name,
                                 env: LabAgentEnvironment(identity: { host }, interface: { _ in .loopback }, trust: trust, hostName: { "Control room" }))
        agent.setEndpoint(endpoint)
        let sink = RecordingSink()
        agent.connect(sink: sink)
        await waitUntil(10, "the link") { sink.read { $0.signals.contains(.connected) } }
        await waitUntil(10, "clock samples") { agent.clockSnapshot().samples >= 3 }
        XCTAssertNotNil(agent.clockSnapshot().offsetUs)
        XCTAssertTrue(agent.status().linked)

        // Wait for the helper (devices up), then a session with Slow 3G.
        await waitUntil(15, "the helper to connect to the agent") {
            let p = Process(); p.executableURL = agentBin; p.arguments = ["--state-dir", state, "status"]
            let out = Pipe(); p.standardOutput = out; p.standardError = FileHandle.nullDevice
            guard (try? p.run()) != nil else { return false }
            let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            return text.contains("Helper     connected")
        }
        agent.send(.networkProfile(.preset(.slow3G)))
        agent.send(.sessionStart(name: "e2e"))
        await waitUntil(15, "the confirmed profile") {
            sink.read { $0.signals.contains { if case let .profileApplied(v?, _) = $0 { return v.downKbps == 400 }; return false } }
        }

        // Pictures and sound decode and carry host times near now.
        await waitUntil(20, "screen pictures") { sink.read { ($0.pictures[.screen]?.count ?? 0) >= 3 } }
        await waitUntil(20, "camera pictures") { sink.read { ($0.pictures[.camera]?.count ?? 0) >= 1 } }
        await waitUntil(20, "microphone audio") { sink.read { $0.audio.reduce(0) { $0 + $1.samples.count } >= 9_600 } }
        await waitUntil(20, "a click from the tester") { sink.read { !$0.inputs.isEmpty } }
        let hostNow = LabTakeClock.hostNow()
        sink.read { s in
            if let p = s.pictures[.screen]?.last { XCTAssertEqual(p.hostTime, hostNow, accuracy: 60) }
            XCTAssertTrue(s.audio.allSatisfy { $0.samples.allSatisfy { $0.isFinite } })
        }

        // A mark: an arrow reaches the overlay with two points.
        let arrow = LabMarkRecord(tool: "arrow", color: "#FF3B30", points: [[0.25, 0.5], [0.75, 0.5]])
        agent.send(.marks(LabMarkRules.State(marks: [arrow], inProgress: nil)))

        // Take control, then a click at (0.5, 0.25).
        agent.send(.control(on: true))
        await waitUntil(10, "control.started") { sink.read { $0.signals.contains(.controlStarted) } }
        agent.send(.controlInput(.button(x: 0.5, y: 0.25, button: .left, action: .click)))

        // Talk-back: one silent-ish block through the real Opus encoder.
        agent.send(.talk(on: true))
        let encoder = LabOpusTalkEncoder()
        XCTAssertTrue(encoder.isAvailable)
        var packets: [Data] = []
        for i in 0..<5 { packets += encoder.encode([Float](repeating: 0, count: 960), hostStart: Double(i) * 0.02) }
        XCTAssertFalse(packets.isEmpty)
        try await Task.sleep(nanoseconds: 300_000_000)
        for p in packets { agent.send(.talkAudio(p)); try await Task.sleep(nanoseconds: 20_000_000) }
        try await Task.sleep(nanoseconds: 400_000_000)
        agent.send(.talk(on: false))
        agent.send(.control(on: false))
        agent.send(.sessionStop)
        try await Task.sleep(nanoseconds: 800_000_000)

        // Unpair from the agent's side: the host is told, and does not keep retrying.
        let (unpair, _) = try run(agentBin, ["--state-dir", state, "unpair", "Control room"])
        await waitUntil(10, "unpair to finish") { !unpair.isRunning }
        await waitUntil(10, "the agent to drop us") { sink.read { $0.signals.contains { if case .lost = $0 { return true }; return false } } }
        agent.disconnect()

        // Read what the helper did (it prints unbuffered; stop it first).
        for p in processes where p.isRunning { p.terminate() }
        try await Task.sleep(nanoseconds: 300_000_000)
        let events: [[String: Any]] = helperTail.all.split(separator: "\n").compactMap { line in
            guard line.hasPrefix("SELFTEST "), let d = line.dropFirst(9).data(using: .utf8) else { return nil }
            return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
        }
        let names = events.compactMap { $0["event"] as? String }

        let updates = events.filter { $0["event"] as? String == "overlay.update" }
        let marksSeen = updates.compactMap { ($0["marks"] as? [[String: Any]])?.first }
        XCTAssertTrue(marksSeen.contains { ($0["tool"] as? String) == "arrow" && ($0["count"] as? Int) == 2 }, "the arrow should reach the overlay: \(names)")

        let injected = events.filter { $0["event"] as? String == "inject" }.compactMap { $0["action"] as? String }
        XCTAssertTrue(injected.contains { $0.contains("720.0, 225.0") }, "the click at 0.5, 0.25 should be injected: \(injected)")

        let played = events.first { $0["event"] as? String == "speaker.play" }
        XCTAssertNotNil(played, "the speaker should be given a talk packet: \(names)")
        if let n = played?["decodedSamples"] as? Int { XCTAssertTrue([840, 960].contains(n), "decoded \(n) samples") }
    }
}
