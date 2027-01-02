//
//  LabRealAgentLoopbackTests.swift
//
//  End to end on this Mac, no network and no GUI: the Swift host (`LabPairRequestClient`, `LabPairingClient`, `LabRealAgent`)
//  against a real `grlab run --loopback` process and the real Swift session helper in `--selftest` mode (synthetic screen,
//  camera, mic, overlay, injector, speaker and pairing card; real VideoToolbox and Opus encoders). It asks the agent to show a
//  code (`pair.request`); the helper in selftest mode prints the code it would show on screen as a stdout line
//  `SELFTEST {"event":"pairing.show","code":"123456",...}`, which the test reads and types, as a person would (a wrong code
//  first). Then it starts a session, decodes H.264 and Opus with Greenroom's own decoders, sends a mark, a take-control click
//  and talk-back, stops, and finally unpairs from the agent's side.
//
//  Skipped, with a message, when the binaries are not built: `Lab/scripts/check.sh` builds both. Override the places with
//  GRLAB_BIN and LABHELPER_BIN.
//
import AVFoundation
import Network
import SwiftUI
import XCTest

private final class RecordingSink: LabMediaSink, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var pictures: [LabVideoTrack: [LabPicture]] = [:]
    private(set) var audio: [LabAudioBlock] = []
    private(set) var inputs: [LabInputEvent] = []
    private(set) var signals: [LabDeviceSignal] = []

    func labPicture(_ picture: LabPicture, track: LabVideoTrack, device: String) { lock.lock(); pictures[track, default: []].append(picture); lock.unlock() }
    func labAudio(_ block: LabAudioBlock, device: String) { lock.lock(); audio.append(block); lock.unlock() }
    private(set) var web: [LabWebMessage] = []
    func labWeb(_ message: LabWebMessage, device: String) { lock.lock(); web.append(message); lock.unlock() }
    private(set) var sound: [LabSoundBlock] = []
    func labSound(_ block: LabSoundBlock, device: String) { lock.lock(); sound.append(block); lock.unlock() }
    func labInput(_ event: LabInputEvent, device: String) { lock.lock(); inputs.append(event); lock.unlock() }
    func labSignal(_ signal: LabDeviceSignal, device: String) { lock.lock(); signals.append(signal); lock.unlock() }

    func read<T>(_ f: (RecordingSink) -> T) -> T { lock.lock(); defer { lock.unlock() }; return f(self) }
}

private final class Steps: @unchecked Sendable {
    private let lock = NSLock()
    private var steps: [LabTestProgress] = []
    func add(_ s: LabTestProgress) { lock.lock(); steps.append(s); lock.unlock() }
    var all: [LabTestProgress] { lock.lock(); defer { lock.unlock() }; return steps }
}

private final class Box: @unchecked Sendable {
    private let lock = NSLock()
    private var events: [LabUpdateEvent] = []
    func add(_ e: LabUpdateEvent) { lock.lock(); events.append(e); lock.unlock() }
    var all: [LabUpdateEvent] { lock.lock(); defer { lock.unlock() }; return events }
}

private struct Failed: Error, CustomStringConvertible {
    let description: String
    init(_ description: String) { self.description = description }
}

/// A talk button's microphone that hums, so the take has the control room's voice without opening this Mac's.
private final class HummingMic: LabTalkMicSource, @unchecked Sendable {
    var onBlock: (([Float], Double) -> Void)?
    var onProblem: ((String) -> Void)?
    private var timer: DispatchSourceTimer?
    func begin() {
        let t = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "lab.test.mic"))
        t.schedule(deadline: .now() + 0.02, repeating: 0.02)
        var phase = 0.0
        t.setEventHandler { [weak self] in
            var block = [Float](repeating: 0, count: 960)
            for i in 0..<960 { block[i] = Float(sin(phase)) * 0.3; phase += 2 * .pi * 330 / 48_000 }
            self?.onBlock?(block, LabTakeClock.hostNow() - 0.02)
        }
        timer = t
        t.resume()
    }
    func end() { timer?.cancel(); timer = nil }
}

final class LabRealAgentLoopbackTests: XCTestCase {
    private var processes: [Process] = []
    private var dir: URL!
    private var endpoint: NWEndpoint?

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
        throw XCTSkip("\(env) not set and the binary is not built (run Lab/scripts/check.sh, which builds grlab and the helper): skipping the loopback test")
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

    /// `seconds` is only how long to wait before giving up, so a loaded Mac gets at least 30. With `prompt`, the time itself
    /// is what is proved (something happens well before a timeout would have done it) and it stands as given.
    private func waitUntil(_ seconds: Double, _ what: String, prompt: Bool = false, file: StaticString = #filePath, line: UInt = #line,
                           _ cond: () -> Bool) async {
        let end = Date().addingTimeInterval(prompt ? seconds : max(seconds, 30))
        while Date() < end { if cond() { return }; try? await Task.sleep(nanoseconds: 50_000_000) }
        XCTFail("timed out waiting for \(what)", file: file, line: line)
    }

    private func firstMatch(_ pattern: String, in s: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern), let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
              m.numberOfRanges > 1, let r = Range(m.range(at: 1), in: s) else { return nil }
        return String(s[r])
    }

    /// `grlab status` as text (the helper line says whether the session helper is connected).
    private func agentStatus(_ agentBin: URL, _ state: String) -> String {
        let p = Process(); p.executableURL = agentBin; p.arguments = ["--state-dir", state, "status"]
        let out = Pipe(); p.standardOutput = out; p.standardError = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return "" }
        return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
    }

    /// The newest code the helper (in --selftest mode) printed as `SELFTEST {"event":"pairing.show","code":"123456",...}`.
    private func shownCode(_ helperOutput: String) -> String? {
        let codes: [String] = helperOutput.split(separator: "\n").compactMap { line in
            guard line.hasPrefix("SELFTEST "), let d = line.dropFirst(9).data(using: .utf8),
                  let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], o["event"] as? String == "pairing.show" else { return nil }
            return o["code"] as? String
        }
        return codes.last
    }

    // MARK: Pairing

    private struct Lab {
        var state: String
        var host: LabHostIdentity
        var trust: LabTrustStore
        var endpoint: NWEndpoint
        var paired: LabPairingClient.Paired
        var helper: Tail
        var agent: Tail
    }

    /// A real agent and helper, paired with this "control room" the way a person does it.
    private func pairedLab(agentBin: URL, helperBin: URL, between: ((String) throws -> String)? = nil) async throws -> Lab {
        // Unix socket paths are short: keep the state directory out of the long DerivedData path.
        dir = URL(fileURLWithPath: "/private/tmp/labe2e-\(UUID().uuidString.prefix(6))")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let state = dir.appendingPathComponent("agent").path

        let (_, agentOut) = try run(agentBin, ["--state-dir", state, "run", "--loopback", "--port", "0", "--name", "Loopback Lab Mac"])
        let agentTail = Tail(agentOut)
        await waitUntil(10, "the agent to listen") { agentTail.all.contains("listening on") && agentTail.all.contains("helper socket") }
        guard let helperSocket = firstMatch(#"helper socket (\S+)"#, in: agentTail.all) else { throw Failed("no helper socket in: \(agentTail.all)") }

        // Port 0: the system picks a free one, so two test runs on this Mac cannot collide.
        guard let port = firstMatch(#"listening on [^\s,]*:(\d+)"#, in: agentTail.all).flatMap({ UInt16($0) }) else { throw Failed("no port in: \(agentTail.all)") }

        let (_, helperOut) = try run(helperBin, ["--selftest", "--socket", try between?(helperSocket) ?? helperSocket])
        let helperTail = Tail(helperOut)

        // The host: own identity in a temp folder, memory secrets, memory trust store.
        let identityDir = dir.appendingPathComponent("host")
        try FileManager.default.createDirectory(at: identityDir, withIntermediateDirectories: true)
        let defaults = UserDefaults(suiteName: "labe2e-\(UUID().uuidString)")!
        let host = try LabHostIdentity.load(directory: identityDir, secrets: .memory(), defaults: defaults)
        let endpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)

        // Press Pair: the agent has the helper show a code on the tester's screen. (Wait for the helper to be up first.)
        await waitUntil(15, "the helper to connect to the agent") { self.agentStatus(agentBin, state).range(of: #"Helper +connected"#, options: .regularExpression) != nil }
        let requested = await LabPairRequestClient(endpoint: endpoint, host: host, hostName: "Control room").request()
        guard case let .success(window) = requested else { throw Failed("pair.request failed: \(requested); agent said: \(agentTail.all)") }
        XCTAssertEqual(window, 300, "the window is five minutes")
        // The code never comes over the wire: read it off the helper's (selftest) screen, as the person would.
        await waitUntil(10, "the code on the tester's screen") { self.shownCode(helperTail.all) != nil }
        guard let code = shownCode(helperTail.all) else { throw Failed("no pairing.show in the helper's output: \(helperTail.all)") }

        // A wrong code is refused and counted; the right one pairs.
        let wrong = code == "000000" ? "111111" : "000000"
        let refused = await LabPairingClient(endpoint: endpoint, host: host, hostName: "Control room", code: wrong).run()
        guard case let .failure(.refused(reason, tries)) = refused else { throw Failed("a wrong code should be refused, got \(refused); agent said: \(agentTail.all)") }
        XCTAssertEqual(reason, "wrong_code")
        XCTAssertEqual(tries, 2)

        let paired = await LabPairingClient(endpoint: endpoint, host: host, hostName: "Control room", code: code).run()
        guard case let .success(ok) = paired else { throw Failed("pairing failed: \(paired)") }
        XCTAssertTrue(LabFingerprint.isValid(ok.agent.fingerprint))
        let trust = LabTrustStore(keychain: LabMemoryKeychain())
        XCTAssertTrue(trust.save(ok.agent))

        return Lab(state: state, host: host, trust: trust, endpoint: endpoint, paired: ok, helper: helperTail, agent: agentTail)
    }

    // MARK: A website test, to the files

    /// `web.open` to a stored `.web.json`, through the real agent, the real helper (--selftest) and the real recorder
    /// script. The selftest helper only says a Chrome is up, on a port where nothing listens, so what it says goes through
    /// a relay that names the port of a headless Chrome started here: no window, a new empty profile, only this Mac.
    @MainActor
    func testAWebsiteTestIsStoredWithItsTake() async throws {
        let agentBin = try binary(env: "GRLAB_BIN", relative: ["Agent/target/debug/grlab"])
        let helperBin = try binary(env: "LABHELPER_BIN", relative: [
            "../.build/LabHelperDerivedData/Build/Products/Debug/GreenroomLabHelper.app/Contents/MacOS/GreenroomLabHelper",
            "Agent/helper/.build/Build/Products/Debug/GreenroomLabHelper.app/Contents/MacOS/GreenroomLabHelper",
        ])
        let chromeBin = URL(fileURLWithPath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")
        guard FileManager.default.isExecutableFile(atPath: chromeBin.path) else { throw XCTSkip("Google Chrome is not installed here") }

        let site = try LabTestSite()
        defer { site.stop() }
        await waitUntil(10, "the local site") { site.port != nil }
        let address = "http://127.0.0.1:\(try XCTUnwrap(site.port))/shop"

        var relay: LabHelperRelay?
        defer { relay?.stop() }
        var chromePort = 0
        let lab = try await pairedLab(agentBin: agentBin, helperBin: helperBin) { socket in
            let profile = self.dir.appendingPathComponent("chrome")
            let chrome = Process()
            chrome.executableURL = chromeBin
            chrome.arguments = ["--headless=new", "--remote-debugging-port=0", "--no-first-run", "--no-default-browser-check",
                                "--use-mock-keychain", "--password-store=basic", "--disable-background-networking",
                                "--disable-component-update", "--disable-sync", "--no-proxy-server", "--window-size=1200,800",
                                "--disable-renderer-backgrounding", "--disable-backgrounding-occluded-windows",
                                "--disable-background-timer-throttling",
                                "--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1", "--user-data-dir=\(profile.path)", "about:blank"]
            chrome.standardOutput = FileHandle.nullDevice; chrome.standardError = FileHandle.nullDevice
            try chrome.run()
            self.processes.append(chrome)
            let file = profile.appendingPathComponent("DevToolsActivePort")
            let end = Date().addingTimeInterval(30)
            while chromePort == 0, Date() < end {
                chromePort = (try? String(contentsOf: file, encoding: .utf8))?.split(separator: "\n").first.flatMap { Int($0) } ?? 0
                Thread.sleep(forTimeInterval: 0.05)
            }
            guard chromePort != 0 else { throw Failed("Chrome did not open a debugging port") }
            let made = try LabHelperRelay(listen: self.dir.appendingPathComponent("r.sock").path, to: socket, chromePort: chromePort)
            relay = made
            return made.path
        }

        let id = lab.paired.agent.deviceID
        let devices = LabDeviceStore(directory: dir.appendingPathComponent("support"))
        devices.save([LabPairedDevice(id: id, name: "Loop Mac", pairedAt: 0)])
        let host = lab.host
        let hub = LabDeviceHub(store: devices, trust: lab.trust, network: false, identity: { host })
        let fleet = LabControlRoomModel(hub: hub, store: LabSessionStore(root: dir.appendingPathComponent("sessions")),
                                        talkMic: HummingMic(), freeBytes: { 100_000_000_000 })
        fleet.open()
        defer { fleet.close() }
        hub.locate(id, at: lab.endpoint)
        let tile = try XCTUnwrap(fleet.tiles.first)
        await waitUntil(15, "the link") { tile.isConnected }
        fleet.setGridVisible(true)
        await waitUntil(20, "a preview picture") { tile.hasScreen }
        fleet.startTimeout = 60
        fleet.record([id])
        await waitUntil(60, "the take to begin") { fleet.state == .recording }
        let folder = try XCTUnwrap(fleet.folder)

        await waitUntil(10, "the agent to offer the website test") { fleet.web.openBlockReason(id) == nil }
        XCTAssertEqual(fleet.web.open(address, on: [id]), [])
        await waitUntil(40, "the page to be open") { fleet.web.tests[id]?.state == .open }
        XCTAssertEqual(fleet.web.tests[id]?.state, .open, fleet.notice ?? "")
        // The page settles (its layout is sent), then the tester presses the button.
        try await Task.sleep(nanoseconds: 2_500_000_000)
        try await click(port: chromePort, x: 60, y: 40)
        try await Task.sleep(nanoseconds: 2_000_000_000)
        fleet.web.close([id])
        try await Task.sleep(nanoseconds: 2_000_000_000)
        fleet.stopWithoutAsking()
        await waitUntil(60, "the take to be saved") { fleet.state == .idle }

        let take = LabTakeFiles.takeURL(name: "Take 1", in: folder)
        let web = try XCTUnwrap(LabWebStore.load(device: tile.folderName, for: take), lab.agent.all)
        XCTAssertEqual(web.url, address)
        let kinds = web.events.map(\.kind)
        for kind in ["visit.start", "view", "visit.end"] { XCTAssertTrue(kinds.contains(kind), "\(kind) in \(kinds)") }
        XCTAssertEqual(web.events.map(\.t), web.events.map(\.t).sorted())
        XCTAssertEqual(web.events.first { $0.kind == "visit.start" }?.url, address)
        // What the page's script says of clicks and layout. A build whose script is still the stand-in has neither.
        let recorder = try String(contentsOf: Self.labRoot.appendingPathComponent("Agent/web/recorder.js"), encoding: .utf8)
        if recorder.contains("'layout'") {
            for kind in ["layout", "click", "answer"] { XCTAssertTrue(kinds.contains(kind), "\(kind) in \(kinds)") }
            let press = try XCTUnwrap(web.events.first { $0.kind == "click" })
            XCTAssertEqual(press.el?.name, "Buy")
            XCTAssertFalse(press.el?.path?.isEmpty ?? true, "the recorder's path is kept")
            XCTAssertEqual(web.events.first { $0.kind == "answer" }?.of, press.t, "the answer names its click on the take's clock")
            XCTAssertGreaterThan(press.t, 2000)
            XCTAssertTrue(web.events.contains { $0.kind == "layout" && $0.els?.contains { $0.el.name == "Buy" } == true })
        }
        let activity = try XCTUnwrap(LabWebStore.loadActivity(device: tile.folderName, for: take))
        XCTAssertTrue(activity.events.contains { $0.kind == "app" && $0.app == "Synthetic App" }, "\(activity.events)")
        for url in [LabTakeFiles.webURL(device: tile.folderName, for: take, live: true),
                    LabTakeFiles.activityURL(device: tile.folderName, for: take, live: true)] {
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), url.lastPathComponent)
        }
    }

    /// Stands for the tester's mouse, over a second DevTools connection to the page.
    private func click(port: Int, x: Int, y: Int) async throws {
        let (data, _) = try await URLSession.shared.data(from: try XCTUnwrap(URL(string: "http://127.0.0.1:\(port)/json/list")))
        let targets = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        let page = try XCTUnwrap(targets.first { $0["type"] as? String == "page" }?["webSocketDebuggerUrl"] as? String)
        let socket = URLSession.shared.webSocketTask(with: try XCTUnwrap(URL(string: page)))
        socket.resume()
        defer { socket.cancel(with: .normalClosure, reason: nil) }
        for (n, type) in ["mousePressed", "mouseReleased"].enumerated() {
            try await socket.send(.string(#"{"id":\#(n + 1),"method":"Input.dispatchMouseEvent","params":{"type":"\#(type)","x":\#(x),"y":\#(y),"button":"left","clickCount":1}}"#))
            _ = try await socket.receive()
        }
    }

    // MARK: A paired, linked agent and helper

    private func linkedAgent() async throws -> (agentBin: URL, state: String, agent: LabRealAgent, sink: RecordingSink, helper: Tail) {
        let agentBin = try binary(env: "GRLAB_BIN", relative: ["Agent/target/debug/grlab"])
        let helperBin = try binary(env: "LABHELPER_BIN", relative: [
            "../.build/LabHelperDerivedData/Build/Products/Debug/GreenroomLabHelper.app/Contents/MacOS/GreenroomLabHelper",
            "Agent/helper/.build/Build/Products/Debug/GreenroomLabHelper.app/Contents/MacOS/GreenroomLabHelper",
        ])
        let lab = try await pairedLab(agentBin: agentBin, helperBin: helperBin)
        let (host, trust, endpoint, ok) = (lab.host, lab.trust, lab.endpoint, lab.paired)

        // The connection.
        let agent = LabRealAgent(deviceID: ok.agent.deviceID, name: ok.agent.name,
                                 env: LabAgentEnvironment(identity: { host }, trust: trust, hostName: { "Control room" }))
        agent.setEndpoint(endpoint)
        self.endpoint = endpoint
        let sink = RecordingSink()
        agent.connect(sink: sink)
        await waitUntil(10, "the link") { sink.read { $0.signals.contains(.connected) } }
        await waitUntil(10, "clock samples") { agent.clockSnapshot().samples >= 3 }
        XCTAssertNotNil(agent.clockSnapshot().offsetUs)
        XCTAssertTrue(agent.status().linked)

        return (agentBin, lab.state, agent, sink, lab.helper)
    }

    private func speakerPlays(_ tail: Tail) -> Int { tail.all.components(separatedBy: "\"speaker.play\"").count - 1 }

    private func talkPackets(_ n: Int) -> [Data] {
        let encoder = LabOpusTalkEncoder()
        var packets: [Data] = []
        for i in 0..<n { packets += encoder.encode([Float](repeating: 0, count: 960), hostStart: Double(i) * 0.02) }
        return packets
    }

    /// Talk pressed on a preview, and Listen turned on while talking (the preview gives way to a full session).
    func testTalkAndListenFromARunningPreview() async throws {
        let (_, _, agent, sink, helperTail) = try await linkedAgent()
        await waitUntil(15, "the preview capability") { agent.status().capabilities.has(.preview) }

        // Talk before the talk stream exists: the packets wait for it, none are lost.
        agent.send(.sessionStart(name: "grid", preview: true))
        agent.send(.talk(on: true))
        let first = talkPackets(10)
        XCTAssertFalse(first.isEmpty)
        for p in first { agent.send(.talkAudio(p)) }
        await waitUntil(20, "the waiting packets at the speaker") { self.speakerPlays(helperTail) == first.count }
        XCTAssertFalse(agent.readyStreams().contains("mic"))

        // Listen: what `LabStreamRules` asks for once a tile is unmuted.
        agent.send(.sessionStart(name: "listen", preview: false))
        await waitUntil(20, "the full session") { sink.read { $0.signals.contains(.streaming(preview: false)) } }
        await waitUntil(20, "the streams") { agent.readyStreams().isSuperset(of: ["mic", "sound", "talk"]) }
        await waitUntil(20, "the tester's microphone") { sink.read { $0.audio.reduce(0) { $0 + $1.samples.count } >= 9_600 } }

        // An agent that does not list `web` is never sent `web.open`: the host says why instead.
        if !agent.status().capabilities.names.contains(LabWebCapability.web) {
            agent.send(.webOpen(testID: "w1", url: "https://example.com/", salt: "s"))
            await waitUntil(5, "the refusal") {
                sink.read { $0.web.contains { if case .state("w1", "failed", let why) = $0 { return why?.contains("needs an update") == true }; return false } }
            }
            XCTAssertFalse(sink.read { $0.web.contains { if case .ready = $0 { return true }; return false } })
        }
        // A refused `web.open` is answered with an error that names no test: it is given to the one waiting.
        else {
            agent.send(.webOpen(testID: "w2", url: "ftp://example.com/", salt: "s"))
            await waitUntil(10, "the refusal of a bad address") {
                sink.read { $0.web.contains { if case .state("w2", "failed", let why) = $0 { return why?.isEmpty == false }; return false } }
            }
            XCTAssertFalse(sink.read { $0.signals.contains { if case .problem = $0 { return true }; return false } }, "it is the test's to say")
        }

        // What arrived goes into the playback path (the mix is turned down: the selftest tone is not for this room).
        let router = LabMediaRouter()
        router.monitor.outputVolume = 0
        router.monitor.setMuted(false, device: "d")
        for block in sink.read({ Array($0.audio.prefix(5)) }) { router.labAudio(block, device: "d") }
        XCTAssertGreaterThan(router.monitor.scheduled, 0, "PCM reaches a player")
        router.monitor.stop()

        // The talk carries on over the new session.
        let before = speakerPlays(helperTail)
        await waitUntil(5, "the speaker again") {
            self.talkPackets(5).forEach { agent.send(.talkAudio($0)) }
            return self.speakerPlays(helperTail) > before
        }
        agent.send(.talk(on: false))
        agent.send(.sessionStop)
        try await Task.sleep(nanoseconds: 300_000_000)
        agent.disconnect()
    }

    /// The agent process is frozen, as a Mac whose Wi-Fi went off looks from here: nothing arrives and nothing closes.
    /// Left alone, the link is dropped at 15 s (the agent has ended the session by then) and the same preview is asked again.
    func testASilentDeviceIsNoticedDroppedAndItsPreviewStartedAgain() async throws {
        let (_, _, agent, sink, _) = try await linkedAgent()
        await waitUntil(15, "the preview capability") { agent.status().capabilities.has(.preview) }
        agent.send(.sessionStart(name: "grid", preview: true))
        await waitUntil(20, "the preview") { self.streaming(sink, preview: true) == 1 }
        XCTAssertNil(agent.status().silentSince)

        let pid = try XCTUnwrap(processes.first).processIdentifier
        kill(pid, SIGSTOP)
        defer { kill(pid, SIGCONT) }
        await waitUntil(9, "not responding") { agent.status().silentSince != nil }
        XCTAssertTrue(agent.status().linked, "not torn down yet")
        await waitUntil(15, "the link to be dropped") { !agent.status().linked }
        XCTAssertNotNil(agent.status().silentSince, "still counting while it retries")
        XCTAssertTrue(sink.read { $0.signals.contains { if case .lost = $0 { return true }; return false } })
        XCTAssertTrue(agent.readyStreams().isEmpty, "the media connections are closed too")

        kill(pid, SIGCONT)
        let pictures = sink.read { $0.pictures[.screen]?.count ?? 0 }
        await waitUntil(30, "the link again") { agent.status().linked && agent.status().silentSince == nil }
        await waitUntil(20, "the preview again") { self.streaming(sink, preview: true) >= 2 }
        await waitUntil(20, "a live picture") { sink.read { ($0.pictures[.screen]?.count ?? 0) > pictures } }
        XCTAssertEqual(streaming(sink, preview: false), 0, "a preview comes back as a preview")
        agent.disconnect()
    }

    /// Bonjour naming the device again while it is silent ends the dead link at once, and the full session comes back.
    func testBonjourFindingASilentDeviceAgainReconnectsAtOnce() async throws {
        let (_, _, agent, sink, _) = try await linkedAgent()
        agent.send(.sessionStart(name: "take", preview: false))
        await waitUntil(20, "the session") { self.streaming(sink, preview: false) == 1 }

        let pid = try XCTUnwrap(processes.first).processIdentifier
        kill(pid, SIGSTOP)
        defer { kill(pid, SIGCONT) }
        await waitUntil(9, "not responding") { agent.status().silentSince != nil }
        agent.setEndpoint(endpoint)
        // Left alone the link is dropped 15 s after the silence began, about 10 s from here.
        await waitUntil(7, "the dead link to be dropped", prompt: true) { !agent.status().linked }

        kill(pid, SIGCONT)
        agent.setEndpoint(endpoint)
        await waitUntil(30, "the link again") { agent.status().linked && agent.status().silentSince == nil }
        await waitUntil(20, "the session again") { self.streaming(sink, preview: false) >= 2 }
        await waitUntil(20, "the streams again") { agent.readyStreams().isSuperset(of: ["screen", "mic"]) }
        agent.disconnect()
    }

    /// The same agent, reached through a relay that can misbehave.
    private func wired() async throws -> (wire: LabFlakyWire, agent: LabRealAgent, sink: RecordingSink, helper: Tail) {
        let (_, _, agent, sink, helper) = try await linkedAgent()
        let wire = try await LabFlakyWire(to: try XCTUnwrap(endpoint))
        agent.setEndpoint(wire.endpoint)
        let linked = sink.read { $0.signals.filter { $0 == .connected }.count }
        agent.disconnect()
        agent.connect(sink: sink)
        await waitUntil(10, "the link through the relay") { sink.read { $0.signals.filter { $0 == .connected }.count } > linked && agent.status().linked }
        return (wire, agent, sink, helper)
    }

    /// Clicks and keys made while the device is silent are dropped, not queued. Here only the device's side is held back,
    /// so whatever the host did send would reach the tester's Mac.
    func testInputMadeWhileTheDeviceIsSilentNeverArrives() async throws {
        let (wire, agent, sink, helperTail) = try await wired()
        defer { wire.stop() }
        agent.send(.sessionStart(name: "control", preview: false))
        await waitUntil(20, "the session") { self.streaming(sink, preview: false) == 1 }
        agent.send(.control(on: true))
        await waitUntil(10, "control.started") { sink.read { $0.signals.contains(.controlStarted) } }

        wire.holdDevice(true)
        await waitUntil(9, "not responding") { agent.status().silentSince != nil }
        agent.send(.controlInput(.button(x: 0.9, y: 0.9, button: .left, action: .click)))
        agent.send(.controlInput(.key(name: "a", down: true, modifiers: [])))
        try await Task.sleep(nanoseconds: 500_000_000)
        wire.holdDevice(false)
        await waitUntil(10, "it answers again") { agent.status().silentSince == nil }
        XCTAssertTrue(agent.status().linked, "the same link, control still on")

        agent.send(.controlInput(.button(x: 0.5, y: 0.25, button: .left, action: .click)))
        await waitUntil(10, "the click made after") { self.injected(helperTail).contains { $0.contains("720.0, 225.0") } }
        XCTAssertTrue(injected(helperTail).allSatisfy { $0.contains("720.0, 225.0") }, "nothing but the click made after, so no key: \(injected(helperTail))")
        agent.send(.sessionStop)
        agent.disconnect()
    }

    /// The set-up window asked for between two reconnection attempts must not turn the next one into a passing visit.
    func testShowingSetupWhileReconnectingKeepsTheLink() async throws {
        let (wire, agent, sink, _) = try await wired()
        defer { wire.stop() }
        let lost = { sink.read { $0.signals.contains { if case .lost = $0 { return true }; return false } } }
        wire.cut(refuse: true)
        await waitUntil(5, "the link lost") { !agent.status().linked && lost() }
        try await Task.sleep(nanoseconds: 700_000_000)        // an attempt has failed and the next one is waiting
        agent.showSetup()
        wire.acceptAgain()
        await waitUntil(15, "the link again") { agent.status().linked }
        try await Task.sleep(nanoseconds: 2_000_000_000)
        XCTAssertTrue(agent.status().linked, "and it stays")
        agent.disconnect()
    }

    private func injected(_ tail: Tail) -> [String] {
        tail.all.split(separator: "\n").compactMap { line in
            guard line.hasPrefix("SELFTEST "), let d = line.dropFirst(9).data(using: .utf8),
                  let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], o["event"] as? String == "inject" else { return nil }
            return o["action"] as? String
        }
    }

    /// The address comes and goes five times in a row while the device is silent, a full session is asked for in the
    /// gap (the device still holds the preview under the same id), and the set-up window is asked for too.
    func testAnEndpointThatFlapsEndsLinkedWithExactlyOneSession() async throws {
        let (agentBin, state, agent, sink, _) = try await linkedAgent()
        await waitUntil(15, "the preview capability") { agent.status().capabilities.has(.preview) }
        agent.send(.sessionStart(name: "grid", preview: true))
        await waitUntil(20, "the preview") { self.streaming(sink, preview: true) == 1 }

        let pid = try XCTUnwrap(processes.first).processIdentifier
        kill(pid, SIGSTOP)
        defer { kill(pid, SIGCONT) }
        await waitUntil(9, "not responding") { agent.status().silentSince != nil }
        for _ in 0..<5 {
            agent.setEndpoint(nil)
            agent.setEndpoint(endpoint)
        }
        agent.send(.sessionStart(name: "take", preview: false))
        agent.showSetup()
        await waitUntil(7, "the dead link to be dropped", prompt: true) { !agent.status().linked }
        kill(pid, SIGCONT)

        await waitUntil(30, "the link again") { agent.status().linked && agent.status().silentSince == nil }
        await waitUntil(20, "the full session") { self.streaming(sink, preview: false) >= 1 }
        await waitUntil(20, "its streams") { agent.readyStreams().isSuperset(of: ["screen", "mic", "talk"]) }
        // Nothing late ends it or starts it a second time, and the link stays.
        let pictures = sink.read { $0.pictures[.screen]?.count ?? 0 }
        try await Task.sleep(nanoseconds: 3_000_000_000)
        XCTAssertTrue(agent.status().linked)
        XCTAssertEqual(streaming(sink, preview: false), 1)
        XCTAssertEqual(streaming(sink, preview: true), 1)
        XCTAssertTrue(agent.readyStreams().isSuperset(of: ["screen", "mic", "talk"]), "\(agent.readyStreams())")
        XCTAssertGreaterThan(sink.read { $0.pictures[.screen]?.count ?? 0 }, pictures)
        let status = agentStatus(agentBin, state)
        XCTAssertNotNil(firstMatch(#"Session +(s\S+)"#, in: status), status)
        agent.disconnect()
    }

    private func streaming(_ sink: RecordingSink, preview: Bool) -> Int {
        sink.read { $0.signals.filter { $0 == .streaming(preview: preview) }.count }
    }

    // MARK: The pointer while only viewing

    /// The machine window's picture and full screen, neither in control: a move over it goes through the real agent to the
    /// real helper's overlay, after the preview has become a full session as opening the window does.
    @MainActor
    func testPointingWhileViewingReachesTheTestersOverlay() async throws {
        _ = NSApplication.shared
        let (_, _, agent, sink, helperTail) = try await linkedAgent()
        await waitUntil(15, "the capabilities") { agent.status().capabilities.has(.preview) && agent.status().capabilities.has(.pointer) }
        agent.send(.sessionStart(name: "grid", preview: true))
        await waitUntil(20, "the preview") { self.streaming(sink, preview: true) == 1 }
        agent.send(.sessionStart(name: "window", preview: false))
        await waitUntil(20, "the full session") { self.streaming(sink, preview: false) == 1 }

        let devices = LabDeviceStore(directory: dir.appendingPathComponent("support"))
        devices.save([LabPairedDevice(id: agent.deviceID, name: "Loop", pairedAt: 0)])
        let hub = LabDeviceHub(store: devices, trust: LabTrustStore(keychain: LabMemoryKeychain()), network: false)
        hub.statusOverride[agent.deviceID] = agent.status()
        hub.refreshStatuses()
        let fleet = LabControlRoomModel(hub: hub, store: LabSessionStore(root: dir.appendingPathComponent("sessions")), connections: { _ in agent }, freeBytes: { 100_000_000_000 })
        let tile = fleet.tiles[0]
        tile.link = .connected
        tile.hasScreen = true

        // The window.
        let size = CGSize(width: 800, height: 450)
        let host = NSHostingView(rootView: LabStage(fleet: fleet, tile: tile, size: size))
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        fleet.setPointing(true, on: tile)
        try await move(over: host, to: CGPoint(x: 200, y: 225), in: window)
        await waitUntil(10, "the dot on the tester's screen") { self.dots(helperTail).contains { abs($0[0] - 360) < 8 && abs($0[1] - 450) < 8 } }

        // Full screen, still viewing.
        let full = CGSize(width: 1280, height: 720)
        let view = LabFullScreenView(frame: CGRect(origin: .zero, size: full), safeTop: 0, tile: tile, model: fleet, exit: {})
        let second = NSWindow(contentRect: CGRect(origin: .zero, size: full), styleMask: [.titled], backing: .buffered, defer: false)
        second.isReleasedWhenClosed = false
        second.contentView = view
        view.attach()
        try await move(over: view, to: CGPoint(x: 960, y: 360), in: second)
        await waitUntil(10, "the dot from full screen") { self.dots(helperTail).contains { abs($0[0] - 1080) < 8 && abs($0[1] - 450) < 8 } }

        XCTAssertFalse(tile.inControl)
        XCTAssertFalse(sink.read { $0.signals.contains(.controlStarted) })
        fleet.setPointing(false, on: tile)
        await waitUntil(10, "the dot gone") { self.dots(helperTail, hidden: true).last == [] }
        view.tearDown()
        agent.send(.sessionStop)
        agent.disconnect()
    }

    /// Lets SwiftUI lay out, then hands the view under `point` a mouse-moved event.
    @MainActor
    private func move(over content: NSView, to point: CGPoint, in window: NSWindow) async throws {
        for _ in 0..<5 {
            content.layoutSubtreeIfNeeded()
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        // The window's y runs up from the bottom.
        let location = CGPoint(x: point.x, y: content.bounds.height - point.y)
        let view = try XCTUnwrap(content.hitTest(content.superview!.convert(location, from: nil)) as? LabPointerTrackingView)
        view.mouseMoved(with: NSEvent.mouseEvent(with: .mouseMoved, location: location, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 0, pressure: 0)!)
    }

    /// Where the selftest overlay drew the pointer (pixels of its pretend 1440 x 900 display), from its `pointer.update` lines.
    private func dots(_ tail: Tail, hidden: Bool = false) -> [[Double]] {
        tail.all.split(separator: "\n").compactMap { line in
            guard line.hasPrefix("SELFTEST "), let d = line.dropFirst(9).data(using: .utf8),
                  let o = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any], o["event"] as? String == "pointer.update",
                  let dot = o["dot"] as? [Double], hidden || dot.count == 2 else { return nil }
            return dot
        }
    }

    // MARK: The test

    func testPairsStreamsMarksControlsAndTalksAgainstARealAgentAndHelper() async throws {
        let (agentBin, state, agent, sink, helperTail) = try await linkedAgent()

        // Machine controls against the real agent and the selftest helper's pretend Mac.
        await waitUntil(15, "the capabilities") { agent.status().capabilities.has(.preview) && agent.status().capabilities.has(.appsList) }
        await waitUntil(15, "device.info") { agent.status().info?.controller == "Control room" }
        let apps = await agent.run(.listApps)
        XCTAssertTrue(apps.ok, "\(apps)")
        XCTAssertFalse((apps.apps ?? []).isEmpty)
        let steps = Steps()
        let prepared = await agent.run(.prepare(LabPreset(volume: 0.5, keepAwake: true))) { steps.add($0) }
        XCTAssertTrue(prepared.ok, "\(prepared)")
        XCTAssertEqual(steps.all.map(\.step), ["volume", "keep_awake"])

        // A grid preview: the agent accepts the flag and sends the screen with no camera or microphone.
        agent.send(.sessionStart(name: "grid", preview: true))
        await waitUntil(20, "a preview picture") { sink.read { !($0.pictures[.screen] ?? []).isEmpty } }
        sink.read { s in
            XCTAssertTrue(s.signals.contains(.streaming(preview: true)))
            XCTAssertTrue(s.audio.isEmpty)
            XCTAssertTrue(s.sound.isEmpty, "a preview has none of the Mac's sound")
            XCTAssertNil(s.pictures[.camera])
        }
        XCTAssertFalse(agent.readyStreams().contains("mic"), "a preview has no microphone stream")

        // An update to anywhere but the project's release is refused by the real agent, over the real connection.
        let reports = Box()
        agent.onUpdate = { reports.add($0) }
        agent.update(LabAgentRelease(version: "99.0.0", url: "https://example.com/grlab-macos-99.0.0.tar.gz", sha256: String(repeating: "a", count: 64)))
        await waitUntil(10, "the refusal") { reports.all.contains { if case let .failed(why) = $0 { return why.contains("refused") }; return false } }
        // The right address is accepted as far as this agent can go: a loopback run is not an installed service.
        agent.update(LabAgentRelease(version: "99.0.0", url: LabUpdateRules.downloadURL(version: "99.0.0"), sha256: String(repeating: "a", count: 64)))
        await waitUntil(10, "not a service") { reports.all.contains { if case let .failed(why) = $0 { return why.contains("not installed as a service") }; return false } }
        agent.endUpdate(now: true)

        // A session.
        agent.send(.sessionStart(name: "e2e"))

        // Pictures and sound decode and carry host times near now.
        await waitUntil(20, "screen pictures") { sink.read { ($0.pictures[.screen]?.count ?? 0) >= 3 } }
        await waitUntil(20, "camera pictures") { sink.read { ($0.pictures[.camera]?.count ?? 0) >= 1 } }
        await waitUntil(20, "microphone audio") { sink.read { $0.audio.reduce(0) { $0 + $1.samples.count } >= 9_600 } }
        // The Mac's own sound is its own stream, in stereo: the selftest tone is on the left only.
        await waitUntil(20, "the Mac's sound") { sink.read { $0.sound.reduce(0) { $0 + $1.samples.count } >= 19_200 } }
        sink.read { s in
            let all = s.sound.dropFirst(2).flatMap(\.samples)
            let left = stride(from: 0, to: all.count, by: 2).map { abs(all[$0]) }.max() ?? 0
            let right = stride(from: 1, to: all.count, by: 2).map { abs(all[$0]) }.max() ?? 0
            XCTAssertGreaterThan(left, 0.15)
            XCTAssertLessThan(right, 0.1)
        }
        await waitUntil(20, "a click from the tester") { sink.read { !$0.inputs.isEmpty } }
        // The pointer: the helper's moves come through the agent as `.move` events with the click's button on the click.
        await waitUntil(20, "pointer moves from the tester") { sink.read { $0.inputs.contains { if case .move = $0.kind { return true }; return false } } }
        sink.read { s in
            let moves = s.inputs.compactMap { e -> (Double, Double)? in if case let .move(x, y) = e.kind { return (x, y) } else { return nil } }
            XCTAssertTrue(moves.contains { abs($0.0 - 0.45) < 0.001 && abs($0.1 - 0.6) < 0.001 }, "the moves keep their place: \(moves)")
            XCTAssertTrue(s.inputs.contains { if case .click = $0.kind { return $0.button == "left" }; return false }, "the click says which button")
            // And on into the recorder's pointer store, as `LabRecorder.input` does it (sampler, then the sidecar).
            var sampler = LabPointerSampler()
            let base = s.inputs.first?.hostTime ?? 0
            for e in s.inputs {
                let ms = Int(((e.hostTime - base) * 1000).rounded())
                switch e.kind {
                case let .move(x, y): sampler.move(atMs: ms, x: x, y: y)
                case let .click(x, y): sampler.click(atMs: ms, x: x, y: y, button: e.button)
                case .key: break
                }
            }
            let take = LabTakeFiles.takeURL(name: "Take 1", in: dir)
            LabPointerStore.append(sampler.takePending(), device: "Loop", for: take)
            let stored = LabPointerStore.finish(nil, device: "Loop", for: take)
            XCTAssertEqual(stored.t.count, moves.count, "every move the helper sent is in the pointer file (they are 150 ms apart)")
            XCTAssertEqual(stored.clicks.first?.button, "left")
            XCTAssertEqual(LabPointerStore.load(device: "Loop", for: take), stored)
        }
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

        // Experimental gaze calibration: two dots, shown by the helper (selftest), answered on the agent clock and converted to host time.
        agent.send(.gazeCalibrate(id: "g1", points: [UnitPoint(x: 0.1, y: 0.1), UnitPoint(x: 0.9, y: 0.9)], dwellMs: 500))
        await waitUntil(20, "the gaze calibration answer") { sink.read { $0.signals.contains { if case .gazeCalibrated = $0 { return true }; return false } } }
        sink.read { s in
            guard case let .gazeCalibrated(id, dots, completed)? = s.signals.first(where: { if case .gazeCalibrated = $0 { return true }; return false }) else { return XCTFail() }
            XCTAssertEqual(id, "g1"); XCTAssertTrue(completed)
            XCTAssertEqual(dots.map(\.x), [0.1, 0.9])
            // At least the dwell asked for. A loaded Mac's timer ends it late, so the upper bound only catches nonsense.
            XCTAssertGreaterThan(dots[0].endHost - dots[0].startHost, 0.4)
            XCTAssertLessThan(dots[0].endHost - dots[0].startHost, 5)
            XCTAssertEqual(dots[0].startHost, LabTakeClock.hostNow(), accuracy: 30, "on the host clock")
        }

        // Talk-back: one silent-ish block through the real Opus encoder.
        await waitUntil(10, "the talk stream to open") { agent.readyStreams().contains("talk") }
        agent.send(.talk(on: true))
        let encoder = LabOpusTalkEncoder()
        XCTAssertTrue(encoder.isAvailable)
        var packets: [Data] = []
        for i in 0..<5 { packets += encoder.encode([Float](repeating: 0, count: 960), hostStart: Double(i) * 0.02) }
        XCTAssertFalse(packets.isEmpty)
        try await Task.sleep(nanoseconds: 300_000_000)
        for p in packets { agent.send(.talkAudio(p)); try await Task.sleep(nanoseconds: 20_000_000) }
        await waitUntil(20, "every talk packet at the speaker") { self.speakerPlays(helperTail) >= packets.count }
        await waitUntil(20, "the click to be injected") { self.injected(helperTail).contains { $0.contains("720.0, 225.0") } }
        await waitUntil(20, "the arrow on the overlay") { helperTail.all.contains("\"arrow\"") }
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

        XCTAssertTrue(names.contains("gaze.dot"), "the calibration dots should reach the helper's overlay: \(names)")

        XCTAssertEqual(events.filter { $0["event"] as? String == "speaker.play" }.count, packets.count, "every talk packet reaches the speaker")
        XCTAssertFalse(sink.read { $0.signals.contains { if case .source("speaker", false, _) = $0 { return true }; return false } }, "letting go of Talk is not a problem to report")
        let played = events.first { $0["event"] as? String == "speaker.play" }
        XCTAssertNotNil(played, "the speaker should be given a talk packet: \(names)")
        if let n = played?["decodedSamples"] as? Int { XCTAssertTrue([840, 960].contains(n), "decoded \(n) samples") }
    }

    // MARK: A real take, through the Record button's own path

    /// Peak of an audio file's samples, and its length.
    private func audio(_ url: URL) throws -> (peak: Float, seconds: Double) {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        var peak: Float = 0
        for c in 0..<Int(format.channelCount) { for i in 0..<Int(buffer.frameLength) { peak = max(peak, abs(buffer.floatChannelData![c][i])) } }
        return (peak, Double(file.length) / format.sampleRate)
    }

    private func video(_ url: URL) async throws -> (first: Double, end: Double, frames: Int) {
        let asset = AVURLAsset(url: url)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let track = try XCTUnwrap(tracks.first, url.lastPathComponent)
        let range = try await track.load(.timeRange)
        let first = await LabVideoStart.firstPicture(of: track, in: asset)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var frames = 0
        while let sample = output.copyNextSampleBuffer() { if CMSampleBufferGetImageBuffer(sample) != nil { frames += 1 } }
        XCTAssertEqual(reader.status, .completed, "\(url.lastPathComponent) decodes to the end")
        return (first.seconds, range.end.seconds, frames)
    }

    /// This Mac (R54): the launcher against the real `grlab run --this-mac` and the selftest helper. The helper is started
    /// here as a child (Lab opens it through NSWorkspace), with the arguments the launcher gave.
    @MainActor
    func testThisMacRunsFromTheLauncher() async throws {
        let agentBin = try binary(env: "GRLAB_BIN", relative: ["Agent/target/debug/grlab"])
        let helperBin = try binary(env: "LABHELPER_BIN", relative: [
            "../.build/LabHelperDerivedData/Build/Products/Debug/GreenroomLabHelper.app/Contents/MacOS/GreenroomLabHelper",
            "Agent/helper/.build/Build/Products/Debug/GreenroomLabHelper.app/Contents/MacOS/GreenroomLabHelper",
        ])
        let (help, helpOut) = try run(agentBin, ["run", "--help"])
        let text = String(decoding: helpOut.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        help.waitUntilExit()
        guard text.contains("--this-mac") else { throw XCTSkip("\(agentBin.path) has no `run --this-mac` yet: skipping") }

        dir = URL(fileURLWithPath: "/private/tmp/labe2e-\(UUID().uuidString.prefix(6))")
        let identityDir = dir.appendingPathComponent("host")
        try FileManager.default.createDirectory(at: identityDir, withIntermediateDirectories: true)
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "labe2e-\(UUID().uuidString)"))
        let identity = try LabHostIdentity.load(directory: identityDir, secrets: .memory(), defaults: defaults)

        let mac = LabThisMacHost(programs: .init(agent: agentBin, helper: helperBin), directory: dir.appendingPathComponent("this-mac"),
                                 identity: { identity }, launchHelper: { app, arguments in
            let (process, out) = try self.run(app, ["--selftest"] + arguments)
            _ = Tail(out)
            return LabHelperHandle(isRunning: { process.isRunning }, stop: { process.terminate() })
        })
        let devices = LabDeviceStore(directory: dir.appendingPathComponent("support"))
        let hub = LabDeviceHub(store: devices, trust: LabTrustStore(keychain: LabMemoryKeychain()), network: false,
                               identity: { identity }, thisMac: mac)
        let fleet = LabControlRoomModel(hub: hub, store: LabSessionStore(root: dir.appendingPathComponent("sessions")),
                                        talkMic: HummingMic(), freeBytes: { 100_000_000_000 })
        fleet.open()
        defer { fleet.close(); mac.stop() }
        let tile = try XCTUnwrap(fleet.tile(LabThisMac.id))
        fleet.startThisMac()
        await waitUntil(30, "This Mac's link") { tile.isConnected }
        await waitUntil(15, "its capability") { hub.capabilities(for: tile.id).names.contains(LabThisMac.capability) }
        fleet.setGridVisible(true)
        await waitUntil(30, "a preview picture") { tile.hasScreen }

        // What the real agent does not advertise, Lab never sends: the client answers for it. (The agent's own `this_mac`
        // refusal of a host that sends one anyway is tested with the agent.)
        let channel = try XCTUnwrap(hub.connection(for: tile.id) as? LabCommanding)
        let refused = await channel.run(.lock, progress: nil)
        XCTAssertEqual(refused.code, "unsupported")
        XCTAssertFalse(hub.capabilities(for: tile.id).has(.powerLock), "and does not advertise it")
        XCTAssertEqual(devices.load(), [], "nothing about it is saved")

        fleet.stopThisMac()
        fleet.setGridVisible(false)
        await waitUntil(20, "off") { mac.state == .off }
    }

    @MainActor
    func testARecordedTakeIsWholeOnDisk() async throws {
        let agentBin = try binary(env: "GRLAB_BIN", relative: ["Agent/target/debug/grlab"])
        let helperBin = try binary(env: "LABHELPER_BIN", relative: [
            "../.build/LabHelperDerivedData/Build/Products/Debug/GreenroomLabHelper.app/Contents/MacOS/GreenroomLabHelper",
            "Agent/helper/.build/Build/Products/Debug/GreenroomLabHelper.app/Contents/MacOS/GreenroomLabHelper",
        ])
        let lab = try await pairedLab(agentBin: agentBin, helperBin: helperBin)
        let id = lab.paired.agent.deviceID
        let devices = LabDeviceStore(directory: dir.appendingPathComponent("support"))
        devices.save([LabPairedDevice(id: id, name: "Loop Mac", pairedAt: 0)])
        let host = lab.host
        let hub = LabDeviceHub(store: devices, trust: lab.trust, network: false, identity: { host })
        let store = LabSessionStore(root: dir.appendingPathComponent("sessions"))
        let fleet = LabControlRoomModel(hub: hub, store: store, talkMic: HummingMic(), freeBytes: { 100_000_000_000 })
        fleet.open()
        defer { fleet.close() }
        hub.locate(id, at: lab.endpoint)
        let tile = try XCTUnwrap(fleet.tiles.first)
        await waitUntil(15, "the link") { tile.isConnected }

        // The Machines grid is up: a small preview runs, as when a person presses Record.
        fleet.setGridVisible(true)
        await waitUntil(20, "a preview picture") { tile.hasScreen }

        fleet.startTimeout = 60          // the 6 s gate is LabStartGate's own test; here every picture must be in the take
        fleet.record([id])
        XCTAssertEqual(fleet.state, .starting, "a preview is not enough to start from")
        await waitUntil(60, "the take to begin") { fleet.state == .recording }
        let began = LabTakeClock.hostNow()          // at or just after the take's t = 0
        XCTAssertNil(fleet.notice, "nothing was late")
        let folder = try XCTUnwrap(fleet.folder)

        await waitUntil(5, "a first note") { fleet.noteStart() != nil }
        fleet.submitNote("Looks for the button", startedAt: fleet.noteStart(), device: id)
        fleet.beginTalk(to: id)
        try await Task.sleep(nanoseconds: 1_200_000_000)
        fleet.endTalk()
        let now = LabTakeClock.hostNow()
        fleet.mediaSink.labInput(LabInputEvent(kind: .click(x: 0.3, y: 0.4), hostTime: now, button: "left"), device: id)
        fleet.mediaSink.labInput(LabInputEvent(kind: .key("a"), hostTime: now + 0.01), device: id)
        fleet.mediaSink.labInput(LabInputEvent(kind: .move(x: 0.35, y: 0.4), hostTime: now + 0.15), device: id)
        try await Task.sleep(nanoseconds: 1_800_000_000)
        let waited = LabTakeClock.hostNow() - began
        fleet.stopWithoutAsking()
        await waitUntil(60, "the take to be saved") { fleet.state == .idle }

        let take = LabTakeFiles.takeURL(name: "Take 1", in: folder)
        let name = tile.folderName
        // The take's length is when its own log says it stopped, on its own clock: the sleeps above may wake late.
        let stopped = try XCTUnwrap(LabEventStore.load(for: take).first { $0.kind == .recordingStop })
        let length = Double(stopped.t) / 1000
        XCTAssertGreaterThanOrEqual(length, waited - 0.01, "the take ran for all the time waited")
        XCTAssertEqual(length, waited, accuracy: 5)
        XCTAssertGreaterThanOrEqual(length, 3)
        let layers = LabTakeFiles.layersFolder(device: name, for: take)
        for file in [LayerStore.screenName, LayerStore.cameraAlphaName] {
            let v = try await video(layers.appendingPathComponent(file))
            XCTAssertLessThan(v.first, 0.3, "\(file) begins with the take, not \(v.first) s into it")
            XCTAssertEqual(v.end, length, accuracy: 0.6, file)
            XCTAssertGreaterThan(v.frames, Int(length * 15), file)
        }

        let voices = LabTakeFiles.voicesFolder(for: take)
        for file in [LabTakeFiles.micVoiceFile(device: name), LabTakeFiles.soundVoiceFile(device: name), LabTakeFiles.controlRoomVoiceFile] {
            let a = try audio(voices.appendingPathComponent(file))
            XCTAssertGreaterThan(a.peak, 0.1, "\(file) has sound in it")
            XCTAssertEqual(a.seconds, length, accuracy: 0.6, file)
        }
        let listData = try Data(contentsOf: voices.appendingPathComponent(VoiceStore.listName))
        let list = try XCTUnwrap(String(data: listData, encoding: .utf8))
        for file in [LabTakeFiles.micVoiceFile(device: name), LabTakeFiles.soundVoiceFile(device: name), LabTakeFiles.controlRoomVoiceFile] {
            XCTAssertTrue(list.contains(file), "voices.json lists \(file): \(list)")
        }

        let document = try XCTUnwrap(LayerStore.readFinal(in: layers))
        XCTAssertEqual(document.tracks.screen?.status, "ok")
        XCTAssertEqual(document.tracks.camera?.status, "ok")
        XCTAssertFalse(document.events.isEmpty)
        XCTAssertEqual(document.events.map(\.t), document.events.map(\.t).sorted())
        XCTAssertTrue(document.events.allSatisfy { $0.t >= 0 && $0.t <= length + 0.6 })

        let events = LabEventStore.load(for: take)
        XCTAssertTrue(events.contains { $0.kind == .testerSpeech } || events.count >= 3, "\(events.map(\.kind))")
        XCTAssertEqual(events.map(\.t), events.map(\.t).sorted())
        XCTAssertTrue(events.allSatisfy { $0.t >= 0 && $0.t <= Int((length + 0.6) * 1000) }, "\(events.map(\.t))")

        let pointer = try XCTUnwrap(LabPointerStore.load(device: name, for: take))
        XCTAssertFalse(pointer.isEmpty)
        XCTAssertEqual(pointer.t, pointer.t.sorted())
        XCTAssertTrue(pointer.t.allSatisfy { $0 >= 0 && $0 <= Int((length + 0.6) * 1000) })
        let inputs = try JSONDecoder().decode(RecordingEvents.self, from: Data(contentsOf: LabTakeFiles.eventsURL(device: name, for: take)))
        XCTAssertTrue(inputs.clicks.contains { abs($0.x - 0.3) < 0.001 })
        XCTAssertTrue(inputs.keys.contains { $0.text == "a" })
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("take-in-progress.json").path))

        // And the player can put it together, with and without the camera.
        let contents = LabTakeLoader.load(takeName: "Take 1", in: folder, deviceFolders: [name])
        let track = try XCTUnwrap(contents.devices.first)
        for showCamera in [true, false] {
            let built = await LabPlayerComposition.build(device: track, control: contents.controlRoomVoice, showCamera: showCamera)
            let b = try XCTUnwrap(built)
            XCTAssertLessThan(b.screenStart, 0.3)
            XCTAssertEqual(b.composition.tracks(withMediaType: .video).count, showCamera ? 2 : 1)
            XCTAssertEqual(b.composition.tracks(withMediaType: .audio).count, 3)
            XCTAssertNotNil(b.video)
        }
    }
}

/// One page with one button, served to this Mac only.
private final class LabTestSite: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "lab.test.site")
    private let lock = NSLock()
    private var ready: UInt16?
    var port: UInt16? { lock.lock(); defer { lock.unlock() }; return ready }

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
        let page = "<!doctype html><title>Shop</title><body style=margin:0><h1 style=position:absolute;top:100px>Things</h1>"
            + "<button style=width:200px;height:80px onclick=\"this.textContent='Bought'\">Buy</button></body>"
        let answer = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(page.utf8.count)\r\nConnection: close\r\n\r\n\(page)"
        let queue = queue
        listener.newConnectionHandler = { c in
            c.start(queue: queue)
            c.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { _, _, _, _ in
                c.send(content: Data(answer.utf8), isComplete: true, completion: .contentProcessed { _ in c.cancel() })
            }
        }
        listener.stateUpdateHandler = { [weak self] state in
            guard case .ready = state, let self else { return }
            self.lock.lock(); self.ready = self.listener.port?.rawValue; self.lock.unlock()
        }
        listener.start(queue: queue)
    }

    func stop() { listener.cancel() }
}

/// Between the helper and the agent's helper socket: passes every frame on, and in `web.launched` puts the port of the
/// test's own Chrome (PROTOCOL.md 6.23, helper IPC; framing as `HelperFraming`).
private final class LabHelperRelay: @unchecked Sendable {
    let path: String
    private let server: Int32
    private let lock = NSLock()
    private var sockets: [Int32] = []

    init(listen path: String, to target: String, chromePort: Int) throws {
        self.path = path
        server = socket(AF_UNIX, SOCK_STREAM, 0)
        unlink(path)
        guard Self.with(path, { bind(server, $0, $1) }) == 0, Darwin.listen(server, 4) == 0 else { throw POSIXError(.EADDRINUSE) }
        sockets = [server]
        let server = server
        Thread.detachNewThread { [weak self] in
            while true {
                let helper = accept(server, nil, nil)
                guard helper >= 0, let self else { return }
                let agent = socket(AF_UNIX, SOCK_STREAM, 0)
                guard Self.with(target, { Darwin.connect(agent, $0, $1) }) == 0 else { close(helper); close(agent); continue }
                var on: Int32 = 1
                for fd in [helper, agent] { setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size)) }
                self.lock.lock(); self.sockets += [helper, agent]; self.lock.unlock()
                Thread.detachNewThread { Self.copy(from: agent, to: helper) }
                Thread.detachNewThread { Self.frames(from: helper, to: agent, chromePort: chromePort) }
            }
        }
    }

    /// Shutting a socket down ends the thread reading it.
    func stop() {
        lock.lock(); defer { lock.unlock() }
        for fd in sockets { shutdown(fd, SHUT_RDWR); close(fd) }
        sockets = []
        unlink(path)
    }

    private static func with(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8.prefix($0.count - 1)) }
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    private static func read(_ fd: Int32, _ count: Int) -> Data? {
        var data = Data(count: count), have = 0
        while have < count {
            let n = data.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress! + have, count - have) }
            if n <= 0 { return nil }
            have += n
        }
        return data
    }

    private static func write(_ fd: Int32, _ data: Data) -> Bool {
        var sent = 0
        while sent < data.count {
            let n = data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress! + sent, data.count - sent) }
            if n <= 0 { return false }
            sent += n
        }
        return true
    }

    private static func copy(from: Int32, to: Int32) {
        var buffer = [UInt8](repeating: 0, count: 65_536)
        while true {
            let n = Darwin.read(from, &buffer, buffer.count)
            if n <= 0 || !write(to, Data(buffer[0..<n])) { return }
        }
    }

    private static func frames(from: Int32, to: Int32, chromePort: Int) {
        while let head = read(from, 4) {
            let length = head.reduce(0) { $0 << 8 | Int($1) }
            guard length > 0, length <= 8 * 1024 * 1024, var body = read(from, length) else { return }
            if body.first == 1, var o = (try? JSONSerialization.jsonObject(with: body.dropFirst())) as? [String: Any],
               o["type"] as? String == "web.launched" {
                o["port"] = chromePort
                if let text = try? JSONSerialization.data(withJSONObject: o) { body = Data([1]) + text }
            }
            let n = UInt32(body.count)
            let prefix = Data([24, 16, 8, 0].map { UInt8(truncatingIfNeeded: n >> $0) })
            if !write(to, prefix + body) { return }
        }
    }
}
