//
//  LabDeviceHub.swift
//
//  The host's one place that knows every agent: which are paired, what each last reported, and
//  how a typed code finds the agent that is waiting for it (docs/specs/lab.md R6 to R11, R20).
//  M1 held the FakeAgent only. M2 adds the DeviceHub's job: `connection(for:)` hands the control room one
//  `LabAgentConnection` per agent (frames and audio out, commands in), behind the same seam the real agents
//  (M3, M4) will use, so the screens and the recorder never learn which kind of agent they are talking to.
//  DEBUG builds can show up to four fake devices (`setDemoCount`) to try the grid.
//
import Foundation
import SwiftUI

@MainActor
final class LabDeviceHub: ObservableObject {
    @Published private(set) var paired: [LabPairedDevice]
    @Published private(set) var statuses: [String: LabAgentStatus] = [:]

    let fake = FakeAgent()
    /// How many fake devices are showing (1 to 4). DEBUG only moves it above 1.
    @Published private(set) var demoCount = 1
    private let store: LabDeviceStore
    private var agents: [LabAgent]
    private var extraFakes: [FakeAgent] = []

    init(store: LabDeviceStore = LabDeviceStore()) {
        self.store = store
        // The extra fake devices (DEBUG) are not kept between launches: only the first demo device is.
        self.paired = store.load().filter { $0.kind != .demo || $0.id == FakeAgent.deviceID }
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
