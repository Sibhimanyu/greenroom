//
//  LabFlakyWire.swift
//
//  A local TCP relay between the Swift host and the real agent, for the loopback tests: it can hold back what the
//  device says (so the host finds it silent while everything the host sends still arrives), cut every connection, and
//  refuse new ones. Raw bytes, so TLS passes through.
//
import Foundation
import Network

final class LabFlakyWire: @unchecked Sendable {
    private let queue = DispatchQueue(label: "lab.test.wire")
    private let target: NWEndpoint
    private var listener: NWListener!
    private var connections: [NWConnection] = []
    private var held: [(NWConnection, Data)] = []
    private var holding = false
    private var refusing = false

    private(set) var endpoint: NWEndpoint!

    init(to target: NWEndpoint) async throws {
        self.target = target
        listener = try NWListener(using: .tcp, on: .any)
        listener.newConnectionHandler = { [weak self] host in self?.accept(host) }
        let port: NWEndpoint.Port = try await withCheckedThrowingContinuation { c in
            listener.stateUpdateHandler = { [weak listener] state in
                switch state {
                case .ready: listener?.stateUpdateHandler = nil; c.resume(returning: listener!.port!)
                case .failed(let e): listener?.stateUpdateHandler = nil; c.resume(throwing: e)
                default: break
                }
            }
            listener.start(queue: queue)
        }
        endpoint = .hostPort(host: "127.0.0.1", port: port)
    }

    /// The device goes quiet. What it says is kept and delivered when this is turned off.
    func holdDevice(_ on: Bool) {
        queue.async { [self] in
            holding = on
            guard !on else { return }
            for (to, data) in held { to.send(content: data, completion: .idempotent) }
            held = []
        }
    }

    /// Every connection is cut; with `refuse`, new ones are too until `accept()`.
    func cut(refuse: Bool) {
        queue.async { [self] in
            refusing = refuse
            connections.forEach { $0.cancel() }
            connections = []; held = []
        }
    }

    func acceptAgain() { queue.async { [self] in refusing = false } }

    func stop() { queue.async { [self] in listener.cancel(); connections.forEach { $0.cancel() } } }

    private func accept(_ host: NWConnection) {
        guard !refusing else { host.cancel(); return }
        let device = NWConnection(to: target, using: .tcp)
        connections += [host, device]
        host.start(queue: queue)
        device.start(queue: queue)
        pump(host, to: device, fromDevice: false)
        pump(device, to: host, fromDevice: true)
    }

    private func pump(_ from: NWConnection, to: NWConnection, fromDevice: Bool) {
        from.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, done, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                if fromDevice, self.holding { self.held.append((to, data)) } else { to.send(content: data, completion: .idempotent) }
            }
            if done || error != nil { from.cancel(); to.cancel(); return }
            self.pump(from, to: to, fromDevice: fromDevice)
        }
    }
}
