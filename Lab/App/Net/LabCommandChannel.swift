//
//  LabCommandChannel.swift
//
//  Matches `command` with its `command.result` by request id (PROTOCOL.md 6.14): progress of the test runs, the timeout,
//  and what happens when the link drops. Confined to one serial queue (the agent's). Knows nothing of the network: it is
//  given a `send` closure. Foundation only; tested in Lab/Tests/LabMachineControlsTests.swift.
//
import Foundation

/// A device that takes commands (`LabRealAgent`; tests put a stand-in behind it).
protocol LabCommanding: AnyObject {
    /// `progress` is called for `test.prepare` and `test.finish`, in order, before the result.
    func run(_ command: LabCommand, progress: (@Sendable (LabTestProgress) -> Void)?) async -> LabCommandResult
}

final class LabCommandChannel {
    private struct Pending {
        var name: String
        var timeout: TimeInterval
        var progress: ((LabTestProgress) -> Void)?
        var done: (LabCommandResult) -> Void
        var expiry: DispatchWorkItem
    }

    private let queue: DispatchQueue
    private var pending: [String: Pending] = [:]
    private var counter = 0

    init(queue: DispatchQueue) { self.queue = queue }

    var waiting: Int { pending.count }

    /// `done` is called exactly once. `send` puts the text on the wire.
    func run(_ command: LabCommand, timeout: TimeInterval? = nil, send: (String) -> Void,
             progress: ((LabTestProgress) -> Void)? = nil, done: @escaping (LabCommandResult) -> Void) {
        counter += 1
        // Unique across reconnects and relaunches, so a late result can never answer a newer request.
        let id = "r\(counter)-\(UUID().uuidString.prefix(8))"
        let wait = timeout ?? command.timeout
        pending[id] = Pending(name: command.name, timeout: wait, progress: progress, done: done, expiry: expiry(id, after: wait))
        send(LabWire.host(.command(command.request(id: id))))
    }

    func result(_ outcome: LabCommandResult) {
        guard let p = pending.removeValue(forKey: outcome.requestID) else { return }
        p.expiry.cancel()
        p.done(outcome)
    }

    func progress(_ step: LabTestProgress) {
        guard var p = pending[step.requestID] else { return }
        p.expiry.cancel()
        p.expiry = expiry(step.requestID, after: p.timeout)
        pending[step.requestID] = p
        p.progress?(step)
    }

    /// The link is gone: nothing that was asked will be answered.
    func failAll(_ reason: String) {
        let all = pending
        pending = [:]
        for (id, p) in all {
            p.expiry.cancel()
            p.done(.failure(p.name, code: "disconnected", reason: reason, requestID: id))
        }
    }

    private func expiry(_ id: String, after seconds: TimeInterval) -> DispatchWorkItem {
        let item = DispatchWorkItem { [weak self] in
            guard let self, let p = self.pending.removeValue(forKey: id) else { return }
            p.done(.failure(p.name, code: "timeout", reason: "The device did not answer in time.", requestID: id))
        }
        queue.asyncAfter(deadline: .now() + seconds, execute: item)
        return item
    }
}
