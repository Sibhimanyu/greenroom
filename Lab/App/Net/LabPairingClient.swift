//
//  LabPairingClient.swift
//
//  The host's side of pairing (PROTOCOL.md section 5; the Rust reference is Lab/Agent/src/client.rs `pair`):
//
//      open{pair} -> pair.spake (SPAKE2 message + our fingerprint) <- pair.spake (agent's, its fingerprint, id, name)
//      -> pair.confirm (HMAC) <- pair.confirm -> pair.done <- pair.paired
//
//  The SPAKE2 maths and the MACs are the agent's own Rust code, linked as `liblabpairing.a` and called through
//  `LabPairingSession` (Lab/Agent/pairing-ffi/swift/LabPairingFFI.swift): CryptoKit cannot do Ed25519 point arithmetic.
//  The TLS handshake accepts any certificate (`Pin.acceptAny`) and the exchange then vouches for the one it saw: the agent's
//  claimed fingerprint must equal the observed one, and both MACs cover both fingerprints, so a man in the middle who
//  presents different certificates on each leg cannot make either verify.
//
import Foundation
import Network

final class LabPairingClient {
    struct Paired: Equatable {
        var agent: LabTrustedAgent
    }

    private let endpoint: NWEndpoint
    private let interface: LabChannelInterface
    private let host: LabHostIdentity
    private let hostName: String
    private let code: String
    private let queue = DispatchQueue(label: "greenroom.lab.pairing")
    private var channel: LabTLSChannel?
    private var session: LabPairingSession?
    private var continuation: CheckedContinuation<Result<Paired, LabPairFailure>, Never>?
    private var timeout: DispatchWorkItem?
    private var agentSpake: Data?
    private var agentID = "", agentName = "", agentFingerprint = ""
    private var step = 0

    /// Seconds for the whole exchange (the agent allows 10 per step).
    static let overall: TimeInterval = 30

    init(endpoint: NWEndpoint, interface: LabChannelInterface, host: LabHostIdentity, hostName: String = LabHostIdentity.hostName, code: String) {
        self.endpoint = endpoint; self.interface = interface; self.host = host; self.hostName = hostName; self.code = code
    }

    func run() async -> Result<Paired, LabPairFailure> {
        await withCheckedContinuation { (c: CheckedContinuation<Result<Paired, LabPairFailure>, Never>) in
            queue.async { [self] in
                continuation = c
                guard let session = LabPairingSession(role: .host, code: LabPairingRules.sanitized(code)) else {
                    finish(.failure(.internalError("the code must be six digits"))); return
                }
                self.session = session
                let ch = LabTLSChannel(endpoint: endpoint, interface: interface, identity: host.identity, pin: .acceptAny, queue: queue)
                channel = ch
                ch.onReady = { [weak self] in self?.ready() }
                ch.onFrame = { [weak self] frame in self?.received(frame) }
                ch.onClose = { [weak self] why in self?.closed(why) }
                let t = DispatchWorkItem { [weak self] in self?.finish(.failure(.timedOut)) }
                timeout = t
                queue.asyncAfter(deadline: .now() + Self.overall, execute: t)
                ch.start()
            }
        }
    }

    private func ready() {
        guard let channel, let session else { return }
        channel.send(text: LabWire.open(stream: "pair", hostID: host.hostID, hostName: hostName))
        channel.send(text: LabWire.pairSpake(session.message, fingerprint: host.fingerprint))
        step = 1
    }

    private func received(_ frame: HelperFrame) {
        guard case .text(let text) = frame, let message = LabAgentMessage.parse(text), let channel, let session else { return }
        switch (step, message) {
        case (_, .pairFailed(let reason, let left)):
            finish(.failure(.refused(reason: reason, triesLeft: left)))
        case (1, .pairSpake(let spake, let claimed, let id, let name)):
            guard let seen = channel.observedFingerprint, LabFingerprint.equal(claimed, seen) else { finish(.failure(.notTrusted)); return }
            agentSpake = spake; agentID = id; agentName = name; agentFingerprint = seen.lowercased()
            do {
                try session.finish(agentMessage: spake, hostFingerprint: host.fingerprint, agentFingerprint: agentFingerprint)
                channel.send(text: LabWire.pairConfirm(mac: try session.mac()))
                step = 2
            } catch { finish(.failure(.internalError("\(error)"))) }
        case (2, .pairConfirm(let mac)):
            guard session.verifyPeerMAC(mac) else { finish(.failure(.notTrusted)); return }
            channel.send(text: LabWire.pairDone)
            step = 3
        case (3, .pairPaired(let id)):
            let deviceID = id.isEmpty ? agentID : id
            finish(.success(Paired(agent: LabTrustedAgent(deviceID: deviceID, name: agentName.isEmpty ? "Lab device" : agentName,
                                                          fingerprint: agentFingerprint, pairedAt: Date().timeIntervalSince1970))))
        default: break
        }
    }

    private func closed(_ why: LabTLSChannel.Failure) {
        // A close before the answer: the agent dropped us (a half-finished try counts as wrong there), or never answered.
        switch why {
        case .network: finish(.failure(step == 0 ? .unreachable : .dropped))
        default: finish(.failure(.dropped))
        }
    }

    private func finish(_ result: Result<Paired, LabPairFailure>) {
        guard let c = continuation else { return }
        continuation = nil
        timeout?.cancel()
        channel?.close()
        channel = nil
        session = nil
        c.resume(returning: result)
    }
}
