//
//  LabMachineMenus.swift
//
//  The machine controls as views: the Sound and Display cards, the confirm sheet, the Open app and Open URL sheets and
//  the toast. The menu rows are in LabMenuItems.swift.
//
import SwiftUI

// MARK: Cards

private struct LabPopoverHeading: View {
    let title: String
    var body: some View {
        Text(title).font(.lab(.small, .semibold)).accessibilityAddTraits(.isHeader)
    }
}

private func quietLine(_ text: String) -> some View {
    Text(text).font(.lab(.caption)).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
}

/// Output volume and mute, Bluetooth, the output device, input volume and Do Not Disturb.
struct LabSoundPopover: View {
    @ObservedObject var tile: LabTile
    let fleet: LabControlRoomModel
    @ObservedObject var controls: LabMachineControls
    @State private var input: Double?

    var body: some View {
        let target = controls.target
        let reported = controls.inputVolume ?? controls.hub.info(for: tile.id)?.inputVolume
        VStack(alignment: .leading, spacing: 0) {
            LabLevelsView(tile: tile, model: fleet, parts: [.volume, .bluetooth])
            let outputs = !target.hidden(.listAudioOutputs)
            let inputs = !target.hidden(.setInputVolume(0))
            let focus = !target.hidden(.doNotDisturb(true))
            if outputs || inputs || focus {
                Divider()
                VStack(alignment: .leading, spacing: 8) {
                    if outputs {
                        LabPopoverHeading(title: "Output device")
                        if let why = target.blocked(.listAudioOutputs) { quietLine(why) }
                        else if controls.outputs.isEmpty { quietLine("Asking \(tile.label)\u{2026}") }
                        ForEach(controls.outputs, id: \.id) { output in
                            let why = target.blocked(.setAudioOutput(id: output.id))
                            Button { target.send(.setAudioOutput(id: output.id)) } label: {
                                Label(output.name, systemImage: output.current ? "checkmark.circle.fill" : "circle").font(.lab(.small))
                                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).unavailable(because: why).accessibilityAddTraits(output.current ? .isSelected : [])
                        }
                    }
                    if inputs {
                        LabPopoverHeading(title: "Input volume").padding(.top, 4)
                        let inputWhy = target.blocked(.setInputVolume(0))
                            ?? (reported == nil ? "Not available: its microphone has no volume control." : nil)
                        Slider(value: Binding(get: { input ?? reported ?? 0 }, set: { input = $0 }), in: 0...1) { editing in
                            if !editing, let level = input { input = nil; target.send(.setInputVolume(level)) }
                        }
                        .disabled(inputWhy != nil).accessibilityLabel("Input volume of \(tile.label)")
                        if let inputWhy { quietLine(inputWhy) }
                    }
                    if focus {
                        LabPopoverHeading(title: "Focus").padding(.top, 4)
                        let focusWhy = target.blocked(.doNotDisturb(true))
                        Toggle("Do Not Disturb", isOn: Binding(get: { controls.doNotDisturb }, set: { target.send(.doNotDisturb($0)) }))
                            .toggleStyle(.labSwitch).font(.lab(.small)).disabled(focusWhy != nil)
                        if let focusWhy {
                            quietLine(tile.isConnected ? "Needs two Shortcuts on \(tile.label): Greenroom Lab Focus On / Off" : focusWhy)
                        }
                    }
                }
                .padding(16)
            }
        }
        .frame(width: 290, alignment: .leading)
        .labPopover()
        .task { await controls.loadOutputs() }
    }
}

/// Brightness, Night Shift, light or dark, and which screen is shown.
struct LabDisplayPopover: View {
    @ObservedObject var tile: LabTile
    @ObservedObject var fleet: LabControlRoomModel
    @ObservedObject var controls: LabMachineControls

    var body: some View {
        let target = controls.target
        let info = controls.hub.info(for: tile.id)
        let displays = LabMachineInfoRules.displays(info?.displays)
        let night = !target.hidden(.nightShift(true))
        let appearance = !target.hidden(.appearance(.dark))
        let nightWhy = night ? target.blocked(.nightShift(true)) : nil
        let appearanceWhy = appearance ? target.blocked(.appearance(.dark)) : nil
        VStack(alignment: .leading, spacing: 0) {
            LabLevelsView(tile: tile, model: fleet, parts: [.brightness])
            let picks = LabDisplayRules.showsPicker(displays) && !target.hidden(.selectDisplay(id: 0))
            if night || appearance || picks {
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    if night {
                        Toggle(LabPlatformCopy.nightShiftTitle(controls.hub.family(for: tile.id)),
                               isOn: Binding(get: { controls.nightShift ?? info?.nightShift ?? false }, set: { target.send(.nightShift($0)) }))
                            .toggleStyle(.labSwitch).disabled(nightWhy != nil)
                    }
                    if appearance {
                        LabSegmented("Appearance", selection: Binding(
                            get: { controls.appearance ?? info?.appearance.flatMap(LabAppearance.init(rawValue:)) ?? .light },
                            set: { target.send(.appearance($0)) }), options: [LabAppearance.light, .dark], size: .small) {
                                Text($0 == .light ? "Light" : "Dark")
                            }
                            .fullWidth().disabled(appearanceWhy != nil).opacity(appearanceWhy == nil ? 1 : 0.45)
                    }
                    if let why = nightWhy ?? appearanceWhy { quietLine(why) }
                    if picks {
                        let why = target.blocked(.selectDisplay(id: 0))
                        let shown = LabDisplayRules.selected(fleet.chosenDisplays[tile.id] ?? info?.capturedDisplay, in: displays) ?? 0
                        Text("Display")
                        ForEach(displays) { display in
                            Button { target.send(.selectDisplay(id: display.id)) } label: {
                                Label(display.menuTitle, systemImage: display.id == shown ? "checkmark.circle.fill" : "circle")
                                    .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).unavailable(because: why).accessibilityAddTraits(display.id == shown ? .isSelected : [])
                        }
                        if let why { quietLine(why) }
                    }
                }
                .font(.lab(.small))
                .padding(16)
            }
        }
        .frame(width: 290, alignment: .leading)
        .labPopover()
    }
}

// MARK: Sheets

struct LabConfirmSheet: View {
    let ask: LabConfirm
    let cancel: () -> Void
    let confirm: () -> Void
    @State private var stopRecording = false

    var body: some View {
        LabDialog(title: ask.title, message: ask.message) {
            if let warning = ask.recordingWarning {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(LabColor.amber).accessibilityHidden(true)
                    Text(warning).foregroundStyle(LabColor.amber).fixedSize(horizontal: false, vertical: true)
                }
                .font(.lab(.small)).padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(LabColor.amberSoft, in: RoundedRectangle(cornerRadius: LabRadius.note, style: .continuous))
                Toggle(ask.recordingBox ?? "Stop the recording", isOn: $stopRecording).toggleStyle(.labCheck)
            }
        } buttons: {
            Spacer()
            Button("Cancel", action: cancel).buttonStyle(.labPill()).keyboardShortcut(.cancelAction)
            Button(ask.button, role: .destructive, action: confirm).buttonStyle(.labPill(.stop))
                .unavailable(because: ask.recordingWarning != nil && !stopRecording ? "Tick the box above first." : nil)
        }
    }
}

/// Open app: a bundle identifier, typed or picked from what is running there.
struct LabOpenAppSheet: View {
    let machine: String
    let apps: [LabAppInfo]
    var mac = true
    let open: (String) -> Void
    let done: () -> Void
    @State private var bundleID = ""

    var body: some View {
        let id = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        let why = id.isEmpty ? (mac ? "Type a bundle identifier, or pick a running app." : "Type an app id, or pick a running app.") : nil
        LabDialog(title: "Open an app on \(machine)",
                  message: mac ? "By its bundle identifier, for example com.apple.Safari." : "Pick a running app, or type its app id.", width: 460) {
            HStack {
                TextField(mac ? "Bundle identifier" : "App id", text: $bundleID).textFieldStyle(.lab(height: 44)).accessibilityLabel(mac ? "Bundle identifier" : "App id")
                LabMenuButton(name: "Running", rows: {
                    apps.filter { $0.bundleID != nil }.map { app in
                        LabMenuRow(app.name, id: "app-\(app.pid)") { bundleID = app.bundleID ?? "" }
                    }
                }) { LabMenuLabel(title: "Running") }
                .buttonStyle(.labPill(.quiet, .large)).fixedSize().disabled(apps.isEmpty)
            }
        } buttons: {
            Spacer()
            Button("Cancel", action: done).buttonStyle(.labPill()).keyboardShortcut(.cancelAction)
            Button("Open") { open(id); done() }.buttonStyle(.labPill(.main))
                .keyboardShortcut(.defaultAction).unavailable(because: why)
        }
    }
}

struct LabOpenURLSheet: View {
    let machine: String
    let open: (String) -> Void
    let done: () -> Void
    @State private var text = ""

    var body: some View {
        let url = LabSendRules.url(text)
        LabDialog(title: "Open a page on \(machine)", width: 460) {
            TextField("Web address", text: $text, prompt: Text(verbatim: "https://example.com")).textFieldStyle(.lab(height: 44)).accessibilityLabel("Web address")
        } buttons: {
            Spacer()
            Button("Cancel", action: done).buttonStyle(.labPill()).keyboardShortcut(.cancelAction)
            Button("Open") { if let url { open(url); done() } }.buttonStyle(.labPill(.main))
                .keyboardShortcut(.defaultAction).unavailable(because: url == nil ? "Type a web address (http or https)." : nil)
        }
    }
}

// MARK: Small parts

struct LabToastView: View {
    let toast: LabToast
    var ask: ((LabToast.Ask) -> Void)? = nil
    var close: (() -> Void)? = nil
    var hover: ((Bool) -> Void)? = nil

    var body: some View {
        HStack(spacing: 10) {
            message
            if let offer = toast.ask, let ask {
                LabAskButton(machine: offer.machine, permission: offer.permission, why: nil) { ask(offer) }
            }
            if let close { LabNoticeClose(close: close) }
        }
        .labPill()
        .onHover { hover?($0) }
    }

    private var message: some View {
        Label {
            Text(toast.text).lineLimit(3).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: toast.failed ? "exclamationmark.triangle" : "checkmark.circle")
                .foregroundStyle(toast.failed ? LabColor.amber : LabColor.liveText)
        }
    }
}
