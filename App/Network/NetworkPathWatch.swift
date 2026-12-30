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
                let work = DispatchWorkItem {
                    let pairs = WifiCamServer.localIPv4Pairs()
                    deliver(NetworkChangeRules.Snapshot(online: online, lanAddresses: WifiCamWire.lanAddresses(pairs), lanAddress: WifiCamWire.chooseLANAddress(pairs)))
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
    private let gate = KickGate()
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
            if event.change == .lost { self.onLost() } else if event.change.reconnects { self.onBack(); self.gate.kick() }
        }
    }

    func detach() {
        sub = nil
        gate.detach()
    }

    var isOffline: Bool { !NetworkPathWatch.shared.isOnline }

    /// Try again, pressed: the wait ends at once.
    func now() { gate.kick() }

    /// Waits `seconds`. True when the network woke it early (the caller starts its backoff again).
    func nap(_ seconds: TimeInterval) async -> Bool { await gate.nap(seconds) }

    /// Runs `body` (a stream, a poll or one request) so a network change can cut it. `kicked` is true when it was cut by that.
    func interruptible<T>(_ body: @escaping @MainActor () async -> T) async -> (value: T?, kicked: Bool) {
        await gate.interruptible(body)
    }
}
