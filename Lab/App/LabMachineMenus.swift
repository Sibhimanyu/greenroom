//
//  LabMachineMenus.swift
//
//  The machine controls as views: the items of the Power, Apps and Input menus (they take a `LabCommandTarget`, so the grid
//  can use them for one machine or many), the Sound and Display popovers, the confirm sheet, the Open app and Open URL
//  sheets, the toast and the toolbar's icon-over-word label.
//
import SwiftUI

/// Where a menu's choices go: why one cannot run now (nil: it can), and running it.
struct LabCommandTarget {
    var blocked: (LabCommand) -> String?
    var send: (LabCommand) -> Void

    /// The reason to fade a whole menu with, nil while any of these can run.
    func allBlocked(_ commands: [LabCommand]) -> String? {
        let reasons = commands.map(blocked)
        return reasons.contains(nil) ? nil : reasons.first ?? nil
    }
}

struct LabCommandButton: View {
    let title: String
    var symbol: String?
    let command: LabCommand
    let target: LabCommandTarget

    var body: some View {
        let why = target.blocked(command)
        Button { target.send(command) } label: {
            if let symbol { Label(title, systemImage: symbol) } else { Text(title) }
        }
        .disabled(why != nil).help(why ?? title)
    }
}

/// Under a menu with faded items: what they are waiting for, once.
private struct LabBlockedFooter: View {
    let commands: [LabCommand]
    let target: LabCommandTarget

    var body: some View {
        if let why = commands.lazy.compactMap(target.blocked).first { Text(why) }
    }
}

// MARK: Power

struct LabPowerMenuItems: View {
    static let commands: [LabCommand] = [.lock, .displaySleep, .sleep, .restart, .logOut, .shutDown, .keepAwake(true)]
    let target: LabCommandTarget
    let keepAwake: Bool

    var body: some View {
        LabCommandButton(title: "Lock screen", symbol: "lock", command: .lock, target: target)
        LabCommandButton(title: "Sleep display", symbol: "display", command: .displaySleep, target: target)
        LabCommandButton(title: "Sleep", symbol: "moon", command: .sleep, target: target)
        Divider()
        LabCommandButton(title: "Restart\u{2026}", symbol: "arrow.clockwise", command: .restart, target: target)
        LabCommandButton(title: "Log out\u{2026}", symbol: "rectangle.portrait.and.arrow.right", command: .logOut, target: target)
        LabCommandButton(title: "Shut down\u{2026}", symbol: "power", command: .shutDown, target: target)
        Divider()
        Toggle("Keep awake during session", isOn: Binding(get: { keepAwake }, set: { target.send(.keepAwake($0)) }))
            .disabled(target.blocked(.keepAwake(true)) != nil)
        LabBlockedFooter(commands: Self.commands, target: target)
    }
}

// MARK: Apps

struct LabAppMenuItems: View {
    static let commands: [LabCommand] = [.openApp(bundleID: ""), .openURL(""), .hideOtherApps(), .listApps, .quitApp(bundleID: ""),
                                         .forceQuitApp(bundleID: "")]
    let target: LabCommandTarget
    let apps: [LabAppInfo]
    let openApp: () -> Void
    let openURL: () -> Void
    let refresh: () -> Void

    var body: some View {
        Button("Open app\u{2026}", action: openApp).disabled(target.blocked(.openApp(bundleID: "")) != nil)
        Button("Open URL\u{2026}", action: openURL).disabled(target.blocked(.openURL("")) != nil)
        LabCommandButton(title: "Hide other apps", command: .hideOtherApps(), target: target)
        Divider()
        ForEach(apps.filter { $0.bundleID != nil }, id: \.pid) { app in
            Menu(app.name) {
                LabCommandButton(title: "Quit", command: .quitApp(bundleID: app.bundleID ?? ""), target: target)
                LabCommandButton(title: "Force quit\u{2026}", command: .forceQuitApp(bundleID: app.bundleID ?? ""), target: target)
            }
        }
        Button("Refresh list", action: refresh).disabled(target.blocked(.listApps) != nil)
        LabBlockedFooter(commands: Self.commands, target: target)
    }
}

/// Type text and the clipboard, under the Send keys menu's chords.
struct LabInputMenuItems: View {
    let target: LabCommandTarget
    let typeText: () -> Void
    let sendClipboard: () -> Void

    var body: some View {
        Button("Type text\u{2026}", action: typeText)
        Button("Send clipboard", action: sendClipboard).disabled(target.blocked(.setClipboard("")) != nil)
        LabCommandButton(title: "Get clipboard", command: .getClipboard, target: target)
        LabBlockedFooter(commands: [.setClipboard(""), .getClipboard], target: target)
    }
}

// MARK: Popovers

private struct LabPopoverHeading: View {
    let title: String
    var body: some View {
        Text(title.uppercased()).font(.system(size: 10.5, weight: .semibold, design: .monospaced)).tracking(0.8)
            .foregroundStyle(Brand.text)
    }
}

private func quietLine(_ text: String) -> some View {
    Text(text).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
}

/// Output volume and mute, the output device, input volume and Do Not Disturb.
struct LabSoundPopover: View {
    @ObservedObject var tile: LabTile
    let fleet: LabControlRoomModel
    @ObservedObject var controls: LabMachineControls
    @State private var input: Double?

    var body: some View {
        let target = controls.target
        let reported = controls.inputVolume ?? controls.hub.info(for: tile.id)?.inputVolume
        VStack(alignment: .leading, spacing: 0) {
            LabLevelsView(tile: tile, model: fleet, parts: [.volume])
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                LabPopoverHeading(title: "Output device")
                if let why = target.blocked(.listAudioOutputs) { quietLine(why) }
                else if controls.outputs.isEmpty { quietLine("Asking \(tile.label)\u{2026}") }
                ForEach(controls.outputs, id: \.id) { output in
                    let why = target.blocked(.setAudioOutput(id: output.id))
                    Button { target.send(.setAudioOutput(id: output.id)) } label: {
                        Label(output.name, systemImage: output.current ? "checkmark.circle.fill" : "circle").font(.system(size: 12))
                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).unavailable(because: why).accessibilityAddTraits(output.current ? .isSelected : [])
                }
                LabPopoverHeading(title: "Input volume").padding(.top, 4)
                let inputWhy = target.blocked(.setInputVolume(0))
                    ?? (reported == nil ? "Not available: its microphone has no volume control." : nil)
                Slider(value: Binding(get: { input ?? reported ?? 0 }, set: { input = $0 }), in: 0...1) { editing in
                    if !editing, let level = input { input = nil; target.send(.setInputVolume(level)) }
                }
                .disabled(inputWhy != nil).accessibilityLabel("Input volume of \(tile.label)")
                if let inputWhy { quietLine(inputWhy) }
                LabPopoverHeading(title: "Focus").padding(.top, 4)
                let focusWhy = target.blocked(.doNotDisturb(true))
                Toggle("Do Not Disturb", isOn: Binding(get: { controls.doNotDisturb }, set: { target.send(.doNotDisturb($0)) }))
                    .toggleStyle(.switch).controlSize(.small).disabled(focusWhy != nil)
                if let focusWhy {
                    quietLine(tile.isConnected ? "Needs two Shortcuts on \(tile.label): Greenroom Lab Focus On / Off" : focusWhy)
                }
            }
            .padding(14)
        }
        .tint(Brand.green)
        .frame(width: 260, alignment: .leading)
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
        let nightWhy = target.blocked(.nightShift(true))
        let appearanceWhy = target.blocked(.appearance(.dark))
        VStack(alignment: .leading, spacing: 0) {
            LabLevelsView(tile: tile, model: fleet, parts: [.brightness])
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Night Shift", isOn: Binding(get: { controls.nightShift ?? info?.nightShift ?? false },
                                                    set: { target.send(.nightShift($0)) }))
                    .toggleStyle(.switch).controlSize(.small).disabled(nightWhy != nil)
                Picker("Appearance", selection: Binding(
                    get: { controls.appearance ?? info?.appearance.flatMap(LabAppearance.init(rawValue:)) ?? .light },
                    set: { target.send(.appearance($0)) })) {
                        Text("Light").tag(LabAppearance.light)
                        Text("Dark").tag(LabAppearance.dark)
                    }
                    .pickerStyle(.segmented).disabled(appearanceWhy != nil)
                if let why = nightWhy ?? appearanceWhy { quietLine(why) }
                if LabDisplayRules.showsPicker(displays) {
                    let why = target.blocked(.selectDisplay(id: 0))
                    Text("Display")
                    Picker("Display", selection: Binding(
                        get: { LabDisplayRules.selected(fleet.chosenDisplays[tile.id] ?? info?.capturedDisplay, in: displays) ?? 0 },
                        set: { target.send(.selectDisplay(id: $0)) })) {
                            ForEach(displays) { Text($0.menuTitle).tag($0.id) }
                        }
                        .labelsHidden().disabled(why != nil)
                    if let why { quietLine(why) }
                }
            }
            .font(.system(size: 12))
            .padding(14)
        }
        .tint(Brand.green)
        .frame(width: 260, alignment: .leading)
    }
}

// MARK: Sheets

struct LabConfirmSheet: View {
    let ask: LabConfirm
    let cancel: () -> Void
    let confirm: () -> Void
    @State private var stopRecording = false

    var body: some View {
        VStack(spacing: 12) {
            Text(ask.title).font(.system(size: 17, weight: .bold)).multilineTextAlignment(.center)
            Text(ask.message).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
            if let warning = ask.recordingWarning {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(Color.labAmber).accessibilityHidden(true)
                    Text(warning).foregroundStyle(Color.labAmberText).fixedSize(horizontal: false, vertical: true)
                }
                .font(.system(size: 12.5)).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(.quinary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Toggle(ask.recordingBox ?? "Stop the recording", isOn: $stopRecording).toggleStyle(.checkbox)
            }
            HStack {
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button(ask.button, role: .destructive, action: confirm).buttonStyle(.borderedProminent).tint(.red)
                    .unavailable(because: ask.recordingWarning != nil && !stopRecording ? "Tick the box above first." : nil)
            }
            .padding(.top, 4)
        }
        .padding(22).frame(width: 420)
    }
}

/// Open app: a bundle identifier, typed or picked from what is running there.
struct LabOpenAppSheet: View {
    let machine: String
    let apps: [LabAppInfo]
    let open: (String) -> Void
    let done: () -> Void
    @State private var bundleID = ""

    var body: some View {
        let id = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        let why = id.isEmpty ? "Type a bundle identifier, or pick a running app." : nil
        VStack(alignment: .leading, spacing: 12) {
            Text("Open an app on \(machine)").font(.system(size: 17, weight: .bold))
            Text("By its bundle identifier, for example com.apple.Safari.").font(.callout).foregroundStyle(.secondary)
            HStack {
                TextField("Bundle identifier", text: $bundleID).textFieldStyle(.greenroom).accessibilityLabel("Bundle identifier")
                Menu("Running") {
                    ForEach(apps.filter { $0.bundleID != nil }, id: \.pid) { app in
                        Button(app.name) { bundleID = app.bundleID ?? "" }
                    }
                }
                .fixedSize().disabled(apps.isEmpty)
            }
            HStack {
                Spacer()
                Button("Cancel", action: done).keyboardShortcut(.cancelAction)
                Button("Open") { open(id); done() }.buttonStyle(.borderedProminent).tint(Brand.buttonFill)
                    .keyboardShortcut(.defaultAction).unavailable(because: why)
            }
        }
        .padding(22).frame(width: 440)
    }
}

struct LabOpenURLSheet: View {
    let machine: String
    let open: (String) -> Void
    let done: () -> Void
    @State private var text = ""

    var body: some View {
        let url = LabSendRules.url(text)
        VStack(alignment: .leading, spacing: 12) {
            Text("Open a page on \(machine)").font(.system(size: 17, weight: .bold))
            TextField("https://example.com", text: $text).textFieldStyle(.greenroom).accessibilityLabel("Web address")
            HStack {
                Spacer()
                Button("Cancel", action: done).keyboardShortcut(.cancelAction)
                Button("Open") { if let url { open(url); done() } }.buttonStyle(.borderedProminent).tint(Brand.buttonFill)
                    .keyboardShortcut(.defaultAction).unavailable(because: url == nil ? "Type a web address (http or https)." : nil)
            }
        }
        .padding(22).frame(width: 440)
    }
}

// MARK: Small parts

struct LabToastView: View {
    let toast: LabToast

    var body: some View {
        Label {
            Text(toast.text).lineLimit(3).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: toast.failed ? "exclamationmark.triangle" : "checkmark.circle")
                .foregroundStyle(toast.failed ? Color.labAmber : Brand.text)
        }
        .font(.system(size: 12.5))
        .padding(.horizontal, 14).padding(.vertical, 8)
        .greenroomGlass(in: Capsule())
    }
}

/// A toolbar item as the mockup has it: the icon over its word.
struct LabToolLabelStyle: LabelStyle {
    /// A narrow window keeps the icons alone, so nothing falls into the toolbar's overflow menu.
    var compact = false

    func makeBody(configuration: Configuration) -> some View {
        if compact {
            configuration.icon
        } else {
            VStack(spacing: 1) {
                configuration.icon.font(.system(size: 13)).frame(height: 15)
                configuration.title.font(.system(size: 9.5)).lineLimit(1).fixedSize()
            }
            .frame(minWidth: 34)
        }
    }
}
