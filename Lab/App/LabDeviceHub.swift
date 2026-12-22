//
//  LabDeviceHub.swift
//
//  The host's one place that knows every agent: which are paired, what each last reported, which unpaired ones Bonjour sees,
//  and how pairing runs (docs/specs/lab.md R6 to R11, R34 to R36).
//  Each paired device becomes a `LabRealAgent` (`connection(for:)`: frames and audio out, commands in, so the screens and the
//  recorder never learn what is behind it). Bonjour (`LabDiscovery`, on the normal network) says where each agent is. Pairing is
//  three steps: `requestCode(from:)` asks the device to show a 6-digit code on its own screen (`LabPairRequestClient`),
//  `pair(found:code:)` runs the real SPAKE2 exchange with the code the person typed (`LabPairingClient`) and keeps the agent's
//  fingerprint in the Keychain-backed `LabTrustStore`, and `cancelCode(on:)` tells the device to close its window if the person gives up.
//
import Foundation
import Network
import SwiftUI

/// A device seen on the network, not yet necessarily paired.
struct LabFoundDevice: Equatable, Identifiable {
    var id: String
    var name: String
    var endpoint: NWEndpoint
}

@MainActor
final class LabDeviceHub: ObservableObject {
    @Published private(set) var paired: [LabPairedDevice]
    @Published private(set) var statuses: [String: LabAgentStatus] = [:]
    /// Devices Bonjour sees right now.
    @Published private(set) var found: [LabFoundDevice] = []

    private let store: LabDeviceStore
    private let trust: LabTrustStore
    private var agents: [LabRealAgent] = []
    private let discovery = LabDiscovery()

    /// `network: false` leaves Bonjour off (tests, previews).
    init(store: LabDeviceStore = LabDeviceStore(), trust: LabTrustStore = LabTrustStore(), network: Bool = true) {
        self.store = store
        self.trust = trust
        self.paired = store.load()
        agents = paired.map(makeAgent)
        refreshStatuses()
        if network { startNetworking() }
    }

    var rows: [LabDeviceRow] { LabDeviceRules.rows(devices: paired, statuses: statuses) }

    func refreshStatuses() {
        var next: [String: LabAgentStatus] = [:]
        for agent in agents { next[agent.deviceID] = agent.status() }
        if next != statuses { statuses = next }
    }

    // MARK: The network

    private func startNetworking() {
        discovery.onChange = { [weak self] results in
            MainActor.assumeIsolated { self?.discoveryChanged(results) }
        }
        discovery.start()
    }

    private func discoveryChanged(_ results: [LabDiscovery.Found]) {
        found = results.map { LabFoundDevice(id: $0.device.id, name: $0.device.name, endpoint: $0.endpoint) }
        // Tell each agent where it is now (or that it is gone).
        for agent in agents { agent.setEndpoint(found.first { $0.id == agent.deviceID }?.endpoint) }
        refreshStatuses()
    }

    private func makeAgent(_ device: LabPairedDevice) -> LabRealAgent {
        let env = LabAgentEnvironment(identity: { try LabHostIdentity.loadShared() }, trust: trust)
        let agent = LabRealAgent(deviceID: device.id, name: device.name, env: env)
        agent.onChange = { [weak self] in Task { @MainActor in self?.refreshStatuses() } }
        agent.setEndpoint(found.first { $0.id == device.id }?.endpoint)
        return agent
    }

    // MARK: Pairing

    /// Devices Bonjour sees that are not paired yet: each gets a Pair button.
    var pairable: [LabFoundDevice] { found.filter { f in !paired.contains { $0.id == f.id } } }

    private func identity() async -> LabHostIdentity? {
        try? await Task.detached(priority: .userInitiated) { try LabHostIdentity.loadShared() }.value
    }

    /// Step 1: asks `device` to show a code on its own screen. The code never comes to this Mac.
    func requestCode(from device: LabFoundDevice) async -> LabPairingRules.RequestOutcome {
        guard let host = await identity() else { return .failed("This Mac could not make its identity for the network. Try again.") }
        switch await LabPairRequestClient(endpoint: device.endpoint, host: host).request() {
        case .success(let seconds): return .waiting(expiresIn: seconds)
        case .failure(let failure): return LabPairWords.requestOutcome(failure)
        }
    }

    /// The person gave up after the device accepted the request: it closes its window and hides the card. Fire and forget.
    func cancelCode(on device: LabFoundDevice) {
        Task {
            guard let host = await identity() else { return }
            await LabPairRequestClient(endpoint: device.endpoint, host: host).cancel()
        }
    }

    /// Step 2, the real exchange with `device`: SPAKE2 keyed by `code`, then the fingerprints swapped and confirmed (R11). On
    /// success the agent's fingerprint is in the trust store and the device is paired and connectable.
    func pair(found device: LabFoundDevice, code: String) async -> LabPairingRules.Verdict {
        guard let host = await identity() else { return .failed("This Mac could not make its identity for the network. Try again.") }
        let client = LabPairingClient(endpoint: device.endpoint, host: host, code: code)
        switch await client.run() {
        case .failure(let failure):
            return LabPairWords.verdict(failure)
        case .success(let result):
            guard trust.save(result.agent) else { return .failed("The Keychain would not keep the device's key, so it was not paired.") }
            let entry = LabPairedDevice(id: result.agent.deviceID, name: result.agent.name, pairedAt: result.agent.pairedAt)
            if let old = agents.first(where: { $0.deviceID == entry.id }) { old.disconnect(); agents.removeAll { $0.deviceID == entry.id } }
            paired = LabDeviceRules.removing(id: entry.id, from: paired) + [entry]
            store.save(paired)
            agents.append(makeAgent(entry))
            refreshStatuses()
            return .paired
        }
    }

    /// Forgets a device: its fingerprint leaves the trust store, so a connection to it can no longer pass the pin.
    func remove(id: String) {
        if let agent = agents.first(where: { $0.deviceID == id }) {
            agent.disconnect()
            agents.removeAll { $0.deviceID == id }
            trust.remove(id)
        }
        paired = LabDeviceRules.removing(id: id, from: paired)
        store.save(paired)
        refreshStatuses()
    }

    /// The connection for a device, nil when it is not paired.
    func connection(for id: String) -> LabAgentConnection? {
        agents.first { $0.deviceID == id }
    }
}
