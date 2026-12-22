//
//  LabPairRequestClient.swift
//
//  The first half of pairing, before any code is typed (PROTOCOL.md section 5): the host asks the device to show a code on
//  its OWN screen. Two short conversations, each on a new `pair` connection (any certificate accepted, as in `LabPairingClient`):
//
//      request:  open{pair} -> pair.request{host_name, host_fingerprint}   <- pair.waiting{expires_in_s}  or  pair.failed{reason}
//      cancel:   open{pair} -> pair.cancel                                  (the device closes its window and hides the card)
//
//  The code itself is never sent to the host, so there is nothing here to keep or log. After `pair.waiting` the person types the
//  code and `LabPairingClient` runs the SPAKE2 exchange on yet another connection.
//
import Foundation
import Network

final class LabPairRequestClient {
    private let endpoint: NWEndpoint
    private let host: LabHostIdentity
    private let hostName: String
    private let queue = DispatchQueue(label: "greenroom.lab.pairrequest")
    private var channel: LabTLSChannel?
    private var continuation: CheckedContinuation<Result<Int, LabPairFailure>, Never>?
    private var timeout: DispatchWorkItem?

    /// Seconds to wait for the device's answer to a request.
    static let requestTimeout: TimeInterval = 15
    /// A cancel is fire and forget: this long at most.
    static let cancelTimeout: TimeInterval = 3

    init(endpoint: NWEndpoint, host: LabHostIdentity, hostName: String = LabHostIdentity.hostName) {
        self.endpoint = endpoint; self.host = host; self.hostName = hostName
    }

    /// Asks the device to show a code. Success is how many seconds its window stays open.
    func request() async -> Result<Int, LabPairFailure> {
        await withCheckedContinuation { (c: CheckedContinuation<Result<Int, LabPairFailure>, Never>) in
            queue.async { [self] in
                continuation = c
                run(send: LabWire.pairRequest(hostName: hostName, fingerprint: host.fingerprint), within: Self.requestTimeout)
            }
        }
    }

    /// Tells the device to close its window. Never fails loudly: if the device is gone its window closes by itself.
    func cancel() async {
        _ = await withCheckedContinuation { (c: CheckedContinuation<Result<Int, LabPairFailure>, Never>) in
            queue.async { [self] in
                continuation = c
                run(send: LabWire.pairCancel, within: Self.cancelTimeout)
            }
        }
    }

    private func run(send message: String, within seconds: TimeInterval) {
        let ch = LabTLSChannel(endpoint: endpoint, identity: host.identity, pin: .acceptAny, queue: queue)
        channel = ch
        let isRequest = message != LabWire.pairCancel
        ch.onReady = { [weak self] in
            guard let self, let channel = self.channel else { return }
            channel.send(text: LabWire.open(stream: "pair", hostID: self.host.hostID, hostName: self.hostName))
            channel.send(text: message)
        }
        ch.onFrame = { [weak self] frame in
            guard let self, isRequest, case .text(let text) = frame, let reply = LabAgentMessage.parse(text) else { return }
            switch reply {
            case .pairWaiting(let seconds): self.finish(.success(seconds))
            case .pairFailed(let reason, let left): self.finish(.failure(.refused(reason: reason, triesLeft: left)))
            default: break
            }
        }
        ch.onClose = { [weak self] why in
            guard let self else { return }
            if case .network = why { self.finish(.failure(.unreachable)) } else { self.finish(.failure(.dropped)) }
        }
        let t = DispatchWorkItem { [weak self] in self?.finish(.failure(.timedOut)) }
        timeout = t
        queue.asyncAfter(deadline: .now() + seconds, execute: t)
        ch.start()
    }

    private func finish(_ result: Result<Int, LabPairFailure>) {
        guard let c = continuation else { return }
        continuation = nil
        timeout?.cancel()
        channel?.close()
        channel = nil
        c.resume(returning: result)
    }
}
