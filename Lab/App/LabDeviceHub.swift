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
//  Machine controls API (PROTOCOL.md 6.14 to 6.17; `id` is the device id; observe `statuses` for changes):
//
//    capabilities(for id) -> LabCapabilities            empty: older agent, not linked, or helper not up yet
//    info(for id) -> LabDeviceInfo?                     the last `device.info` of the live link
//    controller(for id) -> String?                      who the device says holds it (normally this Mac)
//    holder(for id) -> String?                          the other host that has it, after `busy`
//    blockReason(command, on: id) -> String?            nil: it can be run now; else the sentence for a faded control
//    run(command, on: id, progress:) async -> LabCommandResult      never throws; `ok`, `code`, `reason`
//    prepare(id, preset:, progress:) async -> LabCommandResult      `test.prepare`
//    finish(id, after:, progress:) async -> LabCommandResult        `test.finish`
//    canWake(id) -> Bool;  wake(id) -> Bool             Wake-on-LAN to the MAC kept in devices.json
//
//  Ask the person before `.restart`, `.shutDown` and `.logOut`: `run` makes the confirm token and sends at once.
//
import Combine
import Foundation
import Network
import SwiftUI

/// A device seen on the network, not yet necessarily paired.
struct LabFoundDevice: Equatable, Identifiable {
    var id: String
    var name: String
    var endpoint: NWEndpoint
    /// It says it still lacks a permission it needs.
    var settingUp = false
}

@MainActor
final class LabDeviceHub: ObservableObject {
    @Published private(set) var paired: [LabPairedDevice]
    /// Paired, and a lab's laptop (CR53): saved with its key, but neither shown as paired nor connected by pairing.
    private var held: [LabPairedDevice] = []
    /// A recording of it on this Mac runs: it is not taken away under it.
    var inUse: (String) -> Bool = { _ in false }
    /// Lab laptops in a session of `LabLaptopSessions` (CR39): in `machines` for as long as it runs, saved nowhere.
    @Published private(set) var lab: [LabPairedDevice] = []
    /// The Bonjour ids of the lab's laptops: they get no Pair button of their own.
    @Published private(set) var labLaptops: Set<String> = []
    /// Remove was pressed on a lab laptop: its session ends.
    var onRemoveLab: ((String) -> Void)?
    @Published private(set) var statuses: [String: LabAgentStatus] = [:]
    /// Devices Bonjour sees right now.
    @Published private(set) var found: [LabFoundDevice] = []
    /// A browse has only just begun: a laptop not in `found` yet may still come.
    @Published private(set) var looking = false
    /// Local Network access is refused, so nothing can be found.
    @Published private(set) var networkRefused = false
    /// The newest published agent, and where each device's requested update is (R45).
    @Published private(set) var latestRelease: LabAgentRelease?
    @Published private(set) var updatePhases: [String: LabUpdatePhase] = [:]
    /// The devices of the open control room: they are not offered an update.
    @Published var sessionDevices: Set<String> = []
    /// The device paired a moment ago: its tile says it is ready and where to start.
    @Published private(set) var justPaired: String?
    private var updateTimers: [String: Task<Void, Never>] = [:]
    private let releases: LabReleaseCheck?

    private let store: LabDeviceStore
    /// Who the agents' connections say this Mac is (tests use their own).
    private let hostIdentity: () throws -> LabHostIdentity
    private let trust: LabTrustStore
    private var agents: [LabRealAgent] = []
    /// This Mac (R54): its launcher, and its own trust, which is never written anywhere.
    let thisMac: LabThisMacHost?
    private let thisMacTrust = LabTrustStore(keychain: LabMemoryKeychain())
    private var thisMacWatch: AnyCancellable?
    private let discovery = LabDiscovery()
    private var lastSeen: [LabDiscovery.Found] = []

    /// `network: false` leaves Bonjour and the release check off (tests, previews).
    init(store: LabDeviceStore = LabDeviceStore(), trust: LabTrustStore = LabTrustStore(), network: Bool = true,
         releases: LabReleaseCheck? = nil, identity: @escaping () throws -> LabHostIdentity = { try LabHostIdentity.loadShared() },
         thisMac: LabThisMacHost? = nil) {
        self.thisMac = thisMac
        self.hostIdentity = identity
        self.releases = releases ?? (network ? LabReleaseCheck() : nil)
        self.latestRelease = self.releases?.cached
        self.store = store
        self.trust = trust
        let saved = store.load()
        self.paired = saved.filter { $0.labOwner == nil }
        self.held = saved.filter { $0.labOwner != nil }
        agents = paired.map { makeAgent($0) }
        startThisMacEntry()
        refreshStatuses()
        if network { startNetworking() }
        checkForUpdates()
    }

    // MARK: This Mac

    /// Every machine of the list, This Mac first. `paired` alone is what is saved and matched against the network.
    var machines: [LabPairedDevice] { machines(paired) }
    func machines(_ paired: [LabPairedDevice], lab: [LabPairedDevice]? = nil) -> [LabPairedDevice] { (thisMac == nil ? [] : [LabThisMac.device]) + paired + (lab ?? self.lab) }

    private func device(_ id: String) -> LabPairedDevice? { machines.first { $0.id == id } }

    /// Whether the machine has this at all (`LabThisMac`): a screen leaves out what it does not.
    func offers(_ feature: LabMachineFeature, on id: String) -> Bool {
        if feature == .update, isByPermit(id) { return false }
        return LabThisMac.offers(feature, id, capabilities: capabilities(for: id))
    }

    /// Reached by a permit, not by pairing: its agent refuses restart, shut down, sleep, log out, network and update.
    func isByPermit(_ id: String) -> Bool { lab.contains { $0.id == id } }

    private func isThisMac(_ id: String) -> Bool { LabThisMac.isThisMac(id, capabilities: capabilities(for: id)) }

    /// Whether this command may be sent there at all. On several machines, one that does not take it is left out.
    func takes(_ command: LabCommand, on id: String) -> Bool { !isThisMac(id) || LabThisMac.allows(command) }

    private func startThisMacEntry() {
        guard let thisMac else { return }
        let agent = makeAgent(LabThisMac.device, trust: thisMacTrust)
        agents.append(agent)
        thisMac.onReady = { [weak self, weak agent] ready in
            guard let self, let agent, let port = NWEndpoint.Port(rawValue: ready.port) else { return }
            _ = self.thisMacTrust.save(LabTrustedAgent(deviceID: LabThisMac.id, name: LabThisMac.name, fingerprint: ready.fingerprint,
                                                       pairedAt: Date().timeIntervalSince1970))
            agent.setEndpoint(.hostPort(host: "127.0.0.1", port: port))
            agent.refreshVersion()
            self.refreshStatuses()
        }
        thisMac.onDown = { [weak self, weak agent] in
            guard let self, let agent else { return }
            agent.setEndpoint(nil)
            agent.disconnect()
            self.thisMacTrust.remove(LabThisMac.id)
            self.refreshStatuses()
        }
        // The card shows where its start is.
        thisMacWatch = thisMac.$state.dropFirst().sink { [weak self] _ in DispatchQueue.main.async { self?.objectWillChange.send() } }
    }

    // MARK: Lab laptops (CR39)

    private func save() { store.save(paired + held) }

    /// CR53 (`LabOwnerRules.marked`): the pairings of a lab's laptops stop counting, and count again once it has left.
    func heldByLabs(_ named: [String: LabOwner], listed: [String: Set<String>] = [:]) {
        let all = paired + held
        let next = LabOwnerRules.marked(all, named: named, listed: listed)
        let aside = next.filter { $0.labOwner != nil && !inUse($0.id) }
        let counting = next.filter { device in !aside.contains { $0.id == device.id } }.sorted { $0.pairedAt < $1.pairedAt }
        guard counting != paired || aside != held else { return }
        for device in aside where paired.contains(where: { $0.id == device.id }) {
            guard let agent = agents.first(where: { $0.deviceID == device.id }) else { continue }
            agent.endUpdate(now: true)
            agent.disconnect()
            agents.removeAll { $0.deviceID == device.id }
            updatePhases[device.id] = nil; updateTimers[device.id]?.cancel()
        }
        let back = counting.filter { device in held.contains { $0.id == device.id } }
        paired = counting
        held = aside
        agents += back.map { makeAgent($0) }
        save()
        refreshStatuses()
    }

    func setLabLaptops(_ ids: Set<String>) { if ids != labLaptops { labLaptops = ids } }

    /// The laptops the server calls online that this person may use: while one is not seen, the browse starts afresh.
    func expect(_ ids: Set<String>) { discovery.wanted = ids }
    /// "Try again".
    func lookAgain() { discovery.lookAgain() }

    func isNearby(_ id: String) -> Bool { found.contains { $0.id == id } }

    /// The SHA-256 of this Mac's certificate, which a lab's permit names.
    func fingerprint() async -> String? {
        let identity = hostIdentity
        return try? await Task.detached(priority: .userInitiated) { try identity().fingerprint }.value
    }

    /// Adds the machine of a lab session. Its certificate is pinned in memory only, and this Mac is a member of the
    /// session on it (`member`). False for one that is already a machine here.
    func addLab(id: String, name: String, fingerprint: String, member: LabMemberLink) -> Bool {
        guard !agents.contains(where: { $0.deviceID == id }) else { return false }
        let own = LabTrustStore(keychain: LabMemoryKeychain())
        guard own.save(LabTrustedAgent(deviceID: id, name: name, fingerprint: fingerprint, pairedAt: Date().timeIntervalSince1970)) else { return false }
        let device = LabPairedDevice(id: id, name: name, pairedAt: Date().timeIntervalSince1970)
        agents.append(makeAgent(device, trust: own, member: member))
        lab.append(device)
        refreshStatuses()
        return true
    }

    /// The permit was renewed: the laptop is sent the new one.
    func renewLab(_ id: String) { if lab.contains(where: { $0.id == id }) { agents.first { $0.deviceID == id }?.renewPermit() } }

    /// The lab's session gave this Mac control of a laptop, or took it away.
    func grantLab(_ id: String, _ on: Bool, because: String? = nil) {
        guard lab.contains(where: { $0.id == id }) else { return }
        agents.first { $0.deviceID == id }?.setGranted(on, because: because)
    }

    func removeLab(_ id: String) {
        guard lab.contains(where: { $0.id == id }) else { return }
        if let agent = agents.first(where: { $0.deviceID == id }) {
            agent.disconnect()
            agents.removeAll { $0.deviceID == id }
        }
        lab.removeAll { $0.id == id }
        refreshStatuses()
    }

    var rows: [LabDeviceRow] { LabDeviceRules.rows(devices: paired, statuses: statuses) }

    /// The take's log hears of every command here: called when it is sent, the closure it returns when it is answered.
    var commandLog: (@MainActor (LabCommand, String) -> (LabCommandResult) -> Void)?
    /// Each step of Prepare and After test.
    var stepLog: (@MainActor (LabTestProgress, String) -> Void)?
    /// Tests stand in for the agents.
    var statusOverride: [String: LabAgentStatus] = [:]
    var commandingOverride: ((String) -> LabCommanding?)?

    func refreshStatuses() {
        var next: [String: LabAgentStatus] = [:]
        for agent in agents { next[agent.deviceID] = agent.status() }
        next.merge(statusOverride) { _, test in test }
        if next != statuses { statuses = next }
        noteSeen()
        noteAddresses()
        noteHardware()
        noteVersions()
    }

    /// "Last seen" on a device's tile: stamped when the device is reachable, at most once a minute (it is written to disk).
    private func noteSeen(now: Double = Date().timeIntervalSince1970) {
        var changed = false
        for (i, device) in paired.enumerated() where statuses[device.id]?.reachable == true {
            if device.lastSeen.map({ now - $0 > 60 }) ?? true { paired[i].lastSeen = now; changed = true }
        }
        if changed { save() }
    }

    private func noteAddresses() {
        var changed = false
        for (i, device) in paired.enumerated() {
            guard let mac = statuses[device.id]?.info?.mac, mac != device.mac else { continue }
            paired[i].mac = mac; changed = true
        }
        if changed { save() }
    }

    private func noteHardware() {
        var changed = false
        for (i, device) in paired.enumerated() {
            var next = device
            if let os = statuses[device.id]?.system, !os.isEmpty { next.os = os }
            if let info = statuses[device.id]?.info {
                next.modelName = info.modelName ?? next.modelName
                next.chip = info.chip ?? next.chip
                next.osVersion = info.osVersion ?? next.osVersion
            }
            if next != device { paired[i] = next; changed = true }
        }
        if changed { save() }
    }

    /// The OS glyph and short label of a paired machine: what it says now, else what it last said.
    func deviceLabel(for id: String, model: String? = nil) -> LabDeviceLabel {
        let status = statuses[id], device = device(id)
        let system = status?.system ?? ""
        return LabDeviceLabelRules.label(os: system.isEmpty ? device?.os : system,
                                         modelName: status?.info?.modelName ?? model ?? device?.modelName,
                                         chip: status?.info?.chip ?? device?.chip,
                                         osVersion: status?.info?.osVersion ?? device?.osVersion)
    }

    private func noteVersions() {
        var changed = false
        for (i, device) in paired.enumerated() {
            guard let version = statuses[device.id]?.agentVersion, !version.isEmpty, version != device.agentVersion else { continue }
            paired[i].agentVersion = version; changed = true
        }
        if changed { save() }
    }

    // MARK: Agent updates (on request only)

    func checkForUpdates(force: Bool = false) {
        guard let releases else { return }
        Task { [weak self] in
            let latest = await releases.latest(force: force)
            guard let self, latest != self.latestRelease else { return }
            self.latestRelease = latest
        }
    }

    /// Devices opened: ask GitHub (at most hourly) and each laptop its version.
    func devicesOpened() {
        checkForUpdates()
        agents.forEach { $0.refreshVersion() }
    }

    // MARK: Permissions on the device

    /// What the machine runs, from what it says now, else what it last said.
    func family(for id: String) -> LabOSFamily { deviceLabel(for: id).family }

    /// "Needs permission on this Mac: ...", nil when nothing is missing or the device has not said.
    func permissionNotice(for id: String) -> String? { LabPlatformCopy.hostNotice(statuses[id]?.permissions, family(for: id)) }

    /// The permissions this machine lacks and its system has.
    func missingPermissions(for id: String) -> [SetupPermission] { LabPlatformCopy.missing(statuses[id]?.permissions, family(for: id)) }

    /// Whether the menus leave this command out for the machine (`LabPlatformCopy.hides`).
    func hides(_ command: LabCommand, on id: String) -> Bool {
        if isThisMac(id), !LabThisMac.allows(command) { return true }
        if isByPermit(id), LabPermitRules.refuses(command) { return true }
        return LabPlatformCopy.hides(command, family(for: id), capabilities(for: id))
    }

    func showSetupBlockReason(for id: String) -> String? {
        LabDeviceRules.showSetupBlockReason(name: device(id)?.name ?? "That device",
                                            link: LabDeviceRules.link(for: statuses[id]), inSession: sessionDevices.contains(id))
    }

    func showSetup(id: String) {
        guard showSetupBlockReason(for: id) == nil else { return }
        agents.first { $0.deviceID == id }?.showSetup()
    }

    /// A device with something missing and no open link is asked again, so its tile clears once the tester has allowed it.
    func recheckPermissions() {
        for agent in agents where permissionNotice(for: agent.deviceID) != nil { agent.refreshVersion() }
    }

    private func updateBlockReason(for id: String) -> String? {
        guard let device = paired.first(where: { $0.id == id }) else { return "That device is no longer paired." }
        return LabUpdateRules.blockReason(name: device.name, link: LabDeviceRules.link(for: statuses[id]), inSession: sessionDevices.contains(id))
    }

    func updateDisplay(for id: String) -> LabUpdateDisplay {
        if isByPermit(id) { return .none }
        // Its agent is the one inside this Lab.
        guard offers(.update, on: id) else { return .none }
        return LabUpdateRules.display(installed: paired.first { $0.id == id }?.agentVersion, latest: latestRelease?.version,
                               phase: updatePhases[id], blockReason: updateBlockReason(for: id))
    }

    /// An agent update is being applied: the device restarts under us.
    func isUpdating(_ id: String) -> Bool { if case .updating = updatePhases[id] { return true }; return false }

    /// The Update (and Try again) button.
    func update(id: String) {
        guard offers(.update, on: id), let release = latestRelease, updateBlockReason(for: id) == nil, let agent = agents.first(where: { $0.deviceID == id }) else { return }
        if case .updating = updatePhases[id] { return }
        updatePhases[id] = .updating(.downloading, target: release.version)
        arm(id, step: .downloading)
        agent.update(release)
    }

    private func arm(_ id: String, step: LabUpdateStep) {
        updateTimers[id]?.cancel()
        updateTimers[id] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(step.patience * 1_000_000_000))
            if !Task.isCancelled { self?.updateEvent(.timedOut, device: id) }
        }
    }

    private func updateEvent(_ event: LabUpdateEvent, device id: String) {
        let before = updatePhases[id]
        let after = LabUpdateRules.advance(before, event)
        guard after != before else { return }
        updatePhases[id] = after
        if case let .updating(step, _) = after { arm(id, step: step) } else {
            updateTimers[id]?.cancel(); updateTimers[id] = nil
            agents.first { $0.deviceID == id }?.endUpdate()
        }
    }

    /// The row's words for a device: connected, ready or not connected with when it was last seen.
    func chip(for id: String, now: Double = Date().timeIntervalSince1970) -> LabDeviceViewRules.Chip {
        let link = LabDeviceRules.link(for: statuses[id])
        return LabDeviceViewRules.chip(link: link, lastSeen: paired.first { $0.id == id }?.lastSeen, now: now)
    }

    /// Renames a device here (the name on its tile, in New Session and in recordings). The laptop keeps its own name.
    @discardableResult
    func rename(id: String, to name: String) -> String? {
        guard offers(.rename, on: id) else { return LabThisMac.why }
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let others = machines.filter { $0.id != id }.map(\.name)
        if let why = LabDeviceViewRules.renameBlockReason(clean, others: others) { return why }
        guard let i = paired.firstIndex(where: { $0.id == id }) else { return "That device is no longer paired." }
        paired[i].name = clean
        save()
        objectWillChange.send()
        return nil
    }

    /// Flashes the device's name (and the tester's label, when there is one) on its own screen for 3 s, so a person can tell which
    /// laptop it is. The one place the Identify buttons (Devices tile menu, control room More menu) go through.
    @discardableResult
    func identify(id: String, testerLabel: String = "") -> Bool {
        guard offers(.identify, on: id), let agent = connection(for: id) as? LabIdentifying else { return false }
        agent.identify(testerLabel: testerLabel)
        return true
    }

    /// Whether Identify can run.
    var canIdentify: Bool { true }

    /// Why Identify is dimmed, nil when it can run.
    var identifyReason: String? { nil }

    /// The measured round trip to a linked machine.
    func roundTripMs(for id: String) -> Int? { agents.first { $0.deviceID == id }?.roundTripMs }

    // MARK: Machine controls (the API is described at the top of this file)

    func capabilities(for id: String) -> LabCapabilities { statuses[id]?.capabilities ?? [] }
    func info(for id: String) -> LabDeviceInfo? { statuses[id]?.info }
    func controller(for id: String) -> String? { statuses[id]?.info?.controller }
    func holder(for id: String) -> String? { statuses[id]?.holder }

    func blockReason(_ command: LabCommand, on id: String) -> String? {
        if isThisMac(id), !LabThisMac.allows(command) { return LabThisMac.why }
        let name = device(id)?.name ?? "That device"
        if statuses[id]?.linked != true {
            return holder(for: id).map { "\(name) is in use by \($0)." } ?? "\(name) is not connected."
        }
        return capabilities(for: id).supports(command) ? nil : "\(name) cannot do this. Its agent may need an update."
    }

    func run(_ command: LabCommand, on id: String, progress: (@MainActor (LabTestProgress) -> Void)? = nil) async -> LabCommandResult {
        let command = LabPlatformCopy.adapted(command, family(for: id), capabilities(for: id))
        // Its agent refuses these too; Lab does not send them.
        if isThisMac(id), !LabThisMac.allows(command) { return .failure(command.name, code: "this_mac", reason: LabThisMac.why) }
        let answered = commandLog?(command, id)
        guard let device = commandingOverride?(id) ?? (connection(for: id) as? LabCommanding) else {
            let result = LabCommandResult.failure(command.name, code: "not_connected", reason: "That device is no longer paired.")
            answered?(result)
            return result
        }
        var relay: (@Sendable (LabTestProgress) -> Void)?
        let steps = stepLog
        if progress != nil || steps != nil {
            // `main.async` keeps the steps in order.
            relay = { step in DispatchQueue.main.async { MainActor.assumeIsolated { steps?(step, id); progress?(step) } } }
        }
        let result = await device.run(command, progress: relay)
        answered?(result)
        return result
    }

    func prepare(_ id: String, preset: LabPreset, progress: @escaping @MainActor (LabTestProgress) -> Void) async -> LabCommandResult {
        await run(.prepare(preset), on: id, progress: progress)
    }

    func finish(_ id: String, after: LabAfterTest, progress: (@MainActor (LabTestProgress) -> Void)? = nil) async -> LabCommandResult {
        await run(.finish(after), on: id, progress: progress)
    }

    /// Whether this Mac has the address it needs to wake the device.
    func canWake(_ id: String) -> Bool { paired.first { $0.id == id }?.mac.flatMap(LabWakeOnLAN.macBytes) != nil }

    /// Sends the magic packet. True means it left this Mac, not that the device woke.
    @discardableResult
    func wake(_ id: String) -> Bool {
        guard let mac = paired.first(where: { $0.id == id })?.mac else { return false }
        return LabWakeOnLAN.wake(mac: mac)
    }

    // MARK: The machine's Wi-Fi (PROTOCOL.md 6.22)

    /// The take's log hears of every request.
    var networkLog: (@MainActor (LabNetworkRequest, String) -> Void)?

    func network(for id: String) -> LabNetworkReport? { isByPermit(id) ? nil : statuses[id]?.network }

    func networkBlockReason(for id: String) -> String? {
        guard offers(.wifi, on: id) else { return LabThisMac.why }
        let name = device(id)?.name ?? "That device"
        if statuses[id]?.linked != true {
            return holder(for: id).map { "\(name) is in use by \($0)." } ?? "\(name) is not connected."
        }
        return capabilities(for: id).names.contains(LabNetworkRules.capability) ? nil : "\(name) cannot do this. Its agent may need an update."
    }

    func requestNetwork(_ request: LabNetworkRequest, on id: String) {
        guard networkBlockReason(for: id) == nil else { return }
        networkLog?(request, id)
        agents.first { $0.deviceID == id }?.network(request)
    }

    // MARK: The network

    private func startNetworking() {
        discovery.onChange = { [weak self] results, looking, refused in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.looking != looking { self.looking = looking }
                if self.networkRefused != refused { self.networkRefused = refused }
                // Only looking started or ended: nothing to tell the agents.
                if results != self.lastSeen { self.lastSeen = results; self.discoveryChanged(results) }
            }
        }
        discovery.start()
    }

    private func discoveryChanged(_ results: [LabDiscovery.Found]) {
        found = results.map { LabFoundDevice(id: $0.device.id, name: $0.device.name, endpoint: $0.endpoint, settingUp: $0.device.settingUp) }
        // Tell each agent where it is now (or that it is gone); one that has just appeared is asked its version.
        for agent in agents where agent.deviceID != LabThisMac.id {
            agent.setEndpoint(found.first { $0.id == agent.deviceID }?.endpoint)
            if statuses[agent.deviceID]?.reachable != true { agent.refreshVersion() }
        }
        refreshStatuses()
    }

    /// Tests, which have no Bonjour: what it would see.
    func saw(_ devices: [LabFoundDevice]) { found = devices }

    /// Tests, which have no Bonjour: where a paired device is.
    func locate(_ id: String, at endpoint: NWEndpoint) {
        agents.first { $0.deviceID == id }?.setEndpoint(endpoint)
        refreshStatuses()
    }

    private func makeAgent(_ device: LabPairedDevice, trust own: LabTrustStore? = nil, member: LabMemberLink? = nil) -> LabRealAgent {
        var env = LabAgentEnvironment(identity: hostIdentity, trust: own ?? trust)
        env.member = member
        let agent = LabRealAgent(deviceID: device.id, name: device.name, env: env)
        agent.onChange = { [weak self] in Task { @MainActor in self?.refreshStatuses() } }
        let id = device.id
        // `main.async` keeps the device's messages in order.
        agent.onUpdate = { [weak self] event in DispatchQueue.main.async { MainActor.assumeIsolated { self?.updateEvent(event, device: id) } } }
        agent.setEndpoint(found.first { $0.id == device.id }?.endpoint)
        return agent
    }

    // MARK: Pairing

    /// Devices Bonjour sees that are not paired yet: each gets a Pair button.
    var pairable: [LabFoundDevice] { found.filter { f in f.id != LabThisMac.id && !paired.contains { $0.id == f.id } && !labLaptops.contains(f.id) } }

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
            // Paired while a lab session ran on it: that machine gives way.
            removeLab(result.agent.deviceID)
            guard trust.save(result.agent) else { return .failed("Lab could not save the device's key, so it was not paired.") }
            let entry = LabPairedDevice(id: result.agent.deviceID, name: result.agent.name, pairedAt: result.agent.pairedAt)
            if let old = agents.first(where: { $0.deviceID == entry.id }) { old.endUpdate(now: true); old.disconnect(); agents.removeAll { $0.deviceID == entry.id } }
            updatePhases[entry.id] = nil; updateTimers[entry.id]?.cancel()
            held.removeAll { $0.id == entry.id }
            paired = LabDeviceRules.removing(id: entry.id, from: paired) + [entry]
            save()
            agents.append(makeAgent(entry))
            agents.last?.refreshVersion()
            refreshStatuses()
            noteJustPaired(entry.id)
            return .paired
        }
    }

    private func noteJustPaired(_ id: String) {
        justPaired = id
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            if self?.justPaired == id { self?.justPaired = nil }
        }
    }

    /// Forgets a device: its fingerprint leaves the trust store, so a connection to it can no longer pass the pin.
    func remove(id: String) {
        guard offers(.remove, on: id) else { return }
        if lab.contains(where: { $0.id == id }) { onRemoveLab?(id); return }
        if let agent = agents.first(where: { $0.deviceID == id }) {
            agent.endUpdate(now: true)
            agent.disconnect()
            agents.removeAll { $0.deviceID == id }
            trust.remove(id)
        }
        updatePhases[id] = nil; updateTimers[id]?.cancel()
        LabThumbnailStore.shared.remove(id)
        paired = LabDeviceRules.removing(id: id, from: paired)
        save()
        refreshStatuses()
    }

    /// The connection for a device, nil when it is not paired.
    func connection(for id: String) -> LabAgentConnection? {
        agents.first { $0.deviceID == id }
    }
}
