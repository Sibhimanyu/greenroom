//
//  LabSidePanel.swift
//
//  The session's side panel (docs/specs/lab-crew.md CR47): Crew, Test, Heatmap, Laptop, one open at a time. The same
//  four as the website's. Only what the shown laptop can do is drawn; rules are `LabPanelRules.swift`.
//
import SwiftUI

// MARK: The panel

struct LabSidePanel<Content: View>: View {
    @Binding var tab: LabPanelTab
    var close: (() -> Void)?
    /// A moderator has no Test or Laptop.
    var tabs = LabPanelTab.allCases
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 8) {
            HStack(alignment: .top, spacing: 6) {
                HStack(spacing: 2) {
                    ForEach(tabs) { segment($0) }
                }
                .padding(4)
                .background(LabColor.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                if let close {
                    Button(action: close) { Image(systemName: "xmark").labIcon(12, .semibold) }
                        .buttonStyle(.labPill(.plain, .mini, round: true))
                        .help("Close the panel").accessibilityLabel("Close the panel")
                }
            }
            content.frame(maxHeight: .infinity, alignment: .top)
        }
        .padding(10)
        .frame(maxHeight: .infinity, alignment: .top)
        .labCard()
        .accessibilityElement(children: .contain)
        .onExitCommand { close?() }
    }

    private func segment(_ item: LabPanelTab) -> some View {
        let on = tab == item
        return Button { tab = item } label: {
            VStack(spacing: 3) {
                Image(systemName: item.symbol).labIcon(15)
                Text(item.title).font(.lab(.caption, .semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(on ? LabColor.onAct : LabColor.ink)
            .frame(maxWidth: .infinity).frame(height: 46)
            .background(on ? LabColor.act : Color.clear, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A white card of the panel with its small heading.
struct LabPanelSection<Content: View>: View {
    var title: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title { Text(title).font(.lab(.caption, .semibold)).foregroundStyle(LabColor.muted).accessibilityAddTraits(.isHeader) }
            content
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LabColor.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// A line that does something: its name, one line under it, and a chevron.
struct LabPanelRow: View {
    let title: String
    var detail: String?
    var badge: String?
    var why: String?
    var action: () -> Void

    var body: some View {
        Button(action: action) { LabPanelRowLabel(title: title, detail: detail, badge: badge) }
            .buttonStyle(.plain)
            .unavailable(because: why).help(why ?? detail ?? title)
    }
}

struct LabPanelRowLabel: View {
    let title: String
    var detail: String?
    var badge: String?

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 8) {
                    Text(title).font(.lab(.small, .semibold))
                    if let badge {
                        Text(badge).font(.lab(.caption, .semibold))
                            .padding(.horizontal, 8).padding(.vertical, 2)
                            .background(LabColor.quiet, in: Capsule())
                    }
                }
                if let detail { Text(detail).font(.lab(.caption)).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").labIcon(11, .semibold).foregroundStyle(LabColor.muted)
        }
        .contentShape(Rectangle())
    }
}

private struct LabPanelSwitch: View {
    let title: String
    var on: Bool
    var why: String?
    var set: (Bool) -> Void

    var body: some View {
        Toggle(title, isOn: Binding(get: { on }, set: set))
            .toggleStyle(.labSwitch).font(.lab(.small, .semibold))
            .opacity(why == nil ? 1 : 0.7)
            .unavailable(because: why).help(why ?? title)
    }
}

// MARK: Test

struct LabTestServer {
    var tester: String
    var rename: (String) -> Void
    var next: () -> Void
}

struct LabTestPanel: View {
    @ObservedObject var fleet: LabControlRoomModel
    @ObservedObject var tile: LabTile
    @ObservedObject var actions: LabActions
    var tester: String
    var newbieWhy: String?
    var newbie: () -> Void
    /// In a lab's session the tester is the server's: named and changed there.
    var server: LabTestServer?

    @State private var changing = false
    @State private var renaming = false
    @State private var draft = ""

    /// A button as wide as its card.
    private func wide(_ title: String, badge: String? = nil, why: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(title)
                if let badge { Text(badge).font(.lab(.caption)) }
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.labPill(.quiet, .medium))
        .unavailable(because: why).help(why ?? title)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                LabPanelSection(title: "Tester") {
                    HStack(spacing: 8) {
                        if renaming {
                            TextField("Tester\u{2019}s name", text: $draft).textFieldStyle(.lab(height: 36)).onSubmit(save)
                                .accessibilityLabel("Tester\u{2019}s name")
                            Button("Save", action: save).buttonStyle(.labPill(.main, .small))
                        } else {
                            Text(tester).font(.lab(.heading, .semibold)).lineLimit(1).help(tester)
                            Spacer(minLength: 4)
                            Button("Rename") { draft = server.map { $0.tester } ?? fleet.testerNames[tile.id] ?? ""; renaming = true }
                                .buttonStyle(.labPill(.quiet, .small))
                        }
                    }
                    if let server {
                        if changing {
                            Text("Closes this recording and starts clean for the next person.").font(.lab(.caption)).foregroundStyle(LabColor.muted)
                                .fixedSize(horizontal: false, vertical: true)
                            HStack(spacing: 6) {
                                Button("Next tester") { changing = false; server.next() }.buttonStyle(.labPill(.main, .small))
                                Button("Cancel") { changing = false }.buttonStyle(.labPill(.quiet, .small))
                            }
                        } else {
                            wide("Next tester") { changing = true }
                        }
                    }
                }
                LabPanelSection(title: "Before the test") {
                    if tile.id != LabThisMac.id {
                        wide("Prepare the laptop", why: tile.isConnected ? nil : "\(tile.label) is not connected.") { actions.openPrepare([tile.id]) }
                    }
                    let gazeWhy = fleet.gazeBlockReason(for: tile)
                    wide(tile.gaze.isReady ? "Recalibrate gaze" : "Calibrate gaze", badge: "Experimental", why: gazeWhy) {
                        fleet.calibrateGaze(on: tile)
                    }
                    // Why it is greyed, in words.
                    if let gazeWhy { Text(gazeWhy).font(.lab(.caption)).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true) }
                    if tile.gaze.isReady {
                        LabPanelSwitch(title: "Gaze dot (Experimental)", on: tile.showGazeDot) { tile.showGazeDot = $0 }
                        Button("Turn gaze off") { fleet.stopGaze(on: tile) }.buttonStyle(.labPill(.quiet, .small))
                    }
                }
                if tile.id != LabThisMac.id {
                    LabPanelSection(title: "After the test") {
                        wide("Put the laptop back", why: actions.blockReason(.finish(LabAfterTest()), on: [tile.id])) { actions.finishTest(tile.id) }
                    }
                }
                // One row, and nothing more is built around it (CR47).
                if fleet.offers(.newbie, on: tile.id) {
                    LabPanelSection(title: "Without a person") {
                        LabPanelRow(title: "Newbie, the AI tester", badge: "Beta", why: newbieWhy, action: newbie)
                    }
                }
            }
        }
    }

    private func save() {
        if let server {
            let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty { server.rename(String(name.prefix(40))) }
        } else {
            fleet.renameTester(tile.id, to: draft)
        }
        renaming = false
    }
}

// MARK: Heatmap

struct LabHeatPanel: View {
    let fleet: LabControlRoomModel
    @ObservedObject var tile: LabTile
    var ask: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                LabPanelSection(title: "Show on the picture") {
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        VStack(spacing: 10) { ForEach(LabHeatShow.kindsOffered) { row($0) } }
                    }
                }
                if tile.heat.readsInput, fleet.inputUnavailable(tile) {
                    let mac = LabPlatformCopy.isMacLike(fleet.family(of: tile))
                    HStack(spacing: 8) {
                        Text(mac ? "Input Monitoring is off on \(tile.label)" : "\(tile.label) cannot read clicks and keys")
                            .font(.lab(.caption)).foregroundStyle(LabColor.amber).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 4)
                        if mac { Button("Ask", action: ask).buttonStyle(.labPill(.quiet, .mini)) }
                    }
                    .padding(12)
                    .background(LabColor.amberSoft, in: RoundedRectangle(cornerRadius: LabRadius.note, style: .continuous))
                }
                LabPanelSection(title: "From") {
                    LabSegmented("From", selection: Binding(get: { tile.heat.since }, set: { tile.heat.since = $0 }),
                                 options: LabHeatSince.allCases, size: .small) { Text($0.title) }
                        .fullWidth()
                }
                Text("Only the crew sees this. The tester does not.").font(.lab(.caption)).foregroundStyle(LabColor.muted)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12)
            }
        }
    }

    private func row(_ kind: LabHeatmapMode) -> some View {
        var quality: LabGazeQuality?
        if case .ready(let error) = tile.gaze { quality = .of(errorPercent: error) }
        // A lab laptop's gaze cannot be calibrated here yet: the row says that, not "calibrate it in Test".
        let never = kind == .gaze && quality == nil && fleet.savedOnLaptop(tile.id) ? fleet.gazeBlockReason(for: tile) : nil
        let why = kind == .gaze && quality == nil ? never ?? LabHeatShow.line(.gaze, clicks: 0, gaze: nil) : nil
        let clicks = kind == .clicks ? fleet.liveHeatPoints(tile, .clicks).count : 0
        return HStack(spacing: 10) {
            Circle().fill(LabHeatShow.tint(kind).color).frame(width: 10, height: 10).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(kind.title).font(.lab(.small, .semibold))
                    if kind.isExperimental { ExperimentalTag().fixedSize() }
                }
                Text(never ?? LabHeatShow.line(kind, clicks: clicks, gaze: quality)).font(.lab(.caption)).foregroundStyle(LabColor.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Toggle("", isOn: Binding(get: { tile.heat.kinds.contains(kind) }, set: { tile.heat.set(kind, $0) }))
                .toggleStyle(.labSwitch).fixedSize().accessibilityLabel(kind.title)
                .unavailable(because: why).help(why ?? "Show \(kind.title.lowercased()) on the picture")
        }
    }
}

// MARK: Laptop

struct LabFocusButtons: View {
    let target: LabCommandTarget

    var body: some View {
        HStack(spacing: 6) {
            Text("Do Not Disturb").font(.lab(.small, .semibold))
            Spacer(minLength: 8)
            ForEach([true, false], id: \.self) { on in
                let why = target.blocked(.doNotDisturb(on))
                Button(on ? "On" : "Off") { target.send(.doNotDisturb(on)) }
                    .buttonStyle(.labPill(.quiet, .mini))
                    .unavailable(because: why).help(why ?? "Turn Do Not Disturb \(on ? "on" : "off")")
            }
        }
    }
}

/// What the Laptop segment asks the window to open.
struct LabLaptopPanelActions {
    var typeText: () -> Void = {}
    var openApp: () -> Void = {}
    var openURL: () -> Void = {}
    var website: ((_ closing: Bool) -> Void)? = nil
    var pickNetwork: (String) -> Void = { _ in }
    /// Nil: no such page here (over the picture in full screen).
    var details: (() -> Void)? = nil
    var wake: (() -> Void)? = nil
}

struct LabLaptopPanel: View {
    @ObservedObject var fleet: LabControlRoomModel
    @ObservedObject var tile: LabTile
    @ObservedObject var hub: LabDeviceHub
    @ObservedObject var controls: LabMachineControls
    let open: LabLaptopPanelActions

    @State private var volume: Double?
    @State private var input: Double?
    @State private var brightness: Double?
    @State private var lastSent = Date.distantPast
    @State private var askBluetooth = false

    private var target: LabCommandTarget { controls.target }
    private var info: LabDeviceInfo? { hub.info(for: tile.id) }
    private var away: String? { tile.isConnected ? nil : "\(tile.label) is not connected." }

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                if tile.id != LabThisMac.id {
                    sound
                    screen
                    connections
                    battery
                }
                more
                if tile.id != LabThisMac.id { power }
            }
        }
        .task(id: tile.isConnected) { await controls.loadOutputs() }
        .sheet(isPresented: $askBluetooth) {
            LabAskDialog(title: "Turn Bluetooth off on \(tile.label)?", message: LabBluetoothRules.caution, confirm: "Turn off",
                         destructive: true, cancel: { askBluetooth = false }) { askBluetooth = false; fleet.setBluetooth(false, on: tile) }
        }
    }

    private var sound: some View {
        let levels = tile.levels
        let reported = controls.inputVolume ?? info?.inputVolume
        return LabPanelSection(title: "Sound") {
            level("Volume", symbol: "speaker.wave.2", value: volume ?? levels?.volume, why: away ?? (levels?.volume == nil ? LabLevelRules.noVolume : nil)) { v, commit in
                volume = commit ? nil : v
                send(commit) { fleet.setVolume(v, muted: false, on: tile, commit: commit) }
            }
            if levels?.volume != nil {
                LabPanelSwitch(title: "Mute", on: levels?.muted ?? false, why: away) { fleet.setVolume(tile.levels?.volume ?? 0, muted: $0, on: tile, commit: true) }
            }
            if !target.hidden(.setInputVolume(0)) {
                level("Microphone", symbol: "mic", value: input ?? reported,
                      why: target.blocked(.setInputVolume(0)) ?? (reported == nil ? "Its microphone has no volume control." : nil)) { v, commit in
                    input = commit ? nil : v
                    if commit { target.send(.setInputVolume(v)) }
                }
            }
            if !target.hidden(.listAudioOutputs), !controls.outputs.isEmpty {
                HStack {
                    Text("Play through").font(.lab(.small, .semibold))
                    Spacer(minLength: 8)
                    LabMenuButton(name: "Play through", rows: {
                        controls.outputs.map { d in
                            .choice(d.name, id: "output-\(d.id)", chosen: d.current) { target.send(.setAudioOutput(id: d.id)) }
                        }
                    }) {
                        HStack(spacing: 4) {
                            Text(controls.outputs.first { $0.current }?.name ?? "Choose").lineLimit(1)
                            Image(systemName: "chevron.down").labIcon(10, .semibold)
                        }
                        .font(.lab(.small)).foregroundStyle(LabColor.muted).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .unavailable(because: target.blocked(.listAudioOutputs))
                }
            }
        }
    }

    private var screen: some View {
        let levels = tile.levels
        return LabPanelSection(title: "Screen") {
            level("Brightness", symbol: "sun.max", value: brightness ?? levels?.brightness,
                  why: away ?? (levels?.brightness == nil ? LabLevelRules.noBrightness : nil)) { v, commit in
                brightness = commit ? nil : v
                send(commit) { fleet.setBrightness(v, on: tile, commit: commit) }
            }
            if !target.hidden(.appearance(.dark)) {
                LabPanelSwitch(title: "Dark mode", on: (controls.appearance ?? info?.appearance.flatMap(LabAppearance.init(rawValue:))) == .dark,
                               why: target.blocked(.appearance(.dark))) { target.send(.appearance($0 ? .dark : .light)) }
            }
            if !target.hidden(.nightShift(true)) {
                LabPanelSwitch(title: LabPlatformCopy.nightShiftTitle(hub.family(for: tile.id)), on: controls.nightShift ?? info?.nightShift ?? false,
                               why: target.blocked(.nightShift(true))) { target.send(.nightShift($0)) }
            }
        }
    }

    @ViewBuilder private var connections: some View {
        let bluetooth = fleet.bluetooth(of: tile)
        let focus = !target.hidden(.doNotDisturb(true))
        let report = hub.network(for: tile.id)
        // By permit the network cannot be changed, only named.
        let named = report == nil ? info?.wifi?.ssid : nil
        if bluetooth != nil || focus || report != nil || named != nil {
            LabPanelSection(title: "Connections") {
                if let on = bluetooth {
                    LabPanelSwitch(title: "Bluetooth", on: on, why: away) { next in
                        if next { fleet.setBluetooth(true, on: tile) } else { askBluetooth = true }
                    }
                }
                // It cannot be read, so it is two buttons and not a switch (PROTOCOL-live.md).
                if focus { LabFocusButtons(target: target) }
                if let named {
                    HStack {
                        Text("Wi-Fi").font(.lab(.small, .semibold))
                        Spacer(minLength: 8)
                        Text(named).font(.lab(.small)).foregroundStyle(LabColor.muted).lineLimit(1)
                    }
                }
                if let report {
                    HStack {
                        Text("Wi-Fi").font(.lab(.small, .semibold))
                        Spacer(minLength: 8)
                        LabMenuButton(name: "Wi-Fi", rows: {
                            LabMenuItems.wifi(report, away: away, send: { hub.requestNetwork($0, on: tile.id) }, pick: open.pickNetwork)
                        }) {
                            HStack(spacing: 4) {
                                Text(LabNetworkRules.current(report)).lineLimit(1)
                                Image(systemName: "chevron.down").labIcon(10, .semibold)
                            }
                            .font(.lab(.small)).foregroundStyle(LabColor.muted).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    @ViewBuilder private var battery: some View {
        let line = LabMachineInfoRules.batteryLine(percent: info?.batteryPercent, charging: info?.charging, onAC: nil)
        let modes = target.hidden(.powerMode("auto")) ? [] : LabPowerMode.offered(info?.powerModes)
        if line != nil || !modes.isEmpty {
            LabPanelSection(title: line.map { "Battery \($0)" } ?? "Battery") {
                if !modes.isEmpty {
                    LabSegmented("Power mode", selection: Binding(get: { LabPowerMode(rawValue: info?.powerMode ?? "") ?? .auto },
                                                                  set: { target.send(.powerMode($0.rawValue)) }),
                                 options: modes, size: .small) { Text($0.title) }
                        .fullWidth()
                        .disabled(target.blocked(.powerMode("auto")) != nil)
                }
            }
        }
    }

    @ViewBuilder private var more: some View {
        if open.website != nil || open.details != nil {
            LabPanelSection {
                if let website = open.website {
                    menu("Open a website or app") {
                        let web = LabMenuItems.website(openWhy: fleet.web.openBlockReason([tile.id]),
                                                       closable: fleet.web.closeBlockReason([tile.id]) == nil,
                                                       line: fleet.web.line(tile.id), show: website)
                        let apps = LabMenuItems.apps(target, apps: controls.apps, openApp: open.openApp, openURL: open.openURL,
                                                     refresh: { Task { await controls.refreshApps() } })
                        return LabMenuRules.groups([web, apps])
                    }
                }
                if hub.offers(.control, on: tile.id), tile.inControl {
                    menu("Keys, text and clipboard") {
                        let chords = LabSendKey.keys(for: hub.family(for: tile.id)).map { key in
                            var row = LabMenuRow(key.title, id: "key-\(key.title)") { fleet.sendKey(key, to: tile) }
                            row.keys = key.symbols
                            return row
                        }
                        return LabMenuRules.groups([chords, LabMenuItems.input(target, typeText: open.typeText, sendClipboard: controls.sendClipboard)])
                    }
                }
                if let details = open.details { LabPanelRow(title: "Details and permissions", action: details) }
            }
        }
    }

    private func menu(_ title: String, rows: @escaping () -> [LabMenuRow]) -> some View {
        LabMenuButton(name: title, rows: rows) { LabPanelRowLabel(title: title) }
            .buttonStyle(.plain)
    }

    private var power: some View {
        HStack(spacing: 6) {
            button("Lock", .lock)
            button("Sleep", .sleep)
            button("Restart", .restart)
            LabMenuButton(name: "More power choices", above: true, rows: {
                var rows = target.row("Wake screen", .displayWake) + target.row("Sleep display", .displaySleep) + target.row("Log out\u{2026}", .logOut)
                    + target.row("Shut down\u{2026}", .shutDown)
                if !target.hidden(.keepAwake(true)) {
                    rows.append(.toggle("Keep awake during session", isOn: controls.keepAwake ?? info?.keepAwake ?? false,
                                        unavailable: target.blocked(.keepAwake(true))) { target.send(.keepAwake($0)) })
                }
                if let wake = open.wake, hub.canWake(tile.id) { rows.append(LabMenuRow("Wake", unavailable: tile.isConnected ? "It is awake." : nil, action: wake)) }
                return LabMenuRules.reasonOnce(rows)
            }) { Image(systemName: "chevron.down").labIcon(11, .semibold).frame(width: 34, height: 34).background(LabColor.surface, in: Circle()) }
                .buttonStyle(.plain).accessibilityLabel("More power choices").help("More power choices")
        }
    }

    @ViewBuilder private func button(_ title: String, _ command: LabCommand) -> some View {
        if !target.hidden(command) {
            Button { controls.send(command) } label: {
                Text(title).font(.lab(.small, .semibold)).frame(maxWidth: .infinity).frame(height: 34)
                    .background(LabColor.surface, in: Capsule()).contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .unavailable(because: target.blocked(command)).help(target.blocked(command) ?? title)
        }
    }

    private func level(_ title: String, symbol: String, value: Double?, why: String?, changed: @escaping (Double, Bool) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: symbol).frame(width: 18)
                    Text(title).lineLimit(1)
                }
                .font(.lab(.small, .semibold)).frame(width: 112, alignment: .leading)
                LabLevelSlider(value: value ?? 0, changed: changed).disabled(why != nil).accessibilityLabel("\(title) of \(tile.label)")
                Text(value.map(LabLevelRules.percent) ?? "").font(.lab(.caption)).monospacedDigit().foregroundStyle(LabColor.muted)
                    .frame(width: 36, alignment: .trailing)
            }
            if let why { Text(why).font(.lab(.caption)).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true) }
        }
    }

    private func send(_ commit: Bool, _ action: () -> Void) {
        guard commit || Date().timeIntervalSince(lastSent) >= LabLevelRules.sendInterval else { return }
        lastSent = Date()
        action()
    }
}

// MARK: Over the picture in full screen

/// The Laptop segment as a card over the picture: the same controls as in the window, less what needs the window.
struct LabFullScreenLaptop: View {
    let model: LabControlRoomModel
    @ObservedObject var tile: LabTile
    @ObservedObject var state: LabFullScreenLaptopState
    @StateObject private var controls: LabMachineControls

    init(model: LabControlRoomModel, tile: LabTile, state: LabFullScreenLaptopState) {
        self.model = model; self.tile = tile; self.state = state
        _controls = StateObject(wrappedValue: LabMachineControls(hub: model.hub, fleet: model, id: tile.id))
    }

    var body: some View {
        if state.open {
            VStack(spacing: 8) {
                HStack {
                    Text("Laptop").font(.lab(.heading, .semibold))
                    Spacer()
                    Button { state.open = false } label: { Image(systemName: "xmark").labIcon(11, .semibold) }
                        .buttonStyle(.labPill(.quiet, .mini, round: true)).accessibilityLabel("Close Laptop")
                }
                // The bar has only what the website's has (lab-same.md); the keys that cannot be pressed live here.
                if tile.inControl {
                    LabMenuButton(name: "Keys and text", rows: keyRows) {
                        Label("Keys and text", systemImage: "keyboard").font(.lab(.small, .semibold))
                    }
                    .buttonStyle(.labPill(.quiet, .small))
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                LabLaptopPanel(fleet: model, tile: tile, hub: model.hub, controls: controls, open: LabLaptopPanelActions())
            }
            .padding(10)
            .labCard()
            .sheet(item: $controls.confirm) { ask in
                LabConfirmSheet(ask: ask, cancel: { controls.confirm = nil }, confirm: { controls.confirmed(ask) })
            }
        }
    }

    private func keyRows() -> [LabMenuRow] {
        LabSendKey.keys(for: model.family(of: tile)).map { key in
            var row = LabMenuRow(key.title, id: "key-\(key.title)") { model.sendKey(key, to: tile) }
            row.keys = key.symbols
            return row
        }
    }
}
