//
//  NetworkPathWatch.swift
//  Greenroom
//
//  The ONE watcher of the Mac's network (docs/specs/stage-mode.md S18). It owns the only NWPathMonitor in the app, waits a
//  second for the updates to settle (a move from one wifi to another reports several), asks `NetworkChangeRules` what
//  happened and tells the main actor once. Stage's connections (presenter signalling, co-hosts, questions) reconnect on it,
//  and the phone-camera server looks at its address on it. Started by its first user, never stopped (it costs nothing).
//
import Combine
import Foundation
import Network

@MainActor
final class NetworkPathWatch: ObservableObject {
    static let shared = NetworkPathWatch()

    struct Event: Equatable {
        var change: NetworkChangeRules.Change
        /// The Mac's own wifi/LAN address is now a different one.
        var addressChanged: Bool
    }

    /// False while the Mac has no usable network.
    @Published private(set) var isOnline = true
    private(set) var snapshot: NetworkChangeRules.Snapshot?
    /// One value per settled change (never `.none`).
    let events = PassthroughSubject<Event, Never>()

    private let source = Source()
    private var started = false

    func start() {
        guard !started else { return }
        started = true
        source.start { snapshot in
            DispatchQueue.main.async { MainActor.assumeIsolated { NetworkPathWatch.shared.apply(snapshot) } }
        }
    }

    private func apply(_ new: NetworkChangeRules.Snapshot) {
        let old = snapshot
        snapshot = new
        if isOnline != new.online { isOnline = new.online }
        let change = NetworkChangeRules.decide(old: old, new: new)
        guard change != .none else { return }
        let moved = NetworkChangeRules.addressChanged(old: old, new: new)
        WifiCamLog.line("Network: \(change)\(moved ? ", address now \(new.lanAddress ?? "none")" : "")")
        events.send(Event(change: change, addressChanged: moved))
    }

    /// The system side, off the main actor: the monitor and the debounce.
    private final class Source: @unchecked Sendable {
        private let queue = DispatchQueue(label: "greenroom.network.path", qos: .utility)
        private var monitor: NWPathMonitor?
        private var pending: DispatchWorkItem?

        func start(deliver: @escaping @Sendable (NetworkChangeRules.Snapshot) -> Void) {
            let m = NWPathMonitor()
            m.pathUpdateHandler = { [weak self] path in
                guard let self else { return }
                self.pending?.cancel()
                let online = path.status == .satisfied
                let interfaces = Set(path.availableInterfaces.map(\.name))
                let work = DispatchWorkItem {
                    deliver(NetworkChangeRules.Snapshot(online: online, interfaces: interfaces, lanAddress: WifiCamServer.currentLANAddress()))
                }
                self.pending = work
                self.queue.asyncAfter(deadline: .now() + NetworkChangeRules.debounce, execute: work)
            }
            m.start(queue: queue)
            monitor = m
        }
    }
}

/// What one Stage connection (presenter signalling, co-hosts, questions) uses to ride through a network change: its waits and
/// its live stream run through here, and when `NetworkPathWatch` says the network returned or changed, the wait ends early or
/// the stream is cut, so the loop reconnects at once with its backoff forgotten (docs/specs/stage-mode.md S18.2).
@MainActor
final class NetworkKick {
    private var cancelCurrent: (() -> Void)?
    private var pending = false
    private var sub: AnyCancellable?
    private let onLost: () -> Void
    private let onBack: () -> Void

    /// `onLost`: the network went away. `onBack`: it returned or changed (called as the wait or stream is cut).
    init(onLost: @escaping () -> Void = {}, onBack: @escaping () -> Void = {}) {
        self.onLost = onLost
        self.onBack = onBack
    }

    func attach() {
        guard sub == nil else { return }
        let watch = NetworkPathWatch.shared
        watch.start()
        sub = watch.events.sink { [weak self] event in
            guard let self else { return }
            if event.change == .lost { self.onLost() } else if event.change.reconnects { self.kick() }
        }
    }

    func detach() {
        sub = nil
        cancelCurrent?(); cancelCurrent = nil; pending = false
    }

    var isOffline: Bool { !NetworkPathWatch.shared.isOnline }

    private func kick() {
        onBack()
        if let cancelCurrent { cancelCurrent() } else { pending = true }
    }

    /// Waits `seconds`. True when the network woke it early (the caller starts its backoff again).
    func nap(_ seconds: TimeInterval) async -> Bool {
        if pending { pending = false; return true }
        let t = Task { try? await Task.sleep(nanoseconds: UInt64(seconds * 1e9)) }
        cancelCurrent = { t.cancel() }
        await withTaskCancellationHandler { await t.value } onCancel: { t.cancel() }
        cancelCurrent = nil
        return t.isCancelled && !Task.isCancelled
    }

    /// Runs `body` (a stream or a poll) so a network change can cut it. `kicked` is true when it was cut by that.
    func interruptible<T>(_ body: @escaping @MainActor () async -> T) async -> (value: T, kicked: Bool) {
        pending = false
        let t = Task { await body() }
        cancelCurrent = { t.cancel() }
        let value = await withTaskCancellationHandler { await t.value } onCancel: { t.cancel() }
        cancelCurrent = nil
        return (value, t.isCancelled && !Task.isCancelled)
    }
}
