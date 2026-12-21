//
//  LabDiscovery.swift
//
//  Finding lab devices and the wired interface they are on (docs/specs/lab.md R34, R25).
//
//  `LabInterfaceMonitor` lists this Mac's network interfaces (NWPathMonitor) so the Devices screen can say which one is
//  the lab's: the person's choice, else the first wired Ethernet (`LabInterfaceRules.pick`). `LabDiscovery` browses
//  `_greenroomlab._tcp` with `NWBrowser` pinned to that interface (`requiredInterface`), so a device that advertises on Wi-Fi
//  is never found, and reads each device's opaque `id` and `name` from the TXT record. Advertising proves only that a device
//  exists: every real conversation is pinned mutual TLS (`LabTLSChannel`).
//
import Foundation
import Network

final class LabInterfaceMonitor {
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "greenroom.lab.interfaces")
    private let lock = NSLock()
    private var found: [String: NWInterface] = [:]

    /// Called on the main queue with the interfaces now available, loopback included only when asked (DEBUG).
    var onChange: (([LabInterfaceInfo]) -> Void)?
    var includeLoopback = false

    func start() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            var map: [String: NWInterface] = [:]
            var infos: [LabInterfaceInfo] = []
            for i in path.availableInterfaces {
                map[i.name] = i
                let kind: LabInterfaceInfo.Kind
                switch i.type {
                case .wiredEthernet: kind = .wired
                case .wifi: kind = .wifi
                case .loopback: kind = .loopback
                default: kind = .other
                }
                if kind == .loopback && !self.includeLoopback { continue }
                infos.append(LabInterfaceInfo(name: i.name, kind: kind))
            }
            if self.includeLoopback, !infos.contains(where: { $0.kind == .loopback }) { infos.append(LabInterfaceInfo(name: "lo0", kind: .loopback)) }
            self.lock.lock(); self.found = map; self.lock.unlock()
            DispatchQueue.main.async { self.onChange?(infos) }
        }
        monitor.start(queue: queue)
    }

    func stop() { monitor.cancel() }

    /// How to send a connection out of `info`: the interface itself, or the loopback type for `lo0`.
    func channelInterface(for info: LabInterfaceInfo?) -> LabChannelInterface {
        guard let info else { return .unpinned }
        if info.kind == .loopback { return .loopback }
        lock.lock(); defer { lock.unlock() }
        return found[info.name].map(LabChannelInterface.pinned) ?? .unpinned
    }
}

final class LabDiscovery {
    struct Found: Equatable {
        var device: LabDiscoveredDevice
        var endpoint: NWEndpoint
    }

    private var browser: NWBrowser?
    private let queue = DispatchQueue(label: "greenroom.lab.discovery")
    /// Called on the main queue.
    var onChange: (([Found]) -> Void)?

    /// Starts (or restarts) browsing on `interface`. A browser that is not pinned to an interface is never started: the lab
    /// network is the one the person chose, and finding a device elsewhere would say nothing about it.
    func start(interface: LabChannelInterface) {
        stop()
        guard interface != .unpinned else { DispatchQueue.main.async { self.onChange?([]) }; return }
        let params = NWParameters()
        params.includePeerToPeer = false
        if let i = interface.interface { params.requiredInterface = i } else if let t = interface.type { params.requiredInterfaceType = t }
        let b = NWBrowser(for: .bonjourWithTXTRecord(type: LabDiscoveryRules.serviceType, domain: nil), using: params)
        b.browseResultsChangedHandler = { [weak self] results, _ in
            var out: [Found] = []
            for r in results {
                guard case .bonjour(let txt) = r.metadata, let device = LabDiscoveryRules.parse(txt: txt.dictionary) else { continue }
                if !out.contains(where: { $0.device.id == device.id }) { out.append(Found(device: device, endpoint: r.endpoint)) }
            }
            DispatchQueue.main.async { self?.onChange?(out) }
        }
        browser = b
        b.start(queue: queue)
    }

    func stop() { browser?.cancel(); browser = nil }
}
