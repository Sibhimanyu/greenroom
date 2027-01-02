//
//  LabMachineControls.swift
//
//  One machine window's side of the machine controls (`LabDeviceHub`'s "Machine controls API"): sends a command, asks first
//  where `LabConfirmRules` says so, keeps the lists the device answers with, and turns a failure into a toast.
//
import AppKit
import SwiftUI

@MainActor
final class LabMachineControls: ObservableObject {
    let hub: LabDeviceHub
    private let fleet: LabControlRoomModel
    let id: String

    @Published var toast: LabToast?
    @Published var confirm: LabConfirm?
    @Published var apps: [LabAppInfo] = []
    @Published var outputs: [LabAudioOutput] = []
    /// What was just set, shown until the device's next report says it (`reported`).
    @Published var nightShift: Bool?
    @Published var appearance: LabAppearance?
    @Published var keepAwake: Bool?
    @Published var inputVolume: Double?
    /// The device does not report Do Not Disturb: this is what was last asked for from here.
    @Published var doNotDisturb = false

    init(hub: LabDeviceHub, fleet: LabControlRoomModel, id: String) {
        self.hub = hub
        self.fleet = fleet
        self.id = id
    }

    private var tile: LabTile? { fleet.tile(id) }
    private var name: String { tile?.label ?? "That machine" }

    func blocked(_ command: LabCommand) -> String? { hub.blockReason(command, on: id) }

    var target: LabCommandTarget {
        LabCommandTarget(blocked: { [weak self] in self?.blocked($0) }, send: { [weak self] in self?.send($0) },
                         hidden: { [weak self] command in self.map { $0.hub.hides(command, on: $0.id) } ?? false })
    }

    /// A menu item or a button. Restart, Shut down, Log out and Force quit ask first.
    func send(_ command: LabCommand) {
        var appName: String?
        if case .forceQuitApp(let bundleID) = command { appName = apps.first { $0.bundleID == bundleID }?.name }
        let recording = tile?.recorded == true ? LabConsoleRules.clock(ms: fleet.clockMs) : nil
        if let ask = LabConfirmRules.confirm(command, machine: name, appName: appName, recording: recording,
                                             recordedCount: fleet.recordedTiles.count) {
            confirm = ask
        } else {
            Task { await perform(command) }
        }
    }

    /// The confirm sheet's red button. A recording machine's take is stopped (and saved) first.
    func confirmed(_ ask: LabConfirm) {
        confirm = nil
        if ask.recordingWarning != nil { fleet.logBeforeStopping(ask.command, on: [id]); fleet.stopWithoutAsking() }
        Task { await perform(ask.command) }
    }

    @discardableResult
    func perform(_ command: LabCommand) async -> LabCommandResult {
        switch command {
        case .nightShift(let on): nightShift = on
        case .appearance(let mode): appearance = mode
        case .keepAwake(let on): keepAwake = on
        case .setInputVolume(let level): inputVolume = level
        case .doNotDisturb(let on): doNotDisturb = on
        default: break
        }
        let result: LabCommandResult
        if case .selectDisplay(let display) = command, let tile { result = await fleet.selectDisplay(display, on: tile) }
        else { result = await hub.run(command, on: id) }
        if let apps = result.apps { self.apps = apps }
        if let outputs = result.outputs { self.outputs = outputs }
        guard result.ok else {
            failed(command, result)
            return result
        }
        switch command {
        case .getClipboard:
            if let text = result.text, !text.isEmpty {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                say("Copied \(name)\u{2019}s clipboard to this Mac.")
            } else {
                say("\(name)\u{2019}s clipboard has no text.")
            }
        case .setClipboard: say("Your clipboard is now on \(name).")
        case .askPermission(let p): say(LabAskRules.words(result, permission: p, name: name, family: hub.family(for: id)))
        case .setAudioOutput: await perform(.listAudioOutputs)
        case .openApp, .quitApp, .forceQuitApp, .hideOtherApps: await refreshApps()
        default: break
        }
        return result
    }

    private func failed(_ command: LabCommand, _ result: LabCommandResult) {
        switch command {
        case .nightShift: nightShift = nil
        case .appearance: appearance = nil
        case .keepAwake: keepAwake = nil
        case .setInputVolume: inputVolume = nil
        case .doNotDisturb(let on): doNotDisturb = !on
        default: break
        }
        say(result.reason ?? "\(name) could not do that.", failed: true)
        let missing = hub.missingPermissions(for: id)
        if let p = LabAskRules.permission(refusing: command, code: result.code, missing: missing) {
            toast?.ask = LabToast.Ask(machineID: id, machine: name, permission: p)
        }
    }

    func say(_ text: String, failed: Bool = false) { toast = LabToast(text: text, failed: failed) }

    /// A new `device.info` is the truth again.
    func reported() { nightShift = nil; appearance = nil; keepAwake = nil; inputVolume = nil }

    /// Quietly nothing on a machine that cannot list its apps.
    func refreshApps() async {
        guard blocked(.listApps) == nil else { apps = []; return }
        let result = await hub.run(.listApps, on: id)
        if result.ok { apps = result.apps ?? [] }
    }

    func loadOutputs() async {
        guard blocked(.listAudioOutputs) == nil else { outputs = []; return }
        await perform(.listAudioOutputs)
    }

    func sendClipboard() {
        let text = NSPasteboard.general.string(forType: .string)
        if let why = LabSendRules.clipboardBlockReason(text) { say(why, failed: true); return }
        send(.setClipboard(text ?? ""))
    }
}
