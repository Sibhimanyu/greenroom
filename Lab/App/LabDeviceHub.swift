//
//  LabDeviceHub.swift
//
//  The host's one place that knows every agent: which are paired, what each last reported, and how a typed code finds the
//  agent that is waiting for it (docs/specs/lab.md R6 to R11, R20, R34 to R36).
//  M1 held the FakeAgent only. M2 added `connection(for:)`: one `LabAgentConnection` per agent (frames and audio out, commands
//  in), so the screens and the recorder never learn which kind of agent they are talking to. M4 adds the real ones: each paired
//  `.agent` device becomes a `LabRealAgent`; Bonjour (`LabDiscovery`, pinned to the lab interface) says where each is, and
//  `pair(found:code:)` runs the real SPAKE2 exchange (`LabPairingClient`) and keeps the agent's fingerprint in the Keychain-backed
//  `LabTrustStore`. DEBUG builds can show up to four fake devices (`setDemoCount`) and pair a loopback agent by address.
//
import Foundation
import Network
import SwiftUI

/// A device seen on the lab network (or, in DEBUG, a loopback agent), not yet necessarily paired.
struct LabFoundDevice: Equatable, Identifiable {
    var id: String
    var name: String
    var endpoint: NWEndpoint
}

@MainActor
final class LabDeviceHub: ObservableObject {
    @Published private(set) var paired: [LabPairedDevice]
    @Published private(set) var statuses: [String: LabAgentStatus] = [:]
    /// Devices Bonjour found on the lab interface right now.
    @Published private(set) var found: [LabFoundDevice] = []
    @Published private(set) var interfaces: [LabInterfaceInfo] = []
    /// The interface the lab network is on (the person's choice, else the first wired Ethernet), nil when there is none.
    @Published private(set) var interface: LabInterfaceInfo?

    let fake = FakeAgent()
    /// How many fake devices are showing (1 to 4). DEBUG only moves it above 1.
    @Published private(set) var demoCount = 1
    static let interfaceKey = "labInterface"
    static let debugLoopbackID = "debug-loopback"
    static let debugLoopbackAddress = "127.0.0.1:8770"

    private let store: LabDeviceStore
    private let trust: LabTrustStore
    private let defaults: UserDefaults
    private var agents: [LabAgent]
    private var extraFakes: [FakeAgent] = []
    private let monitor = LabInterfaceMonitor()
    private let discovery = LabDiscovery()
    private let interfaceBox = InterfaceBox()

    /// The chosen interface as connections need it, readable from any queue.
    private final class InterfaceBox {
        private let lock = NSLock()
        private var value = LabChannelInterface.unpinned
        var channel: LabChannelInterface { get { lock.lock(); defer { lock.unlock() }; return value } set { lock.lock(); value = newValue; lock.unlock() } }
    }

    /// `network: false` leaves Bonjour and the interface monitor off (tests, previews).
    init(store: LabDeviceStore = LabDeviceStore(), trust: LabTrustStore = LabTrustStore(), defaults: UserDefaults = .standard, network: Bool = true) {
        self.store = store
        self.trust = trust
        self.defaults = defaults
        // The extra fake devices (DEBUG) are not kept between launches: only the first demo device is.
        self.paired = store.load().filter { $0.kind != .demo || $0.id == FakeAgent.deviceID }
        self.agents = []
        self.agents = [fake]
        for device in paired where device.kind == .agent { agents.append(makeAgent(device)) }
        refreshStatuses()
        if network { startNetworking() }
    }

    var rows: [LabDeviceRow] { LabDeviceRules.rows(devices: paired, statuses: statuses) }

    func refreshStatuses() {
        var next: [String: LabAgentStatus] = [:]
        for agent in agents { next[agent.deviceID] = agent.status() }
        if next != statuses { statuses = next }
    }

    // MARK: The lab network

    private func startNetworking() {
        #if DEBUG
        monitor.includeLoopback = true
        #endif
        monitor.onChange = { [weak self] infos in MainActor.assumeIsolated { self?.interfacesChanged(infos) } }
        discovery.onChange = { [weak self] results in
            MainActor.assumeIsolated { self?.discoveryChanged(results) }
        }
        monitor.start()
    }

    private func interfacesChanged(_ infos: [LabInterfaceInfo]) {
        interfaces = infos
        applyInterface()
    }

    /// The person's choice of lab interface (nil: the default, the first wired Ethernet).
    func chooseInterface(_ name: String?) {
        if let name { defaults.set(name, forKey: Self.interfaceKey) } else { defaults.removeObject(forKey: Self.interfaceKey) }
        applyInterface()
    }

    var savedInterfaceName: String? { defaults.string(forKey: Self.interfaceKey) }

    private func applyInterface() {
        var allowLoopback = false
        #if DEBUG
        allowLoopback = true
        #endif
        let pick = LabInterfaceRules.pick(saved: savedInterfaceName, available: interfaces, allowLoopback: allowLoopback)
        interface = pick
        let channel = monitor.channelInterface(for: pick)
        interfaceBox.channel = channel
        found = []
        discovery.start(interface: channel)
        pushEndpoints()
    }

    private func discoveryChanged(_ results: [LabDiscovery.Found]) {
        found = results.map { LabFoundDevice(id: $0.device.id, name: $0.device.name, endpoint: $0.endpoint) }
        pushEndpoints()
    }

    /// Tells each real agent where it is now (or that it is gone).
    private func pushEndpoints() {
        for case let agent as LabRealAgent in agents { agent.setEndpoint(endpoint(for: agent.deviceID)) }
        refreshStatuses()
    }

    private func endpoint(for id: String) -> NWEndpoint? {
        if let hit = found.first(where: { $0.id == id }) { return hit.endpoint }
        #if DEBUG
        if let address = paired.first(where: { $0.id == id })?.address { return Self.endpoint(address: address) }
        #endif
        return nil
    }

    static func endpoint(address: String) -> NWEndpoint? {
        let parts = address.split(separator: ":")
        guard parts.count == 2, let port = NWEndpoint.Port(String(parts[1])), let ip = IPv4Address(String(parts[0])) else { return nil }
        return .hostPort(host: .ipv4(ip), port: port)
    }

    /// How a connection to `endpoint` leaves this Mac: out of the lab interface, or (a loopback address) the loopback.
    nonisolated static func channelInterface(for endpoint: NWEndpoint, lab: LabChannelInterface) -> LabChannelInterface {
        if case .hostPort(let host, _) = endpoint, case .ipv4(let ip) = host, ip.isLoopback { return .loopback }
        return lab
    }

    private func makeAgent(_ device: LabPairedDevice) -> LabRealAgent {
        let box = interfaceBox
        let env = LabAgentEnvironment(identity: { try LabHostIdentity.loadShared() },
                                      interface: { LabDeviceHub.channelInterface(for: $0, lab: box.channel) },
                                      trust: trust)
        let agent = LabRealAgent(deviceID: device.id, name: device.name, env: env)
        agent.onChange = { [weak self] in Task { @MainActor in self?.refreshStatuses() } }
        agent.setEndpoint(endpoint(for: device.id))
        return agent
    }

    // MARK: Pairing

    /// What the Pair sheet offers: devices on the lab network that are not paired yet (and, in DEBUG, the loopback agent).
    var pairable: [LabFoundDevice] {
        var list = found.filter { f in !paired.contains { $0.id == f.id } }
        #if DEBUG
        if let e = Self.endpoint(address: Self.debugLoopbackAddress) {
            list.append(LabFoundDevice(id: Self.debugLoopbackID, name: "Loopback agent (\(Self.debugLoopbackAddress))", endpoint: e))
        }
        #endif
        return list
    }

    /// The real exchange with `device`: SPAKE2 keyed by `code`, then the fingerprints swapped and confirmed (R11). On success
    /// the agent's fingerprint is in the trust store and the device is paired and connectable.
    func pair(found device: LabFoundDevice, code: String) async -> LabPairingRules.Verdict {
        let host: LabHostIdentity
        do { host = try await Task.detached(priority: .userInitiated) { try LabHostIdentity.loadShared() }.value }
        catch { return .failed("This Mac could not make its identity for the lab network: \(error)") }
        let interface = Self.channelInterface(for: device.endpoint, lab: interfaceBox.channel)
        let client = LabPairingClient(endpoint: device.endpoint, interface: interface, host: host, code: code)
        switch await client.run() {
        case .failure(let failure):
            return LabPairWords.verdict(failure)
        case .success(let result):
            guard trust.save(result.agent) else { return .failed("The Keychain would not keep the device's key, so it was not paired.") }
            let isDebug = device.id == Self.debugLoopbackID
            let entry = LabPairedDevice(id: result.agent.deviceID, name: result.agent.name, kind: .agent, pairedAt: result.agent.pairedAt,
                                        address: isDebug ? Self.debugLoopbackAddress : nil)
            if let old = agents.first(where: { $0.deviceID == entry.id }) as? LabRealAgent { old.disconnect(); agents.removeAll { $0.deviceID == entry.id } }
            paired = LabDeviceRules.removing(id: entry.id, from: paired) + [entry]
            store.save(paired)
            agents.append(makeAgent(entry))
            refreshStatuses()
            return .paired
        }
    }

    /// Tries `typed` against every fake agent with an open pairing window (the demo device). The first to accept is paired.
    func pair(code typed: String, attempts: inout LabPairingRules.Attempts, now: Date = Date()) -> LabPairingRules.Verdict {
        // One verdict per submit: the window counts wrong tries once, however many agents were asked.
        let accepting = agents.first { $0.acceptsPairing(code: typed) }
        let verdict = attempts.submit(typed, expected: accepting != nil ? typed : "", now: now)
        if verdict == .paired, let agent = accepting {
            let device = LabPairedDevice(id: agent.deviceID, name: agent.deviceName, kind: agent.kind,
                                         pairedAt: now.timeIntervalSince1970)
            paired = LabDeviceRules.adding(device, to: paired)
            store.save(paired)
            refreshStatuses()
        }
        return verdict
    }

    /// Forgets a device: its fingerprint leaves the trust store, so a connection to it can no longer pass the pin.
    func remove(id: String) {
        if let real = agents.first(where: { $0.deviceID == id }) as? LabRealAgent {
            real.disconnect()
            agents.removeAll { $0.deviceID == id }
            trust.remove(id)
        }
        paired = LabDeviceRules.removing(id: id, from: paired)
        store.save(paired)
        refreshStatuses()
    }

    /// The connection for a device, nil when its agent offers none (a paired device that is not found).
    func connection(for id: String) -> LabAgentConnection? {
        agents.first { $0.deviceID == id } as? LabAgentConnection
    }

    func agent(for id: String) -> LabAgent? { agents.first { $0.deviceID == id } }

    /// DEBUG (R20): shows `count` fake devices, 1 to 4. The extra ones are paired for you; fewer removes them again.
    func setDemoCount(_ count: Int) {
        let n = min(max(count, 1), FakeAgent.maxCount)
        guard n != demoCount else { return }
        let removed = extraFakes.filter { $0.number > n }
        for fake in removed {
            agents.removeAll { $0.deviceID == fake.deviceID }
            paired = LabDeviceRules.removing(id: fake.deviceID, from: paired)
        }
        extraFakes.removeAll { $0.number > n }
        if n >= 2 {
            for number in 2...n where !extraFakes.contains(where: { $0.number == number }) {
                let fake = FakeAgent(number: number)
                fake.availability = self.fake.availability
                extraFakes.append(fake)
                agents.append(fake)
                paired = LabDeviceRules.adding(LabPairedDevice(id: fake.deviceID, name: fake.deviceName, kind: .demo,
                                                               pairedAt: Date().timeIntervalSince1970), to: paired)
            }
        }
        demoCount = n
        store.save(paired)
        refreshStatuses()
    }

    /// DEBUG: lets the demo device play each of the three words.
    func simulate(_ availability: FakeAgent.Availability) {
        fake.availability = availability
        extraFakes.forEach { $0.availability = availability }
        refreshStatuses()
    }
}
