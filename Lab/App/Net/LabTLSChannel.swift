//
//  LabTLSChannel.swift
//
//  One mutual-TLS 1.3 connection to a grlab, carrying framed messages (PROTOCOL.md sections 2 and 3). Network.framework:
//  `NWConnection` on the normal network (no interface is pinned), our self-signed identity as the client certificate, and
//  the agent's certificate checked by FINGERPRINT in `sec_protocol_options_set_verify_block`, the same way
//  App/WifiCam/WifiCamIdentity's listener and Greenroom's other pinned links do it: no chain, no name, no expiry; the leaf's
//  SHA-256 is the only trust. While pairing the block accepts anything and records the fingerprint it saw, so the SPAKE2
//  exchange can vouch for it.
//
//  Framing is the helper's own (`HelperFraming`, compiled in place): `u32 length | u8 kind | body`, the same on both sockets.
//  All callbacks run on `queue`. Tested end to end by Lab/Tests/LabRealAgentLoopbackTests.swift.
//
import Foundation
import Network
import Security

final class LabTLSChannel {
    enum Pin: Equatable {
        /// The agent's stored fingerprint: anything else fails the handshake.
        case fingerprint(String)
        /// Pairing: accept, remember what was seen.
        case acceptAny
    }

    enum Failure: Error, Equatable {
        /// The certificate was not the pinned one.
        case pinMismatch
        case network(String)
        case framing
        /// The peer closed the connection.
        case closed
    }

    /// From `start()` to `.ready`. A Bonjour service endpoint can sit in `.preparing` for ever while its resolution hangs,
    /// which Network.framework reports neither as failed nor as waiting.
    static let connectTimeout: TimeInterval = 8
    static let serverName = "grlab.greenroomlab.invalid"
    static let maxReceive = 256 * 1024

    let queue: DispatchQueue
    var onReady: (() -> Void)?
    var onFrame: ((HelperFrame) -> Void)?
    /// Called once, on any end of the connection except `close()` from our side.
    var onClose: ((Failure) -> Void)?

    private let connection: NWConnection
    private let seen = Seen()
    private var decoder = HelperFraming.Decoder()
    private var finished = false
    private var started = false
    private let timeout: TimeInterval
    private var deadline: DispatchWorkItem?
    /// Both on `queue`.
    private(set) var isReady = false
    private(set) var startedAt: DispatchTime?

    /// What the verify block saw, readable from any queue.
    private final class Seen {
        private let lock = NSLock()
        private var _fingerprint: String?
        private var _mismatch = false
        var fingerprint: String? { lock.lock(); defer { lock.unlock() }; return _fingerprint }
        var mismatch: Bool { lock.lock(); defer { lock.unlock() }; return _mismatch }
        func set(_ fp: String?, mismatch: Bool) { lock.lock(); _fingerprint = fp; _mismatch = mismatch; lock.unlock() }
    }

    init(endpoint: NWEndpoint, identity: sec_identity_t, pin: Pin, queue: DispatchQueue,
         connectTimeout: TimeInterval = LabTLSChannel.connectTimeout) {
        self.queue = queue
        self.timeout = connectTimeout
        let seen = self.seen
        let tls = NWProtocolTLS.Options()
        let sec = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(sec, .TLSv13)
        sec_protocol_options_set_max_tls_protocol_version(sec, .TLSv13)
        sec_protocol_options_set_local_identity(sec, identity)
        sec_protocol_options_set_tls_server_name(sec, LabTLSChannel.serverName)
        sec_protocol_options_set_verify_block(sec, { metadata, _, complete in
            var der: Data?
            _ = sec_protocol_metadata_access_peer_certificate_chain(metadata) { certificate in
                guard der == nil else { return }     // the first is the leaf
                der = SecCertificateCopyData(sec_certificate_copy_ref(certificate).takeRetainedValue()) as Data
            }
            guard let der else { seen.set(nil, mismatch: false); complete(false); return }
            let fp = LabFingerprint.sha256Hex(der: der)
            switch pin {
            case .acceptAny: seen.set(fp, mismatch: false); complete(true)
            case .fingerprint(let wanted):
                let ok = LabFingerprint.equal(fp, wanted)
                seen.set(fp, mismatch: !ok)
                complete(ok)
            }
        }, queue)
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.connectionTimeout = 10
        // So the system also notices a peer that vanished (Wi-Fi off: no FIN ever arrives).
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 5
        tcp.keepaliveInterval = 2
        tcp.keepaliveCount = 3
        let params = NWParameters(tls: tls, tcp: tcp)
        connection = NWConnection(to: endpoint, using: params)
    }

    /// The agent's certificate fingerprint as the handshake showed it (after `onReady`).
    var observedFingerprint: String? { seen.fingerprint }

    func start() {
        queue.async { [self] in
            guard !started else { return }
            started = true
            startedAt = .now()
            let late = DispatchWorkItem { [weak self] in self?.fail(.network("timeout")) }
            deadline = late
            queue.asyncAfter(deadline: .now() + timeout, execute: late)
            connection.stateUpdateHandler = { [weak self] state in self?.stateChanged(state) }
            connection.start(queue: queue)
        }
    }

    private func stateChanged(_ state: NWConnection.State) {
        switch state {
        case .ready:
            isReady = true
            deadline?.cancel(); deadline = nil
            receive()
            onReady?()
        case .failed(let e): fail(seen.mismatch ? .pinMismatch : .network("\(e)"))
        case .waiting(let e): fail(seen.mismatch ? .pinMismatch : .network("waiting: \(e)"))
        case .cancelled: break
        default: break
        }
    }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: Self.maxReceive) { [weak self] data, _, isComplete, error in
            guard let self, !self.finished else { return }
            if let data, !data.isEmpty {
                do { for frame in try self.decoder.feed(data) { self.onFrame?(frame) } }
                catch { self.fail(.framing); return }
            }
            if let error { self.fail(self.seen.mismatch ? .pinMismatch : .network("\(error)")); return }
            if isComplete { self.fail(.closed); return }
            self.receive()
        }
    }

    func send(text: String) { send(.text(text)) }
    func send(binary: Data) { send(.binary(binary)) }

    func send(_ frame: HelperFrame) {
        connection.send(content: HelperFraming.encode(frame), completion: .contentProcessed { [weak self] error in
            if let error { self?.fail(.network("\(error)")) }
        })
    }

    private func fail(_ why: Failure) {
        guard !finished else { return }
        finished = true
        deadline?.cancel(); deadline = nil
        connection.cancel()
        onClose?(why)
    }

    /// Ends the connection from our side (no `onClose`). Messages already sent are flushed first.
    func close() {
        queue.async { [self] in
            guard !finished else { return }
            finished = true
            deadline?.cancel(); deadline = nil
            onClose = nil; onFrame = nil; onReady = nil
            let c = connection
            c.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in c.cancel() })
            // A connection that never got going would not run the completion.
            queue.asyncAfter(deadline: .now() + 1) { c.cancel() }
        }
    }
}
