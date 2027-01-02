//
//  LabActions.swift
//
//  Runs what the card menus and the action bar ask (LabDeviceHub's machine controls API) and keeps what the grid shows of
//  it: the confirm questions, the sheets, the result toast, machines that are waking or ready for test, each Prepare run,
//  and the app and sound output lists the menu pages are made of. The decisions are in LabActionRules and LabPresets.
//
import AppKit
import Combine
import Foundation

@MainActor
final class LabActions: ObservableObject {
    enum Sheet: Identifiable, Equatable {
        case openApp(String), openURL(String), typeText(String), prepare([String])
        case switchNetwork(String, ssid: String)
        case website([String], close: Bool)
        case newbie(String)
        var id: String {
            switch self {
            case .openApp(let id): return "app-" + id
            case .openURL(let id): return "url-" + id
            case .typeText(let id): return "type-" + id
            case .prepare(let ids): return "prepare-" + ids.joined()
            case .switchNetwork(let id, let ssid): return "switch-" + id + ssid
            case .website(let ids, let close): return "web-\(close)-" + ids.joined()
            case .newbie(let id): return "newbie-" + id
            }
        }
    }

    @Published var sheet: Sheet?
    @Published var confirm: LabConfirm?
    /// Who the confirmed command goes to.
    private var confirmIDs: [String] = []
    @Published private(set) var toast: LabToast?
    @Published private(set) var waking: [String: Date] = [:]
    /// Prepared for a test and nothing recorded on it since.
    @Published private(set) var ready = Set<String>()
    @Published private(set) var runs: [String: LabPrepareRun] = [:]
    @Published private(set) var apps: [String: [LabAppInfo]] = [:]
    @Published private(set) var outputs: [String: [LabAudioOutput]] = [:]

    private let hub: LabDeviceHub
    private let fleet: LabControlRoomModel
    /// What each machine was last prepared with, for After test.
    private var preparedWith: [String: LabPreset] = [:]
    private var listedAt: [String: Date] = [:]
    private var toastTimer: Task<Void, Never>?
    private var bag = Set<AnyCancellable>()

    init(hub: LabDeviceHub, fleet: LabControlRoomModel) {
        self.hub = hub
        self.fleet = fleet
        hub.$statuses.receive(on: RunLoop.main).sink { [weak self] statuses in self?.statusChanged(statuses) }.store(in: &bag)
        fleet.take.$state.receive(on: RunLoop.main).sink { [weak self] state in
            guard let self, state == .recording else { return }
            self.ready.subtract(self.fleet.recordedTiles.map(\.id))
        }.store(in: &bag)
    }

    private func statusChanged(_ statuses: [String: LabAgentStatus]) {
        for id in waking.keys where statuses[id]?.reachable == true { waking[id] = nil }
        for id in ready where statuses[id]?.linked != true { ready.remove(id) }
        for id in apps.keys where statuses[id]?.linked != true { apps[id] = nil; outputs[id] = nil; listedAt[id] = nil }
    }

    func name(_ id: String) -> String { fleet.tile(id)?.label ?? "That machine" }

    func show(_ toast: LabToast) {
        self.toast = toast
        toastTimer?.cancel()
        toastTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: toast.failed ? 10_000_000_000 : 5_000_000_000)
            if !Task.isCancelled { self?.toast = nil }
        }
    }

    func dismissToast() { toastTimer?.cancel(); toast = nil }

    // MARK: Running

    /// Why none of these machines can take `command` now, nil when at least one can.
    func blockReason(_ command: LabCommand, on ids: [String]) -> String? {
        let taking = ids.filter { hub.takes(command, on: $0) }
        let reasons = (taking.isEmpty ? ids : taking).map { hub.blockReason(command, on: $0) }
        return reasons.contains(where: { $0 == nil }) ? nil : reasons.compactMap { $0 }.first
    }

    /// What a machine runs and can do, for the prepare sheet's checklist and the sheets' words.
    func platform(_ id: String) -> (family: LabOSFamily, capabilities: LabCapabilities) { (hub.family(for: id), hub.capabilities(for: id)) }

    /// Where one machine's shared menu rows (LabMenuItems) go.
    func target(_ id: String) -> LabCommandTarget {
        LabCommandTarget(blocked: { [weak self] in self?.blockReason($0, on: [id]) }, send: { [weak self] in self?.send($0, on: [id]) },
                         hidden: { [weak self] in self?.hub.hides($0, on: id) ?? false })
    }

    /// A menu item or a bar button. Sleep, Restart, Shut down, Log out and Force quit ask first (`LabConfirmRules`).
    func send(_ command: LabCommand, on ids: [String]) {
        let ids = ids.filter { hub.takes(command, on: $0) }
        guard !ids.isEmpty else { return }
        var app: String?
        if case .quitApp(let b) = command { app = appName(b, ids) }
        if case .forceQuitApp(let b) = command { app = appName(b, ids) }
        let recorded = fleet.recordedTiles
        if let ask = LabConfirmRules.confirm(command, machines: ids.map(name), recorded: recorded.filter { ids.contains($0.id) }.map(\.label),
                                             clock: LabConsoleRules.clock(ms: fleet.clockMs), recordedCount: recorded.count, appName: app) {
            confirmIDs = ids
            confirm = ask
        } else {
            perform(command, on: ids, done: LabToastRules.done(command, app: app))
        }
    }

    private func appName(_ bundleID: String, _ ids: [String]) -> String? {
        ids.first.flatMap { apps[$0]?.first { $0.bundleID == bundleID }?.name }
    }

    /// The confirm sheet's red button. A recorded machine's take is stopped (and saved) first.
    func confirmed(_ ask: LabConfirm) {
        confirm = nil
        if ask.recordingWarning != nil { fleet.logBeforeStopping(ask.command, on: confirmIDs); fleet.stopWithoutAsking() }
        perform(ask.command, on: confirmIDs, done: LabToastRules.done(ask.command, app: appName(forceQuitID(ask.command), confirmIDs)))
    }

    private func forceQuitID(_ command: LabCommand) -> String { if case .forceQuitApp(let b) = command { return b }; return "" }

    /// Runs one command on each machine and says how it went in one toast.
    func perform(_ command: LabCommand, on ids: [String], done: String) {
        let ids = ids.filter { hub.takes(command, on: $0) }
        guard !ids.isEmpty else { return }
        Task {
            var offers: [LabToast.Ask] = []
            let outcomes = await each(ids) { id in
                if let why = self.hub.blockReason(command, on: id) { return LabToastRules.Outcome(name: self.name(id), ok: false, reason: why) }
                let result: LabCommandResult
                if case .typeText(let text) = command, let tile = self.fleet.tile(id) { result = await self.fleet.typeText(text, on: tile) }
                else { result = await self.hub.run(command, on: id) }
                if result.ok { self.succeeded(command, on: id, result) }
                let missing = self.hub.missingPermissions(for: id)
                if !result.ok, let p = LabAskRules.permission(refusing: command, code: result.code, missing: missing) {
                    offers.append(LabToast.Ask(machineID: id, machine: self.name(id), permission: p))
                }
                return LabToastRules.Outcome(name: self.name(id), ok: result.ok, reason: result.reason ?? result.code)
            }
            var toast = LabToastRules.summary(done: done, outcomes)
            toast.ask = offers.first
            show(toast)
        }
    }

    private func each(_ ids: [String], _ body: @escaping @MainActor (String) async -> LabToastRules.Outcome) async -> [LabToastRules.Outcome] {
        let tasks = ids.map { id in Task { @MainActor in await body(id) } }
        var out: [LabToastRules.Outcome] = []
        for task in tasks { out.append(await task.value) }
        return out
    }

    private func succeeded(_ command: LabCommand, on id: String, _ result: LabCommandResult) {
        switch command {
        case .shutDown: fleet.turnedOff.insert(id)
        case .getClipboard:
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(result.text ?? "", forType: .string)
        case .quitApp, .forceQuitApp, .openApp, .hideOtherApps: reloadLists(id)
        case .setAudioOutput: reloadLists(id)
        default: break
        }
    }

    // MARK: Wake

    func isWaking(_ id: String) -> Bool { waking[id] != nil }

    /// Why Wake cannot be sent, nil when it can.
    func wakeBlockReason(_ id: String) -> String? {
        if hub.statuses[id]?.reachable == true { return "\(name(id)) is already awake." }
        return hub.canWake(id) ? nil : "\(name(id)) has not told this Mac its network address yet."
    }

    func wake(_ id: String) {
        fleet.logMachine(.machineWake, on: id)
        let sent = hub.wake(id)
        show(LabToastRules.wake(name: name(id), sent: sent))
        guard sent else { return }
        let until = Date().addingTimeInterval(LabAwayRules.wakeWait)
        waking[id] = until
        fleet.turnedOff.remove(id)
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(LabAwayRules.wakeWait * 1_000_000_000))
            if self?.waking[id] == until { self?.waking[id] = nil }
        }
    }

    // MARK: Lists for the submenus

    /// Asked when the pointer comes over a card, so the menu has them. At most every 5 s per machine.
    func refreshLists(_ id: String) {
        if let at = listedAt[id], Date().timeIntervalSince(at) < 5 { return }
        let wantsApps = hub.blockReason(.listApps, on: id) == nil
        let wantsOutputs = hub.blockReason(.listAudioOutputs, on: id) == nil
        guard wantsApps || wantsOutputs else { return }
        listedAt[id] = Date()
        Task {
            if wantsApps { let r = await hub.run(.listApps, on: id); if r.ok { apps[id] = r.apps ?? [] } }
            if wantsOutputs { let r = await hub.run(.listAudioOutputs, on: id); if r.ok { outputs[id] = r.outputs ?? [] } }
        }
    }

    /// The lists again, now.
    func reloadLists(_ id: String) {
        listedAt[id] = nil
        refreshLists(id)
    }

    // MARK: Prepare for test

    func isPreparing(_ id: String) -> Bool { runs[id].map { !$0.done } ?? false }

    /// The sheet opens with no old progress on it.
    func openPrepare(_ ids: [String]) {
        let ids = ids.filter { hub.offers(.prepare, on: $0) }
        guard !ids.isEmpty else { return }
        for id in ids where !isPreparing(id) { runs[id] = nil }
        sheet = .prepare(ids)
    }

    func prepare(_ ids: [String], preset: LabPreset) {
        for id in ids where !isPreparing(id) {
            runs[id] = LabPrepareRun()
            ready.remove(id)
            if let why = hub.blockReason(.prepare(preset), on: id) { runs[id]?.finish(ok: false, reason: why); continue }
            preparedWith[id] = preset
            Task {
                let result = await hub.prepare(id, preset: preset) { [weak self] step in
                    self?.runs[id]?.add(step: step.step, ok: step.status == .ok, skipped: step.status == .skipped, index: step.index,
                                        total: step.total, reason: step.reason, app: step.app)
                }
                runs[id]?.finish(ok: result.ok, reason: result.reason)
                if result.ok { ready.insert(id) }
            }
        }
    }

    func finishTest(_ id: String) {
        let after = LabPresetRules.after(preparedWith[id])
        ready.remove(id)
        perform(.finish(after), on: [id], done: LabToastRules.done(.finish(after)))
    }

    // MARK: Off-screen renders only (nothing in the app calls this)

    func applyPreview(runs: [String: LabPrepareRun], ready: Set<String> = []) {
        self.runs = runs; self.ready = ready
    }
}
