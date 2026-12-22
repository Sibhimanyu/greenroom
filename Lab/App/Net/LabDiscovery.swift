//
//  LabDiscovery.swift
//
//  Finding lab devices (docs/specs/lab.md R34). `LabDiscovery` browses `_greenroomlab._tcp` with `NWBrowser` on the normal
//  network (the host and the devices share one Wi-Fi network; no interface is pinned) and reads each device's opaque `id`
//  and `name` from the TXT record. Advertising proves only that a device exists: every real conversation is pinned mutual
//  TLS (`LabTLSChannel`).
//
import Foundation
import Network

final class LabDiscovery {
    struct Found: Equatable {
        var device: LabDiscoveredDevice
        var endpoint: NWEndpoint
    }

    private var browser: NWBrowser?
    private let queue = DispatchQueue(label: "greenroom.lab.discovery")
    /// Called on the main queue.
    var onChange: (([Found]) -> Void)?

    /// Starts (or restarts) browsing.
    func start() {
        stop()
        let params = NWParameters()
        params.includePeerToPeer = false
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
