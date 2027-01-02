//
//  LabMachineInfoInspector.swift
//
//  The machine window's inspector (⌥⌘I): what the machine says about itself, its permissions, running apps, notes, recent
//  clicks and gaze. What was not reported is left out. What an older agent cannot do is one row with Update, not an error
//  in every section (`LabInspectorRules`).
//
import SwiftUI

struct LabInspector: View {
    @ObservedObject var model: LabModel
    @ObservedObject var fleet: LabControlRoomModel
    @ObservedObject var tile: LabTile
    @ObservedObject var controls: LabMachineControls
    @State private var pick: LabSwitchPick?

    var body: some View {
        let status = model.hub.statuses[tile.id]
        let info = status?.info
        let facts = LabMachineInfoRules.facts(tile.facts, info: info, holder: status?.holder)
        let displays = LabMachineInfoRules.displays(info?.displays)
        let needsUpdate = LabInspectorRules.needsUpdate(connected: tile.isConnected, linked: status?.linked == true,
                                                        canListApps: model.hub.capabilities(for: tile.id).supports(.listApps))
        let device = model.hub.deviceLabel(for: tile.id, model: facts.model)
        let stored = model.hub.paired.first { $0.id == tile.id }
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if !tile.isConnected { quiet("\(tile.label) is not connected. This is what it last said.") }
                if needsUpdate && model.hub.offers(.update, on: tile.id) { updateCard }
                if !model.hub.offers(.control, on: tile.id) { quiet(LabThisMac.why) }
                section("System") {
                    HStack(spacing: 4) {
                        LabOSGlyph(family: device.family).foregroundStyle(LabColor.muted)
                        Text(device.short).font(.lab(.small, .semibold)).fixedSize(horizontal: false, vertical: true)
                    }
                    rows([
                        Fact("Model", facts.model ?? stored?.modelName),
                        Fact("Chip and memory", LabMachineInfoRules.chipLine(chip: info?.chip ?? stored?.chip, memoryBytes: info?.memoryBytes)),
                        Fact("System", LabDeviceLabelRules.systemLine(system: status?.system ?? stored?.os ?? "",
                                                                      osVersion: info?.osVersion ?? stored?.osVersion)),
                        Fact("Disk free", LabMachineInfoRules.diskLine(free: info?.diskFreeBytes, total: info?.diskTotalBytes)),
                    ])
                }
                factSection(title: "Power and network", [
                    Fact("Battery", LabMachineInfoRules.batteryLine(percent: facts.batteryPercent, charging: info?.charging, onAC: info?.onAC)),
                    Fact(status?.network == nil ? "Wi-Fi" : "Wi-Fi signal", tile.silentSeconds != nil ? nil : LabMachineInfoRules.wifiLine(info?.wifi) ?? facts.wifi?.capitalized),
                ] + soundFacts)
                if tile.isConnected { quiet(LabSoundDelayRules.detailsNote) }
                if let report = status?.network, model.hub.offers(.wifi, on: tile.id) {
                    section("Wi-Fi") {
                        LabWifiSection(machine: tile.label, report: report, blocked: model.hub.networkBlockReason(for: tile.id),
                                       send: { model.hub.requestNetwork($0, on: tile.id) }, pick: { pick = LabSwitchPick(ssid: $0) })
                    }
                }
                if !displays.isEmpty {
                    section("Displays") { ForEach(displays) { quiet($0.menuTitle) } }
                }
                // This Mac's agent is the one inside Lab: no version to keep up.
                if model.hub.offers(.update, on: tile.id) {
                    section("Agent") {
                        if let version = model.hub.paired.first(where: { $0.id == tile.id })?.agentVersion { row("Version", version, mono: true) }
                        if !needsUpdate { LabUpdateRow(display: model.hub.updateDisplay(for: tile.id), deviceName: tile.label) { fleet.update(tile) } }
                    }
                }
                section("Permissions") { permissions(status?.permissions) }
                if tile.isConnected && !needsUpdate && model.hub.offers(.quitApps, on: tile.id) { section("Apps running") { appList } }
                section("Notes") {
                    if tile.recorded { LabNoteField(fleet: fleet, device: tile.id, prompt: "Add a note about \(tile.label)\u{2026}") }
                    let notes = fleet.notes(about: tile)
                    if notes.isEmpty && !tile.recorded { quiet("Record this machine to write notes about it.") }
                    ForEach(notes) { n in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(n.offsetLabel).font(.lab(.small)).monospacedDigit().foregroundStyle(LabColor.muted)
                            if let mark = fleet.takeMarks[n.id] {
                                Image(systemName: mark.tag.symbol).labIcon(11, .semibold).foregroundStyle(mark.tag.color)
                                    .accessibilityHidden(true)
                            }
                            Text(fleet.takeMarks[n.id]?.line(n.text) ?? n.text).font(.lab(.small))
                        }
                        .padding(.horizontal, 12).padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading)
                        .labCard(corner: LabRadius.note)
                    }
                }
                section("Recent clicks") {
                    LabClickMap(clicks: tile.recentClicks, aspect: tile.screenAspect)
                }
                section("Gaze (Experimental)") {
                    quiet(LabGazeText.status(tile.gaze, machine: tile.label) ?? "Not calibrated.")
                    HStack(spacing: 8) {
                        Button(tile.gaze.isReady ? "Recalibrate" : "Calibrate gaze") { fleet.calibrateGaze(on: tile) }
                            .buttonStyle(.labPill(.quiet, .small)).unavailable(because: fleet.calibrationBlockReason(for: tile))
                        if tile.gaze.isActive { Button("Turn off") { fleet.stopGaze(on: tile) }.buttonStyle(.labPill(.quiet, .small)) }
                    }
                }
                if !tile.annotation.marks.isEmpty {
                    HStack(spacing: 8) {
                        quiet("Marks are on its screen")
                        link("Clear") { fleet.clearMarks(on: tile) }
                    }
                }
            }
            .padding(.horizontal, 22).padding(.vertical, 20).frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(LabColor.surface)
        .accessibilityLabel("Inspector for \(tile.label)")
        .sheet(item: $pick) { picked in
            LabSwitchSheet(machine: tile.label, ssid: picked.ssid, cancel: { pick = nil }, confirm: {
                pick = nil
                controls.say(LabNetworkRules.switching(machine: tile.label, ssid: picked.ssid))
                model.hub.requestNetwork(.switchTo(picked.ssid), on: tile.id)
            })
        }
    }

    /// The delay in numbers (CR50), with the website's words.
    private var soundFacts: [Fact] {
        guard tile.isConnected else { return [] }
        func words(_ ms: Int?) -> String { ms.map { "\($0) ms" } ?? "Not measured yet" }
        return [Fact("Sound buffer", words(model.fleet.soundBufferMs(of: tile)), mono: true), Fact("Round trip", words(tile.roundTripMs), mono: true)]
            + (model.fleet.soundDelayMs(of: tile).map { [Fact("Sound delay", "about \($0) ms", mono: true)] } ?? [])
    }

    // MARK: Update

    /// The one place that says a newer agent is needed, with the button that installs it.
    private var updateCard: some View {
        let display = model.hub.updateDisplay(for: tile.id)
        return VStack(alignment: .leading, spacing: 8) {
            Label(display == .none ? "Some controls are missing" : "Update the agent to see more",
                  systemImage: display == .none ? "info.circle" : "arrow.down.circle")
                .font(.lab(.small, .semibold))
            quiet(LabInspectorRules.updateWords(machine: tile.label, canUpdate: display != .none))
            LabUpdateRow(display: display, deviceName: tile.label) { fleet.update(tile) }
            // Why Update cannot run now, said here rather than only on a press of a faded button.
            if case let .available(_, _, why?) = display { quiet(why) }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .labCard(corner: LabRadius.note)
    }

    // MARK: Permissions

    /// All allowed is one line. Otherwise what is missing, each with its Ask button.
    @ViewBuilder private func permissions(_ p: HelperPermissions?) -> some View {
        if p != nil {
            let family = model.hub.family(for: tile.id)
            let missing = model.hub.missingPermissions(for: tile.id)
            if missing.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").labIcon(12).foregroundStyle(LabColor.liveText).accessibilityHidden(true)
                    Text("All allowed").font(.lab(.small))
                }
                .help(LabPlatformCopy.permissions(family).map(\.name).joined(separator: ", "))
            } else {
                ForEach(missing, id: \.self) { permission in
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle").labIcon(12).foregroundStyle(LabColor.amber).accessibilityHidden(true)
                        Text(LabPlatformCopy.off(permission, family)).font(.lab(.small)).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    // Only an agent that can ask gets the button; the rest use the set-up window.
                    if controls.blocked(.askPermission(permission)) == nil {
                        LabAskButton(machine: tile.label, permission: permission, why: nil) { controls.send(.askPermission(permission)) }
                    }
                }
                let why = fleet.showSetupBlockReason(for: tile)
                Button(LabDeviceRules.showSetupTitle(name: tile.label)) { fleet.showSetup(on: tile) }
                    .buttonStyle(.labPill(.quiet, .small)).unavailable(because: why).help(why ?? "Opens the set-up window on \(tile.label)")
            }
        } else { quiet("Not reported yet.") }
    }

    // MARK: Apps

    @ViewBuilder private var appList: some View {
        if let why = controls.blocked(.listApps) { quiet(why) }
        else {
            if controls.apps.isEmpty { quiet("No apps to show.") }
            ForEach(controls.apps, id: \.pid) { app in
                let id = app.bundleID ?? ""
                let why = app.bundleID == nil ? "\(app.name) cannot be asked to quit." : controls.blocked(.quitApp(bundleID: id))
                HStack(spacing: 8) {
                    Text(app.name).font(.lab(.small)).lineLimit(1)
                    Spacer(minLength: 0)
                    Button("Quit") { controls.send(.quitApp(bundleID: id)) }.buttonStyle(.labPill(.quiet, .mini)).unavailable(because: why)
                }
                .labContextMenu(name: app.name) { controls.target.row("Force quit\u{2026}", .forceQuitApp(bundleID: id)) }
            }
            link("Refresh") { Task { await controls.refreshApps() } }
        }
    }

    // MARK: Parts

    private struct Fact {
        let title: String
        let value: String?
        var mono = false
        init(_ title: String, _ value: String?, mono: Bool = false) { self.title = title; self.value = value; self.mono = mono }
    }

    /// A section of the reported facts; nothing reported, no section.
    @ViewBuilder private func factSection(title: String, _ all: [Fact]) -> some View {
        if all.contains(where: { $0.value != nil }) { section(title) { rows(all) } }
    }

    private func rows(_ all: [Fact]) -> some View {
        ForEach(all.filter { $0.value != nil }, id: \.title) { row($0.title, $0.value ?? "", mono: $0.mono) }
    }

    private func row(_ title: String, _ value: String, mono: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(LabColor.muted)
            Spacer(minLength: 8)
            Text(value).multilineTextAlignment(.trailing).font(.lab(.small, .semibold)).monospacedDigit()
        }
        .font(.lab(.small))
        .accessibilityElement(children: .combine)
    }

    private func link(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(.plain).labLink(.small)
    }

    private func quiet(_ text: String) -> some View {
        Text(text).font(.lab(.small)).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).labHeading(.heading)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }
}

/// Where the tester clicked, on a small dark picture of their screen. The newest is ringed.
struct LabClickMap: View {
    let clicks: [LabClickDot]
    let aspect: CGFloat

    var body: some View {
        let recent = Array(clicks.suffix(12))
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                LabColor.stageDark
                // The menu bar, so the box reads as a screen.
                LabColor.onAct.opacity(0.1).frame(height: 8)
                ForEach(Array(recent.enumerated()), id: \.element.id) { i, c in
                    let newest = i == recent.count - 1
                    Circle().fill(LabColor.live.opacity(0.4 + 0.6 * Double(i + 1) / Double(recent.count)))
                        .frame(width: 8, height: 8)
                        .overlay { if newest { Circle().strokeBorder(LabColor.onAct.opacity(0.9), lineWidth: 1.5).frame(width: 14, height: 14) } }
                        .position(x: c.x * g.size.width, y: c.y * g.size.height)
                }
                if recent.isEmpty {
                    Text("No clicks yet").font(.lab(.caption)).foregroundStyle(LabColor.onAct.opacity(0.7))
                        .frame(width: g.size.width, height: g.size.height)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: LabRadius.thumb, style: .continuous))
        }
        .aspectRatio(aspect > 0 ? aspect : 16.0 / 9, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(recent.isEmpty ? "No clicks yet" : "\(recent.count) recent clicks on a map of the screen")
    }
}
