//
//  LabLaptopLoopbackTests.swift
//
//  A lab session end to end on this Mac, no network and no GUI (docs/specs/lab-crew.md CR39): the app's model
//  (`LabLaptopSessions`, `LabDeviceHub`, `LabControlRoomModel`) against a real `grlab run --loopback` that has joined a lab
//  served here, with the real session helper in `--selftest` mode. Nothing is paired. The Lab server's two halves are
//  stand-ins that sign as the real one does: one answers the laptop over loopback HTTP, one answers the app in memory.
//
//  Skipped, with a message, when the binaries are not built (see LabRealAgentLoopbackTests).
//
import CryptoKit
import Network
import XCTest

private let sessionID = "ses1"

/// The lab: its key, what the laptop told it, and what it says of the Mac session.
private final class StandInLab: ServiceTransport, @unchecked Sendable {
    private let key = Curve25519.Signing.PrivateKey()
    private let lock = NSLock()
    private var tls = "", bonjour = "", macFingerprint = ""
    private var on = false, role = "host", control = ""
    private(set) var permits = 0
    private var listener: NWListener?

    private func locked<T>(_ work: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return work() }
    var laptopFingerprint: String { locked { tls } }
    var laptopID: String { locked { bonjour } }
    var permitCount: Int { locked { permits } }
    func make(role new: String) { locked { role = new } }

    var publicKey: String { (Data([0x30, 0x2a, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x03, 0x21, 0x00]) + key.publicKey.rawRepresentation).base64EncodedString() }

    private func url64(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    private func sign(_ fields: [String: Any]) -> String {
        let now = Int(Date().timeIntervalSince1970 * 1000)
        var body: [String: Any] = ["laptop": "lp_1", "session": sessionID, "iat": now, "exp": now + 120_000]
        body.merge(fields) { _, new in new }
        let payload = url64(try! JSONSerialization.data(withJSONObject: body))
        return payload + "." + url64(try! key.signature(for: Data("greenroom-lab-permit-v1\n\(payload)".utf8)))
    }

    // MARK: To the laptop, over HTTP

    func listen() throws -> NWListener {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let l = try NWListener(using: parameters)
        l.newConnectionHandler = { [weak self] c in
            c.start(queue: .global())
            self?.read(c, Data())
        }
        l.start(queue: .global())
        listener = l
        return l
    }

    func stop() { listener?.cancel() }

    private func read(_ c: NWConnection, _ had: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, done, error in
            guard let self else { return }
            let all = had + (data ?? Data())
            if let end = all.range(of: Data("\r\n\r\n".utf8)) {
                let head = String(decoding: all[..<end.lowerBound], as: UTF8.self)
                let length = head.lowercased().components(separatedBy: "content-length:").dropFirst().first
                    .flatMap { Int($0.prefix { $0 != "\r" }.trimmingCharacters(in: .whitespaces)) } ?? 0
                let body = all[end.upperBound...]
                if body.count >= length { return self.reply(c, body: Data(body)) }
            }
            if done || error != nil { return c.cancel() }
            self.read(c, all)
        }
    }

    private func reply(_ c: NWConnection, body: Data) {
        let o = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        let session: [String: Any]? = locked {
            if let t = o["tls"] as? String { tls = t }
            if let b = o["bonjour"] as? String { bonjour = b }
            guard on else { return nil }
            let order = sign(["kind": "order", "person": "1", "role": "host", "record": false, "take": 0, "round": 1, "site": ""])
            return ["id": sessionID, "order": order, "record": false, "take": 0, "tester": "", "crew": [["person": "1", "role": role]],
                    "control": control, "talk": "", "signals": []]
        }
        let answer: [String: Any] = ["state": "linked", "time": Int(Date().timeIntervalSince1970 * 1000), "every": 500,
                                     "session": session ?? NSNull()]
        let data = try! JSONSerialization.data(withJSONObject: answer)
        let head = "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: \(data.count)\r\nConnection: close\r\n\r\n"
        c.send(content: Data(head.utf8) + data, completion: .contentProcessed { _ in c.cancel() })
    }

    // MARK: To the app

    private func snapshot() -> [String: Any] {
        var laptop: [String: Any] = ["laptop": "lp_1", "name": "Bench 1", "connected": true, "rec": ["state": "off"], "finishing": ""]
        if control == "1" { laptop["control"] = ["email": "me@example.com", "name": "Asha"] }
        return ["session": sessionID, "place": "lb_1", "lab": "Lab", "name": "Checkout", "started": 0,
                "you": ["email": "me@example.com", "role": role], "host": ["email": "me@example.com", "name": "Asha"],
                "crew": [], "laptops": [laptop]]
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let url = request.url!
        let body = request.httpBody.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] } ?? [:]
        let post = request.httpMethod == "POST"
        let answer: [String: Any] = locked {
            switch url.path {
            case "/api/account/me": return ["signedIn": true, "userId": "u1", "email": "me@example.com", "name": "Asha Rao"]
            case "/api/labs":
                return ["me": ["email": "me@example.com", "name": "Asha"], "offers": [],
                        "labs": [["place": "lb_1", "name": "Lab", "role": "admin", "offered": "", "until": 0, "laptops": []]]]
            case "/api/labs/live/laptops":
                return ["laptops": [["laptop": "lp_1", "name": "Bench 1", "kind": "mac", "online": true, "ready": true, "why": "",
                                     "until": 0, "bonjour": bonjour, "mac": true]]]
            case "/api/labs/live":
                if !post { return ["sessions": []] }
                on = true
                return ["session": sessionID]
            case "/api/labs/live/\(sessionID)", "/api/labs/live/\(sessionID)/changes":
                return ["n": 1, "h": UUID().uuidString, "every": 200, "state": snapshot(), "items": []]
            case "/api/labs/live/\(sessionID)/mac-permit":
                macFingerprint = body["fingerprint"] as? String ?? ""
                permits += 1
                return ["permit": sign(["kind": "mac", "person": "1", "role": role, "fp": macFingerprint]), "expires": 0, "person": "1",
                        "role": role, "laptop": ["laptop": "lp_1", "name": "Bench 1", "fingerprint": tls, "bonjour": bonjour]]
            case "/api/labs/live/\(sessionID)/control": control = body["do"] as? String == "release" ? "" : "1"; return ["ok": true]
            case "/api/labs/live/\(sessionID)/end": on = false; return ["ok": true]
            default: return ["ok": true]
            }
        }
        return (try JSONSerialization.data(withJSONObject: answer), HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
    }
}

final class LabLaptopLoopbackTests: XCTestCase {
    private var processes: [Process] = []
    private var dir: URL!
    private var lab: StandInLab!

    override func tearDown() {
        for p in processes where p.isRunning { p.terminate() }
        processes = []
        lab?.stop()
        if let dir { try? FileManager.default.removeItem(at: dir) }
        super.tearDown()
    }

    private func binary(env: String, relative: [String]) throws -> URL {
        if let p = ProcessInfo.processInfo.environment[env], FileManager.default.isExecutableFile(atPath: p) { return URL(fileURLWithPath: p) }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        for r in relative {
            let u = root.appendingPathComponent(r)
            if FileManager.default.isExecutableFile(atPath: u.path) { return u }
        }
        throw XCTSkip("\(env) not set and the binary is not built (run Lab/scripts/check.sh): skipping the loopback test")
    }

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

    private func run(_ exe: URL, _ args: [String]) throws -> Tail {
        let p = Process()
        p.executableURL = exe
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        try p.run()
        processes.append(p)
        return Tail(out)
    }

    @MainActor
    private func waitUntil(_ what: String, file: StaticString = #filePath, line: UInt = #line, _ cond: () -> Bool) async {
        let end = Date().addingTimeInterval(30)
        while Date() < end { if cond() { return }; try? await Task.sleep(nanoseconds: 50_000_000) }
        XCTFail("timed out waiting for \(what)", file: file, line: line)
    }

    @MainActor
    func testALabSessionConnectsWithoutPairingAndEnds() async throws {
        let agentBin = try binary(env: "GRLAB_BIN", relative: ["Agent/target/debug/grlab"])
        let helperBin = try binary(env: "LABHELPER_BIN", relative: [
            "../.build/LabHelperDerivedData/Build/Products/Debug/GreenroomLabHelper.app/Contents/MacOS/GreenroomLabHelper",
            "Agent/helper/.build/Build/Products/Debug/GreenroomLabHelper.app/Contents/MacOS/GreenroomLabHelper",
        ])
        dir = URL(fileURLWithPath: "/private/tmp/labe2e-\(UUID().uuidString.prefix(6))")
        let state = dir.appendingPathComponent("agent")
        try FileManager.default.createDirectory(at: state, withIntermediateDirectories: true)
        lab = StandInLab()
        let listener = try lab.listen()
        await waitUntil("the stand-in lab to listen") { (listener.port?.rawValue ?? 0) != 0 }
        let joined: [String: Any] = ["v": 1, "laptop": "lp_1", "lab": "Lab", "server": "http://127.0.0.1:\(listener.port!.rawValue)", "permit_key": lab.publicKey]
        try JSONSerialization.data(withJSONObject: joined).write(to: state.appendingPathComponent("lab.json"))

        let agent = try run(agentBin, ["--state-dir", state.path, "run", "--loopback", "--port", "0", "--name", "Bench 1"])
        await waitUntil("the agent to listen") { agent.all.contains("listening on") && agent.all.contains("helper socket") }
        let socket = try XCTUnwrap(agent.all.components(separatedBy: "helper socket ").last?.split(whereSeparator: \.isWhitespace).first)
        let listening = try XCTUnwrap(agent.all.components(separatedBy: "listening on ").dropFirst().first?.split(whereSeparator: { $0.isWhitespace || $0 == "," }).first)
        let port = try XCTUnwrap(listening.split(separator: ":").last.flatMap { UInt16($0) })
        _ = try run(helperBin, ["--selftest", "--socket", String(socket)])
        await waitUntil("the laptop to tell the lab its certificate") { !self.lab.laptopFingerprint.isEmpty && !self.lab.laptopID.isEmpty }

        let defaults = UserDefaults(suiteName: "labe2e-\(UUID().uuidString)")!
        let identity = try LabHostIdentity.load(directory: dir.appendingPathComponent("host"), secrets: .memory(), defaults: defaults)
        let account = LabAccountStore(origin: LabService.developmentOrigin, labOrigin: labTestOrigin, transport: lab,
                                      tokens: LabMemoryTokens(String(repeating: "c", count: 64)), defaults: defaults,
                                      openURL: { _ in }, copy: { _ in }, deviceName: "Test", sleep: { _ in await Task.yield() })
        let trust = LabTrustStore(keychain: LabMemoryKeychain())
        let hub = LabDeviceHub(store: LabDeviceStore(directory: dir.appendingPathComponent("support")), trust: trust, network: false,
                               identity: { identity })
        let sessions = LabLaptopSessions(account: account, hub: hub, available: true, renewEvery: 0.6)
        let fleet = LabControlRoomModel(hub: hub, store: LabSessionStore(root: dir.appendingPathComponent("sessions")),
                                        freeBytes: { 100_000_000_000 })
        fleet.open()
        defer { fleet.close() }

        let id = lab.laptopID
        hub.saw([LabFoundDevice(id: id, name: "Bench 1", endpoint: .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!))])
        await sessions.refresh()
        await sessions.start(id)
        XCTAssertNil(sessions.rows.first?.problem)
        await waitUntil("the tile") { fleet.tiles.contains { $0.id == id } }
        let tile = try XCTUnwrap(fleet.tiles.first { $0.id == id })
        await waitUntil("the link") { tile.isConnected }
        XCTAssertEqual(sessions.rows.first?.phase, .connected)
        await waitUntil("what the laptop offers") { !hub.capabilities(for: id).isEmpty }
        XCTAssertTrue(hub.capabilities(for: id).has(.pointer))
        fleet.setGridVisible(true)
        await waitUntil("a preview picture, on a second connection with the permit") { tile.hasScreen }
        // Past a few renewals the link is still there.
        try await Task.sleep(nanoseconds: 2_000_000_000)
        XCTAssertTrue(tile.isConnected)
        XCTAssertGreaterThan(lab.permitCount, 1)
        XCTAssertNil(trust.fingerprint(for: id), "a lab session pins nothing on this Mac")

        // Control is the server's word.
        fleet.windowOpened(id)
        await waitUntil("the whole session on it") { tile.stream == .full }
        fleet.setControl(true, on: tile)
        await waitUntil("control") { tile.inControl }
        fleet.setControl(false, on: tile)
        await waitUntil("control to go") { !tile.inControl }

        // A changed role closes the link, and it is made again with the new permit.
        lab.make(role: "moderator")
        await waitUntil("the new role") { sessions.snapshot?.you.role == .moderator }
        await waitUntil("the link again") { fleet.tiles.first { $0.id == id }?.isConnected == true }

        await sessions.endSession()
        XCTAssertTrue(hub.lab.isEmpty)
        await waitUntil("the tile to go") { !fleet.tiles.contains { $0.id == id } }
        // The laptop has it in no trust store either.
        XCTAssertFalse((try? String(contentsOf: state.appendingPathComponent("trust.json"), encoding: .utf8))?.contains(identity.fingerprint) ?? false)
    }
}
