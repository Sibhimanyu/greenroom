//
//  LabConnectTimeoutTests.swift
//
//  A device that is listed but never answers the connection (the tile stuck on "Found on the network. Connecting…" with no
//  socket): the channel gives up by itself, and the agent tries again. The silent end is a plain TCP listener on this Mac
//  that accepts and says nothing, so the TLS handshake never finishes.
//
import Network
import XCTest

private final class SilentListener: @unchecked Sendable {
    private let lock = NSLock()
    private var accepted: [NWConnection] = []
    private let listener: NWListener
    var count: Int { lock.lock(); defer { lock.unlock() }; return accepted.count }

    init() throws { listener = try NWListener(using: .tcp) }

    func start() async throws -> NWEndpoint {
        let queue = DispatchQueue(label: "lab.test.silent")
        listener.newConnectionHandler = { [weak self] c in
            guard let self else { return }
            self.lock.lock(); self.accepted.append(c); self.lock.unlock()
            c.start(queue: queue)
        }
        listener.start(queue: queue)
        for _ in 0..<100 {
            if let port = listener.port, port.rawValue != 0 { return .hostPort(host: "127.0.0.1", port: port) }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        throw XCTSkip("no local listener")
    }

    func stop() { listener.cancel(); lock.lock(); accepted.forEach { $0.cancel() }; lock.unlock() }
}

private final class Sink: LabMediaSink, @unchecked Sendable {
    func labPicture(_ picture: LabPicture, track: LabVideoTrack, device: String) {}
    func labAudio(_ block: LabAudioBlock, device: String) {}
    func labInput(_ event: LabInputEvent, device: String) {}
    func labSignal(_ signal: LabDeviceSignal, device: String) {}
}

final class LabConnectTimeoutTests: XCTestCase {
    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("lab-timeout-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir); super.tearDown() }

    private func identity() throws -> LabHostIdentity {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "lab-timeout-\(UUID().uuidString)"))
        return try LabHostIdentity.load(directory: dir, secrets: .memory(), defaults: defaults)
    }

    func testChannelToASilentEndpointFailsByItself() async throws {
        let server = try SilentListener()
        let endpoint = try await server.start()
        defer { server.stop() }
        let failed = expectation(description: "the channel gives up")
        let channel = LabTLSChannel(endpoint: endpoint, identity: try identity().identity, pin: .fingerprint(String(repeating: "a", count: 64)),
                                    queue: DispatchQueue(label: "lab.test.channel"), connectTimeout: 0.5)
        channel.onClose = { why in
            XCTAssertEqual(why, .network("timeout"))
            failed.fulfill()
        }
        channel.start()
        await fulfillment(of: [failed], timeout: 5)
    }

    func testAgentTriesAgainAfterTheTimeout() async throws {
        let server = try SilentListener()
        let endpoint = try await server.start()
        defer { server.stop() }
        let host = try identity()
        let trust = LabTrustStore(keychain: LabMemoryKeychain())
        let deviceID = "913276a17af9ae91"
        XCTAssertTrue(trust.save(LabTrustedAgent(deviceID: deviceID, name: "Lab Mac", fingerprint: String(repeating: "a", count: 64), pairedAt: 0)))
        var env = LabAgentEnvironment(identity: { host }, trust: trust, hostName: { "Control room" })
        env.connectTimeout = 0.5
        let agent = LabRealAgent(deviceID: deviceID, name: "Lab Mac", env: env)
        let sink = Sink()
        agent.setEndpoint(endpoint)
        agent.connect(sink: sink)
        defer { agent.disconnect() }
        let end = Date().addingTimeInterval(10)
        while server.count < 3, Date() < end { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertGreaterThanOrEqual(server.count, 3, "each attempt that times out is followed by another")
        XCTAssertFalse(agent.status().linked)
    }

    func testStaleAttemptAndBackoffCap() {
        XCTAssertFalse(LabReconnectRules.isStale(age: 0.5))
        XCTAssertTrue(LabReconnectRules.isStale(age: 3))
        XCTAssertLessThanOrEqual(LabReconnectRules.delay(attempt: 50), 5)
    }
}
