import XCTest

/// The C ABI from Swift: both roles in one process, and the host role against the agent's real Rust pairing code
/// (the `agent_oracle` program, built from pairing-ffi/examples/agent_oracle.rs by pairing-ffi/build-universal.sh).
final class LabPairingFFITests: XCTestCase {
    private let hostFP = String(repeating: "a", count: 64), agentFP = String(repeating: "b", count: 64)

    func testHostAndAgentRolesConfirmEachOther() throws {
        let host = try XCTUnwrap(LabPairingSession(role: .host, code: "042917"))
        let agent = try XCTUnwrap(LabPairingSession(role: .agent, code: "042917"))
        XCTAssertEqual(host.message.count, 33)
        XCTAssertEqual(host.message.first, 0x41, "side A")
        XCTAssertEqual(agent.message.first, 0x42, "side B")
        try host.finish(agentMessage: agent.message, hostFingerprint: hostFP, agentFingerprint: agentFP)
        try agent.finish(agentMessage: host.message, hostFingerprint: hostFP, agentFingerprint: agentFP)
        let hostMAC = try host.mac(), agentMAC = try agent.mac()
        XCTAssertEqual(hostMAC.count, 64)
        XCTAssertNotEqual(hostMAC, agentMAC)
        XCTAssertTrue(agent.verifyPeerMAC(hostMAC))
        XCTAssertTrue(host.verifyPeerMAC(agentMAC))
        XCTAssertFalse(host.verifyPeerMAC(hostMAC), "a side's own MAC is not the other side's")
    }

    func testWrongCodeAndWrongCertificateAreCaught() throws {
        let host = try XCTUnwrap(LabPairingSession(role: .host, code: "111111"))
        let wrong = try XCTUnwrap(LabPairingSession(role: .agent, code: "111112"))
        try host.finish(agentMessage: wrong.message, hostFingerprint: hostFP, agentFingerprint: agentFP)
        try wrong.finish(agentMessage: host.message, hostFingerprint: hostFP, agentFingerprint: agentFP)
        XCTAssertFalse(wrong.verifyPeerMAC(try host.mac()))
        XCTAssertFalse(host.verifyPeerMAC(try wrong.mac()))

        let h2 = try XCTUnwrap(LabPairingSession(role: .host, code: "222222")), a2 = try XCTUnwrap(LabPairingSession(role: .agent, code: "222222"))
        try h2.finish(agentMessage: a2.message, hostFingerprint: hostFP, agentFingerprint: String(repeating: "c", count: 64))   // saw another certificate
        try a2.finish(agentMessage: h2.message, hostFingerprint: hostFP, agentFingerprint: agentFP)
        XCTAssertFalse(a2.verifyPeerMAC(try h2.mac()))
    }

    func testBadInputIsRefused() throws {
        XCTAssertNil(LabPairingSession(role: .host, code: "12345"))
        XCTAssertNil(LabPairingSession(role: .host, code: "12345x"))
        let h = try XCTUnwrap(LabPairingSession(role: .host, code: "123456"))
        XCTAssertThrowsError(try h.mac()) { XCTAssertEqual($0 as? LabPairingSession.Failure, .outOfOrder) }
        XCTAssertThrowsError(try h.finish(agentMessage: Data([1, 2, 3]), hostFingerprint: "h", agentFingerprint: "a")) {
            XCTAssertEqual($0 as? LabPairingSession.Failure, .badPeerMessage)
        }
        XCTAssertEqual(lab_pairing_abi_version(), 1)
    }

    /// Runs the Rust agent side as a process: spake message in, MAC exchange, like the network flow minus TLS.
    private func runAgent(code agentCode: String, hostCode: String) throws -> (hostAccepted: Bool, hostAcceptsAgent: Bool) {
        guard let path = ProcessInfo.processInfo.environment["LABPAIRING_ORACLE"], FileManager.default.isExecutableFile(atPath: path) else {
            throw XCTSkip("LABPAIRING_ORACLE is not set (helper/build.sh sets it)")
        }
        let host = try XCTUnwrap(LabPairingSession(role: .host, code: hostCode))
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        let stdin = Pipe(), stdout = Pipe()
        p.standardInput = stdin; p.standardOutput = stdout
        try p.run()
        defer { if p.isRunning { p.terminate() } }
        func line() -> String {
            var bytes = Data()
            while let b = try? stdout.fileHandleForReading.read(upToCount: 1), !b.isEmpty { if b == Data([10]) { break }; bytes.append(b) }
            return String(decoding: bytes, as: UTF8.self)
        }
        stdin.fileHandleForWriting.write(Data("\(agentCode) \(hostFP) \(agentFP) \(host.message.base64EncodedString())\n".utf8))
        let agentMessage = try XCTUnwrap(Data(base64Encoded: line()))
        try host.finish(agentMessage: agentMessage, hostFingerprint: hostFP, agentFingerprint: agentFP)
        stdin.fileHandleForWriting.write(Data("\(try host.mac())\n".utf8))
        let reply = line()
        let ok = reply.hasPrefix("OK ")
        return (ok, ok && host.verifyPeerMAC(String(reply.dropFirst(3))))
    }

    func testTheFFIHostPairsWithTheRealRustAgent() throws {
        let r = try runAgent(code: "424242", hostCode: "424242")
        XCTAssertTrue(r.hostAccepted, "the Rust agent accepted the host's MAC")
        XCTAssertTrue(r.hostAcceptsAgent, "and the host accepted the Rust agent's MAC")
    }

    func testTheRealRustAgentRefusesAWrongCode() throws {
        let r = try runAgent(code: "424242", hostCode: "424243")
        XCTAssertFalse(r.hostAccepted)
    }
}
