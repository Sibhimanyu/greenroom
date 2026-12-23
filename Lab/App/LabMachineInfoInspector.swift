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
                if needsUpdate { updateCard }
                section("System") {
                    HStack(spacing: 4) {
                        LabOSGlyph(family: device.family).foregroundStyle(.secondary)
                        Text(device.short).font(.system(size: 12, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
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
                    Fact("Round trip", tile.roundTripMs.map { "\($0) ms" }, mono: true),
                ])
                if let report = status?.network {
                    section("Wi-Fi") {
                        LabWifiSection(machine: tile.label, report: report, blocked: model.hub.networkBlockReason(for: tile.id),
                                       send: { model.hub.requestNetwork($0, on: tile.id) }, pick: { pick = LabSwitchPick(ssid: $0) })
                    }
                }
                if !displays.isEmpty {
                    section("Displays") { ForEach(displays) { quiet($0.menuTitle) } }
                }
                section("Agent") {
                    if let version = model.hub.paired.first(where: { $0.id == tile.id })?.agentVersion { row("Version", version, mono: true) }
                    if !needsUpdate { LabUpdateRow(display: model.hub.updateDisplay(for: tile.id), deviceName: tile.label) { fleet.update(tile) } }
                }
                section("Permissions") { permissions(status?.permissions) }
                if tile.isConnected && !needsUpdate { section("Apps running") { appList } }
                section("Notes") {
                    if tile.recorded { LabNoteField(fleet: fleet, device: tile.id, prompt: "Add a note about \(tile.label)\u{2026}") }
                    let notes = fleet.notes(about: tile)
                    if notes.isEmpty && !tile.recorded { quiet("Record this machine to write notes about it.") }
                    ForEach(notes) { n in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(n.offsetLabel).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                            if let mark = fleet.takeMarks[n.id] {
                                Image(systemName: mark.tag.symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(mark.tag.color)
                                    .accessibilityHidden(true)
                            }
                            Text(fleet.takeMarks[n.id]?.line(n.text) ?? n.text).font(.system(size: 12))
                        }
                    }
                }
                section("Recent clicks") {
                    LabClickMap(clicks: tile.recentClicks, aspect: tile.screenAspect)
                }
                section("Gaze (Experimental)") {
                    quiet(LabGazeText.status(tile.gaze, machine: tile.label) ?? "Not calibrated.")
                    HStack(spacing: 8) {
                        Button(tile.gaze.isReady ? "Recalibrate" : "Calibrate gaze") { fleet.calibrateGaze(on: tile) }
                            .controlSize(.small).unavailable(because: fleet.gazeBlockReason(for: tile))
                        if tile.gaze.isActive { Button("Turn off") { fleet.stopGaze(on: tile) }.controlSize(.small) }
                    }
                }
                if !tile.annotation.marks.isEmpty {
                    HStack(spacing: 8) {
                        quiet("Marks are on its screen")
                        link("Clear") { fleet.clearMarks(on: tile) }
                    }
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityLabel("Inspector for \(tile.label)")
        .sheet(item: $pick) { picked in
            LabSwitchSheet(machine: tile.label, ssid: picked.ssid, cancel: { pick = nil }, confirm: {
                pick = nil
                controls.say(LabNetworkRules.switching(machine: tile.label, ssid: picked.ssid))
                model.hub.requestNetwork(.switchTo(picked.ssid), on: tile.id)
            })
        }
    }

    // MARK: Update

    /// The one place that says a newer agent is needed, with the button that installs it.
    private var updateCard: some View {
        let display = model.hub.updateDisplay(for: tile.id)
        return VStack(alignment: .leading, spacing: 8) {
            Label(display == .none ? "Some controls are missing" : "Update the agent to see more",
                  systemImage: display == .none ? "info.circle" : "arrow.down.circle")
                .font(.system(size: 12, weight: .semibold))
            quiet(LabInspectorRules.updateWords(machine: tile.label, canUpdate: display != .none))
            LabUpdateRow(display: display, deviceName: tile.label) { fleet.update(tile) }
            // Why Update cannot run now, said here rather than only on a press of a faded button.
            if case let .available(_, _, why?) = display { quiet(why) }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.secondary.opacity(0.2), lineWidth: 1))
    }

    // MARK: Permissions

    /// All allowed is one line. Otherwise what is missing, each with its Ask button.
    @ViewBuilder private func permissions(_ p: HelperPermissions?) -> some View {
        if p != nil {
            let family = model.hub.family(for: tile.id)
            let missing = model.hub.missingPermissions(for: tile.id)
            if missing.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 11)).foregroundStyle(Brand.text).accessibilityHidden(true)
                    Text("All allowed").font(.system(size: 12))
                }
                .help(LabPlatformCopy.permissions(family).map(\.name).joined(separator: ", "))
            } else {
                ForEach(missing, id: \.self) { permission in
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle").font(.system(size: 11)).foregroundStyle(Color.labAmber).accessibilityHidden(true)
                        Text(LabPlatformCopy.off(permission, family)).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    // Only an agent that can ask gets the button; the rest use the set-up window.
                    if controls.blocked(.askPermission(permission)) == nil {
                        LabAskButton(machine: tile.label, permission: permission, why: nil) { controls.send(.askPermission(permission)) }
                    }
                }
                let why = fleet.showSetupBlockReason(for: tile)
                Button(LabDeviceRules.showSetupTitle(name: tile.label)) { fleet.showSetup(on: tile) }
                    .controlSize(.small).unavailable(because: why).help(why ?? "Opens the set-up window on \(tile.label)")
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
                    Text(app.name).font(.system(size: 12)).lineLimit(1)
                    Spacer(minLength: 0)
                    Button("Quit") { controls.send(.quitApp(bundleID: id)) }.controlSize(.small).unavailable(because: why)
                }
                .contextMenu {
                    LabCommandButton(title: "Force quit\u{2026}", command: .forceQuitApp(bundleID: id), target: controls.target)
                }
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
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value).multilineTextAlignment(.trailing).font(.system(size: mono ? 11 : 12, design: mono ? .monospaced : .default))
                .foregroundStyle(.primary)
        }
        .font(.system(size: 12))
        .accessibilityElement(children: .combine)
    }

    private func link(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(.plain).font(.system(size: 11, weight: .semibold)).foregroundStyle(Brand.link)
    }

    private func quiet(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.system(size: 11, weight: .semibold, design: .monospaced)).tracking(0.88).foregroundStyle(Brand.text)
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
                Color(white: 0.09)
                // The menu bar, so the box reads as a screen.
                Color.white.opacity(0.08).frame(height: 8)
                ForEach(Array(recent.enumerated()), id: \.element.id) { i, c in
                    let newest = i == recent.count - 1
                    Circle().fill(Brand.green.opacity(0.4 + 0.6 * Double(i + 1) / Double(recent.count)))
                        .frame(width: 8, height: 8)
                        .overlay { if newest { Circle().strokeBorder(.white.opacity(0.9), lineWidth: 1.5).frame(width: 14, height: 14) } }
                        .position(x: c.x * g.size.width, y: c.y * g.size.height)
                }
                if recent.isEmpty {
                    Text("No clicks yet").font(.system(size: 11)).foregroundStyle(.white.opacity(0.6))
                        .frame(width: g.size.width, height: g.size.height)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
        }
        .aspectRatio(aspect > 0 ? aspect : 16.0 / 9, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(recent.isEmpty ? "No clicks yet" : "\(recent.count) recent clicks on a map of the screen")
    }
}
