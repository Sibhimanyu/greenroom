//
//  LabDeviceHub.swift
//
//  The host's one place that knows every agent: which are paired, what each last reported, and
//  how a typed code finds the agent that is waiting for it (docs/specs/lab.md R6 to R11, R20).
//  M1 holds the FakeAgent only. M2 adds the real DeviceHub's job here (one connection per agent,
//  frames and audio out to the control room) behind the same `LabAgent` seam, so the screens and the
//  recorder never learn which kind of agent they are talking to.
//
import Foundation
import SwiftUI

@MainActor
final class LabDeviceHub: ObservableObject {
    @Published private(set) var paired: [LabPairedDevice]
    @Published private(set) var statuses: [String: LabAgentStatus] = [:]

    let fake = FakeAgent()
    private let store: LabDeviceStore
    private var agents: [LabAgent]

    init(store: LabDeviceStore = LabDeviceStore()) {
        self.store = store
        self.paired = store.load()
        self.agents = []
        self.agents = [fake]
        refreshStatuses()
    }

    var rows: [LabDeviceRow] { LabDeviceRules.rows(devices: paired, statuses: statuses) }

    func refreshStatuses() {
        var next: [String: LabAgentStatus] = [:]
        for agent in agents { next[agent.deviceID] = agent.status() }
        statuses = next
    }

    /// Tries `typed` against every agent with an open pairing window. The first to accept is paired.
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

    func remove(id: String) {
        paired = LabDeviceRules.removing(id: id, from: paired)
        store.save(paired)
    }

    /// DEBUG: lets the demo device play each of the three words.
    func simulate(_ availability: FakeAgent.Availability) {
        fake.availability = availability
        refreshStatuses()
    }
}
