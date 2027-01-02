//
//  LabDiscovery.swift
//
//  Finding lab devices (docs/specs/lab.md R34). `LabDiscovery` browses `_greenroomlab._tcp` with `NWBrowser` on the normal
//  network (the host and the devices share one Wi-Fi network; no interface is pinned) and reads each device's opaque `id`
//  and `name` from the TXT record. Advertising proves only that a device exists: every real conversation is pinned mutual
//  TLS (`LabTLSChannel`).
//  When a browse is started afresh is `LabBrowse` (`LabBrowseRules.swift`).
//
import AppKit
import Network

/// Main thread only.
final class LabDiscovery {
    struct Found: Equatable {
        var device: LabDiscoveredDevice
        var endpoint: NWEndpoint
    }

    private final class Run: LabBrowseRun {
        private let browser: NWBrowser

        init(_ events: LabBrowse<Found>.Events) {
            let params = NWParameters()
            params.includePeerToPeer = false
            browser = NWBrowser(for: .bonjourWithTXTRecord(type: LabDiscoveryRules.serviceType, domain: nil), using: params)
            browser.browseResultsChangedHandler = { results, _ in
                var out: [Found] = []
                for r in results {
                    guard case .bonjour(let txt) = r.metadata, let device = LabDiscoveryRules.parse(txt: txt.dictionary) else { continue }
                    if !out.contains(where: { $0.device.id == device.id }) { out.append(Found(device: device, endpoint: r.endpoint)) }
                }
                events.results(out)
            }
            browser.stateUpdateHandler = { state in
                switch state {
                case .ready: events.denied(false)
                case .waiting(let error): events.denied(LabDiscovery.refused(error))
                case .failed(let error): events.denied(LabDiscovery.refused(error)); events.failed()
                default: break
                }
            }
            browser.start(queue: .main)
        }

        func cancel() { browser.cancel() }
    }

    /// Local Network access is off for this app (`kDNSServiceErr_PolicyDenied`).
    static func refused(_ error: NWError) -> Bool {
        if case .dns(let code) = error { return code == -65570 }
        return false
    }

    private let browse = LabBrowse<Found>(key: { $0.device.id }, make: { Run($0) })
    private var timer: Timer?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var path: NWPathMonitor?
    private var network = ""
    /// What is seen, whether a browse has only just begun, and whether looking is refused.
    var onChange: ((_ found: [Found], _ looking: Bool, _ denied: Bool) -> Void)?

    /// The ids of the laptops that ought to be here.
    var wanted: Set<String> {
        get { browse.wanted }
        set { browse.wanted = newValue }
    }

    func start() {
        stop()
        browse.onChange = { [weak self] in
            guard let self else { return }
            self.onChange?(self.browse.items, self.browse.looking, self.browse.denied)
        }
        browse.restart()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.browse.tick() }
        watch(NSWorkspace.shared.notificationCenter, NSWorkspace.didWakeNotification)
        watch(.default, NSApplication.didBecomeActiveNotification)
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let now = "\(path.status) " + path.availableInterfaces.map(\.name).joined(separator: ",")
                + " " + path.gateways.map { "\($0)" }.joined(separator: ",")
            guard let self else { return }
            // The first word only says where we are.
            if !self.network.isEmpty, self.network != now { self.browse.restart() }
            self.network = now
        }
        monitor.start(queue: .main)
        path = monitor
    }

    /// "Try again".
    func lookAgain() { if timer != nil { browse.restart() } }

    private func watch(_ center: NotificationCenter, _ name: Notification.Name) {
        observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.browse.restart() }))
    }

    func stop() {
        timer?.invalidate(); timer = nil
        for (center, token) in observers { center.removeObserver(token) }
        observers = []
        path?.cancel(); path = nil; network = ""
        browse.stop()
    }
}
