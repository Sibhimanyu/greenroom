//
//  LabMachineWindow.swift
//
//  One machine in a window of its own (docs/specs/lab-machines.md, "The machine window"): the top bar (View / Control,
//  Hold to talk, Listen, Draw, Record, Send keys, Volume, Brightness, Power, Full screen, Inspector), the screen filling
//  the window, and the inspector (⌥⌘I). View mode only watches; in Control mode a click on the screen captures the keyboard
//  and pointer and ⌃⌥ gives them back (`LabCaptureRules`, `LabControlViews.swift`). Notices and the Picture menu are
//  `LabMachineNotices.swift`; the menus and popovers of the machine controls are `LabMachineMenus.swift`, and what they do
//  is `LabMachineControls.swift`.
//
import AppKit
import SwiftUI

struct LabMachineWindow: View {
    @ObservedObject var model: LabModel
    let deviceID: String?

    var body: some View {
        Group {
            if let deviceID, let tile = model.fleet.tile(deviceID) {
                LabMachineContent(model: model, hub: model.hub, fleet: model.fleet, tile: tile)
                    .id(tile.id)
            } else {
                Text("This machine is no longer paired.").foregroundStyle(LabColor.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 900, minHeight: 560)
        .labBase()
        .labWindowChrome()
    }
}

private enum LabMachineMode: String, CaseIterable { case view, control }
private enum LabMachineSheet: String, Identifiable { case typeText, openApp, openURL, openWebsite, closeWebsite, newbie; var id: String { rawValue } }

private struct LabMachineContent: View {
    @ObservedObject var model: LabModel
    @ObservedObject var hub: LabDeviceHub
    @ObservedObject var fleet: LabControlRoomModel
    @ObservedObject var tile: LabTile
    @StateObject private var controls: LabMachineControls
    @ObservedObject private var newbie = LabNewbie.shared
    @State private var newbieSmall = false
    /// Close was pressed during a run.
    @State private var askingClose = false
    @State private var quality = LabStreamQuality.auto
    @State private var window: NSWindow?
    @State private var showInspector = false
    @State private var inspectorWidth: CGFloat = 304
    @State private var inspectorDragStart: CGFloat?
    @State private var showVolume = false
    @State private var showBrightness = false
    @State private var sheet: LabMachineSheet?
    @State private var actualPixels = false
    /// Under this width the toolbar's apps, sound, display and power become one Machine menu, so nothing overflows.
    @State private var narrow = false
    private static let fullToolbarWidth: CGFloat = 1150
    @FocusState private var focused: Bool

    init(model: LabModel, hub: LabDeviceHub, fleet: LabControlRoomModel, tile: LabTile) {
        self.model = model; self.hub = hub; self.fleet = fleet; self.tile = tile
        _controls = StateObject(wrappedValue: LabMachineControls(hub: hub, fleet: fleet, id: tile.id))
    }

    private var away: String? { tile.isConnected ? nil : "\(tile.label) is not connected." }
    /// This Mac has no Control, Talk, Listen, Pointer, Draw, Sound, Display, Power or Newbie: they are not drawn (R54).
    private var isThisMac: Bool { tile.id == LabThisMac.id }
    private var facts: LabMachineFacts {
        LabMachineInfoRules.facts(tile.facts, info: hub.info(for: tile.id), holder: hub.holder(for: tile.id))
    }
    private var displays: [LabDisplayInfo] { hub.offers(.display, on: tile.id) ? LabMachineInfoRules.displays(hub.info(for: tile.id)?.displays) : [] }
    private var display: Binding<UInt32?> {
        Binding(get: { fleet.chosenDisplays[tile.id] ?? hub.info(for: tile.id)?.capturedDisplay },
                set: { if let id = $0 { controls.send(.selectDisplay(id: id)) } })
    }
    /// The card's state, with a lock this window heard of in `device.info`.
    private var state: LabMachineState {
        let state = model.state(of: tile)
        switch state {
        case .running, .inUse, .updateAvailable: return facts.locked ? .locked : state
        default: return state
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            // Only for a laptop being recorded, with a list to work through (LW9).
            LabTaskStripView(fleet: fleet, tile: tile, narrow: narrow)
            HStack(spacing: 0) {
                LabNewbieFrame(state: newbie.state(on: tile.id), aspect: tile.screenAspect, actualPixels: actualPixels,
                                actions: newbie.actions(on: tile.id, again: { sheet = .newbie }), collapsed: $newbieSmall) {
                    LabMachineScreen(model: model, fleet: fleet, tile: tile, controls: controls, actualPixels: $actualPixels,
                                     quality: $quality, displays: displays, display: display, facts: facts,
                                     signals: LabMachineSignals(secureInputActive: hub.info(for: tile.id)?.secureInput == true),
                                     newbie: newbie.state(on: tile.id), newbieWhy: newbieWhy, openNewbie: { sheet = .newbie })
                        .focusable().focused($focused).focusEffectDisabled()
                        .onKeyPress(phases: [.down, .up]) { press in handle(press) }
                }
                if showInspector {
                    inspectorEdge
                    LabInspector(model: model, fleet: fleet, tile: tile, controls: controls)
                        .frame(width: inspectorWidth)
                }
            }
        }
            .background(LabColor.surface)
            .background {
                GeometryReader { geo in
                    Color.clear.onAppear { narrow = geo.size.width < Self.fullToolbarWidth }
                        .onChange(of: geo.size.width) { _, width in narrow = width < Self.fullToolbarWidth }
                }
            }
            .navigationTitle(tile.label)
            .navigationSubtitle(subtitle)
            // A run is never left going with no Stop on show: Close asks first, and however it closes, the run stops.
            .background(LabWindowReader(window: $window, willClose: { newbie.stopRun(on: tile.id); fleet.windowClosed(tile.id) }))
            // Minimised, Stop is out of sight: the run waits.
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didMiniaturizeNotification)) { note in
                if let minimised = note.object as? NSWindow, minimised === window { newbie.pauseRun(on: tile.id) }
            }
            .background(LabCloseGuard(blocked: { newbie.state(on: tile.id).isRunning }, ask: { askingClose = true }))
            .background(Color.clear.sheet(isPresented: $askingClose) {
                LabNewbieCloseDialog(machine: tile.label, cancel: { askingClose = false }) {
                    askingClose = false
                    newbie.stopRun(on: tile.id)
                    // Not `performClose`: the question has been answered.
                    DispatchQueue.main.async { window?.close() }
                }
            })
            .sheet(item: $sheet) { which in
                switch which {
                case .typeText: LabTypeTextSheet(fleet: fleet, tile: tile, controls: controls) { sheet = nil }
                case .openApp: LabOpenAppSheet(machine: tile.label, apps: controls.apps, mac: LabPlatformCopy.isMacLike(hub.family(for: tile.id)),
                                               open: { controls.send(.openApp(bundleID: $0)) }, done: { sheet = nil })
                case .openURL: LabOpenURLSheet(machine: tile.label, open: { controls.send(.openURL($0)) }, done: { sheet = nil })
                case .openWebsite, .closeWebsite:
                    LabWebSheet(web: fleet.web, fleet: fleet, ids: [tile.id], closing: which == .closeWebsite, done: { sheet = nil })
                case .newbie:
                    LabNewbieSheetContainer(machineID: tile.id, machine: tile.label, machineWhy: newbieWhy, done: { sheet = nil })
                }
            }
            .sheet(item: $controls.confirm) { ask in
                LabConfirmSheet(ask: ask, cancel: { controls.confirm = nil }, confirm: { controls.confirmed(ask) })
            }
            .task(id: hub.capabilities(for: tile.id).names) { await controls.refreshApps() }
            .task(id: controls.toast?.id) {
                guard controls.toast != nil else { return }
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                if !Task.isCancelled { controls.toast = nil }
            }
            .onAppear {
                quality = LabStreamQuality.stored(machine: tile.id)
                fleet.windowOpened(tile.id)
                registerTalkKey()
                focused = true
                takeRequest()
            }
            // Only the window really closing counts (LabWindowReader's willClose above). SwiftUI also runs onDisappear
            // when the content is rebuilt with the window still up, which used to stop the picture of an open window.
            .onChange(of: window) { _, new in
                if new != nil { fleet.windowOpened(tile.id) }
                registerTalkKey()
            }
            .onChange(of: hub.info(for: tile.id)) { _, _ in controls.reported() }
            .onChange(of: showInspector) { _, shown in if shown { Task { await controls.refreshApps() } } }
            .onChange(of: fleet.controlRequests[tile.id]) { _, _ in takeRequest() }
            .onChange(of: tile.isConnected) { _, _ in takeRequest() }
            .onChange(of: quality) { _, new in qualityChanged(new) }
            .onChange(of: tile.inControl) { _, on in
                guard on, tile.wantsFullScreen else { return }
                tile.wantsFullScreen = false
                fleet.openFullScreen(tile, on: window?.screen)
            }
    }

    private func registerTalkKey() {
        guard let window else { return }
        let id = tile.id, ids = hub.offers(.talk, on: id) ? [id] : []
        LabTalkKey.shared.register(window) { ids }
        LabMarkKeys.shared.register(window, fleet: fleet, captured: { [weak tile] in
            MainActor.assumeIsolated { tile?.captured == true }
        }) { .machine(id) }
    }

    private var newbieWhy: String? {
        newbie.openBlockReason(on: tile.id, name: tile.label, connected: tile.isConnected, controlledBy: facts.controlledBy)
    }

    private var controlWhy: String? {
        away ?? LabMachineNoticeRules.controlBlockReason(controlledByOtherHost: facts.controlledBy)
    }

    private func qualityChanged(_ new: LabStreamQuality) {
        guard new != LabStreamQuality.stored(machine: tile.id) else { return }
        new.store(machine: tile.id)
        fleet.qualityChanged(on: tile)
    }

    private func takeRequest() {
        guard let fullScreen = fleet.controlRequests[tile.id], tile.isConnected else { return }
        fleet.controlRequests[tile.id] = nil
        guard controlWhy == nil else { return }
        fleet.takeControl(of: tile, fullScreen: fullScreen)
    }

    // MARK: Keys that are not menu keys (never while the tester has the keyboard: the capture view takes them first)

    private func handle(_ press: KeyPress) -> KeyPress.Result {
        // Its keys are talk, listen, draw and pointer: none of them is here.
        guard !isThisMac, press.modifiers.subtracting([.capsLock, .numericPad, .function]).isEmpty else { return .ignored }
        let down = press.phase == .down
        let key = LabShortcuts.machineKey(press.key == .space ? " " : press.characters)
        if key == .talk {
            if down { if away == nil { fleet.talkDown([tile.id], source: .key) } } else { fleet.talkUp(.key) }
            return .handled
        }
        guard down, let key else { return .ignored }
        switch key {
        case .listen: fleet.setMuted(!tile.muted, on: tile)
        case .draw: fleet.setDrawing(!tile.drawing, on: tile)
        case .pointer: if tile.pointing || fleet.pointerBlockReason(for: tile) == nil { fleet.setPointing(!tile.pointing, on: tile) }
        case .talk: break
        }
        return .handled
    }

    // MARK: Top bar

    private var mode: Binding<LabMachineMode> {
        Binding(get: { tile.inControl || tile.controlPending ? .control : .view }, set: { new in
            if new == .view { fleet.setControl(false, on: tile) }
            else {
                let preference = LabControlOpens(rawValue: UserDefaults.standard.string(forKey: LabControlOpens.key) ?? "") ?? .fullScreen
                fleet.takeControl(of: tile, fullScreen: LabControlOpens.opensFullScreen(preference, optionHeld: NSEvent.modifierFlags.contains(.option)))
            }
        })
    }

    /// The name and state, View | Control, then icon tools grouped by intent: the person, the machine, this window. A tool
    /// that is on is lit; one that cannot run is faded and says why (tooltip and press). All fit at 900 pt.
    private var topBar: some View {
        LabTopBar {
            VStack(alignment: .leading, spacing: 0) {
                Text(tile.label).font(.lab(.heading, .semibold)).lineLimit(1).accessibilityAddTraits(.isHeader)
                // Narrow: the state alone, whole, over state and round trip cut off (the tooltip has both).
                ViewThatFits(in: .horizontal) {
                    Text(subtitle).fixedSize()
                    Text(subtitle.components(separatedBy: " \u{00B7} ").first ?? subtitle).fixedSize()
                    // Narrower still while recording: the time says more than half the word, and Stop says the rest.
                    if tile.recorded, fleet.state == .recording {
                        Text(LabConsoleRules.clock(ms: fleet.clockMs)).fixedSize().accessibilityLabel(subtitle)
                    }
                    Text(subtitle.components(separatedBy: " \u{00B7} ").first ?? subtitle).lineLimit(1)
                }
                .font(.lab(.caption)).foregroundStyle(LabColor.muted).monospacedDigit()
            }
            .help("\(tile.label)\n\(subtitle)")
        } center: {
            if hub.offers(.control, on: tile.id) {
                modeSwitcher
            } else {
                // The one line saying what is not here, where View | Control would be.
                Text(LabThisMac.why).font(.lab(.caption)).foregroundStyle(LabColor.muted)
                    .multilineTextAlignment(.center).lineLimit(2).help(LabThisMac.why)
            }
        } trailing: {
            record
            LabTasksButton(fleet: fleet, narrow: narrow)
            HStack(spacing: 0) {
                if hub.offers(.talk, on: tile.id) { talk }
                if hub.offers(.listen, on: tile.id) {
                    Button { fleet.setMuted(!tile.muted, on: tile) } label: { LabToolLabel("Listen", "headphones", on: !tile.muted) }
                        .unavailable(because: named("Listen", away))
                        .help(named("Listen", away) ?? (tile.muted ? "Listen to \(tile.label) (M)" : "Stop listening. It is still recorded. (M)"))
                        .accessibilityAddTraits(tile.muted ? [] : .isSelected)
                }
                if hub.offers(.pointer, on: tile.id) { LabPointerButton(fleet: fleet, tile: tile) }
                if hub.offers(.draw, on: tile.id) {
                    let drawWhy = named("Draw", tile.hasScreen ? nil : "There is no picture to draw on yet.")
                    Button { fleet.setDrawing(!tile.drawing, on: tile) } label: { LabToolLabel("Draw", "pencil.tip", on: tile.drawing) }
                        .unavailable(because: drawWhy).help(drawWhy ?? drawHelp)
                        .accessibilityAddTraits(tile.drawing ? .isSelected : [])
                }
                gazeButton
            }
            .labToolGroup()
            HStack(spacing: 0) {
                if isThisMac {
                    // Website tests and opening an app or a page.
                    commands
                } else if narrow {
                    machineMenu
                } else {
                    commands
                    Button { showVolume = true } label: { LabToolLabel("Sound", "speaker.wave.2", on: showVolume) }
                        .unavailable(because: soundWhy).help(soundWhy ?? "Sound: \(soundWords)\(fleet.bluetooth(of: tile) == nil ? "" : ", Bluetooth")")
                        .labCardPopover(isPresented: $showVolume, name: "Sound") { soundPopover }
                    Button { showBrightness = true } label: { LabToolLabel("Display", "sun.max", on: showBrightness) }
                        .unavailable(because: screenWhy).help(screenWhy ?? "Display: brightness\(nightWords), light or dark")
                        .labCardPopover(isPresented: $showBrightness, name: "Display") { displayPopover }
                    power
                }
            }
            .labToolGroup()
            HStack(spacing: 0) {
                let fullWhy = named("Full screen", LabFullScreenRules.openBlockReason(name: tile.label, connected: tile.isConnected, hasScreen: tile.hasScreen, inControl: tile.inControl))
                Button { fleet.toggleFullScreen(tile, on: window?.screen) } label: { LabToolLabel("Full screen", "arrow.up.left.and.arrow.down.right") }
                    .unavailable(because: fullWhy).help(fullWhy ?? "Full screen (\u{2303}\u{2318}F)")
                    .keyboardShortcut(LabShortcuts.fullScreen.keyboard)
                Button { showInspector.toggle() } label: { LabToolLabel("Inspector", "sidebar.right", on: showInspector) }
                    .keyboardShortcut(LabShortcuts.inspector.keyboard)
                    .help(showInspector ? "Hide the inspector (\u{2325}\u{2318}I)" : "Show the inspector: details, permissions, notes (\u{2325}\u{2318}I)")
            }
            .labToolGroup()
        }
    }

    /// The inspector's edge can be dragged, from 250 to 360 wide.
    private var inspectorEdge: some View {
        Rectangle().fill(LabColor.line).frame(width: 1)
            .overlay {
                Color.clear.frame(width: 9).contentShape(Rectangle())
                    .onHover { if $0 { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { value in
                            let start = inspectorDragStart ?? inspectorWidth
                            inspectorDragStart = start
                            inspectorWidth = min(360, max(250, start - value.translation.width))
                        }
                        .onEnded { _ in inspectorDragStart = nil })
            }
            .zIndex(1)
            .accessibilityHidden(true)
    }

    private var drawHelp: String {
        let keys = tile.inControl ? LabShortcuts.drawInControl.keys : LabShortcuts.draw.keys
        if tile.drawing { return "Stop drawing and clear the marks (\(keys))" }
        return tile.inControl ? "Draw on its screen. Control pauses while you draw. (\(keys))" : "Draw on its screen (\(keys))"
    }

    private var soundWords: String {
        LabPlatformCopy.soundHelp(doNotDisturb: !controls.target.hidden(.doNotDisturb(true)))
    }

    private var nightWords: String {
        controls.target.hidden(.nightShift(true)) ? "" : ", " + LabPlatformCopy.nightShiftTitle(hub.family(for: tile.id))
    }

    private var soundWhy: String? {
        let blocked = controls.target.allBlocked([.listAudioOutputs, .setInputVolume(0), .doNotDisturb(true)]) != nil
        return named("Sound", blocked ? LabLevelRules.blockReason(name: tile.label, connected: tile.isConnected, levels: tile.levels) : nil)
    }

    private var screenWhy: String? {
        let blocked = controls.target.allBlocked([.nightShift(true), .appearance(.dark), .selectDisplay(id: 0)]) != nil
        return named("Display", blocked ? LabLevelRules.blockReason(name: tile.label, connected: tile.isConnected, levels: tile.levels) : nil)
    }

    private var soundPopover: some View { LabSoundPopover(tile: tile, fleet: fleet, controls: controls) }
    private var displayPopover: some View { LabDisplayPopover(tile: tile, fleet: fleet, controls: controls) }

    /// The narrow window's one menu for the machine itself.
    private var machineMenu: some View {
        LabMenuButton(name: "Machine", rows: machineRows) { LabToolLabel("Machine", "slider.horizontal.3") }
            .help("Sound, display, apps and power")
            .labCardPopover(isPresented: $showVolume, name: "Sound") { soundPopover }
            .background { Color.clear.labCardPopover(isPresented: $showBrightness, name: "Display") { displayPopover } }
    }

    private func machineRows() -> [LabMenuRow] {
        let cards = [
            LabMenuRow("Sound\u{2026}", unavailable: soundWhy, help: soundWords.capitalizedFirst) { showVolume = true },
            LabMenuRow("Display\u{2026}", unavailable: screenWhy, help: "Brightness\(nightWords), light or dark") { showBrightness = true },
        ]
        var more: [LabMenuRow] = []
        if tile.inControl { more.append(.page("Keys and text") { keyRows() }) }
        more.append(.page("Apps") { appRows() })
        more.append(.page("Power") { powerRows() })
        return LabMenuRules.groups([cards, more])
    }

    private func powerRows() -> [LabMenuRow] {
        LabMenuItems.power(controls.target, keepAwake: controls.keepAwake ?? hub.info(for: tile.id)?.keepAwake ?? false)
    }

    private func keyRows() -> [LabMenuRow] {
        let chords = LabSendKey.keys(for: hub.family(for: tile.id)).map { key in
            var row = LabMenuRow(key.title, id: "key-\(key.title)") { fleet.sendKey(key, to: tile) }
            row.keys = key.symbols
            return row
        }
        return LabMenuRules.groups([chords, LabMenuItems.input(controls.target, typeText: { sheet = .typeText },
                                                               sendClipboard: controls.sendClipboard)])
    }

    /// A faded item's words start with its name, so an icon-only button still says what it is.
    private func named(_ name: String, _ why: String?) -> String? { why.map { "\(name): \($0)" } }

    private var modeSwitcher: some View {
        LabSegmented("Mode", selection: mode, options: LabMachineMode.allCases) { m in
            Text(m == .view ? "View" : "Control")
        }
        .segmentsEnabled { $0 == .view || controlWhy == nil }
        .segmentHelp { $0 == .view ? "Watch only" : (controlWhy ?? "Use its keyboard and mouse. Hold \u{2325} for the other of full screen and this window.") }
    }

    /// Not a `Button`: it needs the mouse going down and up. The frame is a toolbar button's hit area.
    private var talk: some View {
        LabTalkButton(fleet: fleet, ids: [tile.id], reason: named("Talk", away)) { talking in
            Image(systemName: talking ? "mic.fill" : "mic").labIcon(15)
                .foregroundStyle(talking ? LabColor.liveText : LabColor.ink).frame(width: 40, height: 38)
                .background { if talking { Capsule().fill(LabColor.surface) } }
        }
    }

    private var subtitle: String {
        let state = state
        // The take is said here and by the red Stop button, not on the picture.
        let take = tile.recorded ? LabOverlayRules.recordingWords(starting: fleet.state == .starting, paused: fleet.state == .paused, ms: fleet.clockMs) : nil
        let other: String?
        switch state {
        case .recording, .starting: other = tile.silentSeconds == nil ? nil : (tile.isConnected ? "Not responding" : "Reconnecting")
        default: other = state.word
        }
        return [take, other, fleet.web.line(tile.id), tile.roundTripMs.map { "\($0) ms" }].compactMap { $0 }.joined(separator: " \u{00B7} ")
    }

    /// A menu, or a faded button with the reason when this machine can do none of it.
    @ViewBuilder private var power: some View {
        if let why = controls.target.allBlocked(LabMenuItems.powerCommands) {
            let words = named("Power", why) ?? why
            Button {} label: { LabToolLabel("Power", "power") }.unavailable(because: words).help(words)
        } else {
            LabMenuButton(name: "Power", rows: powerRows) { LabToolLabel("Power", "power") }
                .help("Power: lock, sleep, restart, shut down")
        }
    }

    /// One menu for what is sent to the machine: its apps and, in control, the keys macOS keeps for itself and the clipboard.
    @ViewBuilder private var commands: some View {
        if tile.inControl {
            LabMenuButton(name: "Keys and apps", rows: {
                LabMenuRules.groups([keyRows(), [.page("Apps") { appRows() }]])
            }) { LabToolLabel("Keys and apps", "keyboard") }
                .help("Send keys, type text, share the clipboard, open apps")
        } else if let why = controls.target.allBlocked(LabMenuItems.appCommands) {
            let words = named("Apps", why) ?? why
            Button {} label: { LabToolLabel("Apps", "square.grid.2x2") }.unavailable(because: words).help(words)
        } else {
            LabMenuButton(name: "Apps", rows: appRows) { LabToolLabel("Apps", "square.grid.2x2") }
                .help(isThisMac ? "Apps: open a page or an app" : "Apps: open a page or an app, quit and hide")
        }
    }

    private func appRows() -> [LabMenuRow] {
        let web = LabMenuItems.website(openWhy: fleet.web.openBlockReason([tile.id]), closable: fleet.web.closeBlockReason([tile.id]) == nil,
                                       line: fleet.web.line(tile.id)) { sheet = $0 ? .closeWebsite : .openWebsite }
        let apps = LabMenuItems.apps(controls.target, apps: controls.apps, openApp: { sheet = .openApp },
                                     openURL: { sheet = .openURL }, refresh: { Task { await controls.refreshApps() } })
        return LabMenuRules.groups([web, apps])
    }

    private var gazeButton: some View {
        let why = named("Gaze", fleet.gazeBlockReason(for: tile))
        let ready = tile.gaze.isReady
        return Button { fleet.calibrateGaze(on: tile) } label: {
            LabToolLabel(ready ? "Recalibrate gaze" : "Calibrate gaze", ready ? "eye.fill" : "eye", on: ready)
        }
        .unavailable(because: why)
        .help(why ?? (ready ? "Gaze is on. Calibrate again (Experimental)" : "Calibrate gaze (Experimental): the tester follows nine dots, about 15 seconds"))
        .accessibilityAddTraits(ready ? .isSelected : [])
    }

    @ViewBuilder private var record: some View {
        if tile.recorded {
            Button { fleet.stop() } label: { LabIconLabel(title: "Stop", symbol: "stop.fill", iconSize: 11) }
                .buttonStyle(.labPill(.stop, .large))
                .help(fleet.state == .starting ? "Cancel: the recording has not started yet" : "Stop the recording")
                .accessibilityLabel("Stop recording")
                .accessibilityAddTraits(.isSelected)
        } else {
            let why = named("Record", fleet.recordBlockReason([tile.id]))
            Button { model.record([tile.id]) } label: {
                Label("Record", systemImage: "record.circle").labelStyle(.iconOnly).labIcon(17).foregroundStyle(LabColor.red)
            }
            .buttonStyle(.labPill(.quiet, .large, round: true))
            .unavailable(because: why).help(why ?? "Record this machine")
        }
    }
}

// MARK: The screen

struct LabMachineScreen: View {
    @ObservedObject var model: LabModel
    @ObservedObject var fleet: LabControlRoomModel
    @ObservedObject var tile: LabTile
    @ObservedObject var controls: LabMachineControls
    @Binding var actualPixels: Bool
    @Binding var quality: LabStreamQuality
    let displays: [LabDisplayInfo]
    @Binding var display: UInt32?
    let facts: LabMachineFacts
    let signals: LabMachineSignals
    var newbie = LabNewbieViewState()
    var newbieWhy: String? = nil
    var openNewbie: () -> Void = {}
    @Environment(\.displayScale) private var displayScale
    @State private var gazeSettled = false
    /// The screen's area, to keep the notices under the pens.
    @State private var area = CGSize.zero
    @AppStorage("labCaptureHintShown") private var hintShown = false
    @AppStorage(LabWindowHint.dismissedKey) private var windowHintDismissed = false
    @AppStorage(LabWindowHint.seenKey) private var windowHintSeen = 0
    @State private var windowHintUp = false
    /// Counted once per window, however often the line could show again.
    @State private var windowHintOffered = false
    /// The controls over the picture come and go (`LabOverlayRules`).
    @StateObject private var overlay = LabOverlayVisibility()
    @State private var overControls = false
    @ObservedObject private var menus = LabMenus.shared
    @State private var lastPointer: CGPoint?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    private var controlsShown: Bool {
        LabOverlayRules.showsControls(awake: overlay.awake, hovering: overControls, menuOpen: menus.open != nil,
                                      captured: tile.captured, voiceOver: voiceOver)
    }
    private var isThisMac: Bool { tile.id == LabThisMac.id }
    @AppStorage("labThisMacRecordingNoteShown") private var recordingNoteShown = false
    private var windowHintEligible: Bool { !isThisMac && tile.isConnected && tile.hasScreen && !tile.inControl && !tile.controlPending }
    /// What is said over the picture now; something new brings the controls back for a moment.
    private var saying: [String] {
        noticed.notices.map(\.text) + [controls.toast?.text, fleet.notice, tile.deniedPermission?.name, tile.controlHint].compactMap { $0 }
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                LabColor.stageDark
                if actualPixels, let pixels = fleet.screenSize(of: tile) {
                    ScrollView([.horizontal, .vertical]) { LabStage(fleet: fleet, tile: tile, size: CGSize(width: pixels.width / displayScale, height: pixels.height / displayScale), aim: newbie.mark) }
                } else {
                    LabStage(fleet: fleet, tile: tile, size: LabGeometryRules.fit(aspect: tile.screenAspect, in: geo.size).size, aim: newbie.mark)
                }
                overlays
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .onAppear { area = geo.size }
            .onChange(of: geo.size) { _, size in area = size }
        }
        .overlay { if tile.captured { Rectangle().strokeBorder(LabColor.live, lineWidth: 3).allowsHitTesting(false) } }
        .onContinuousHover { phase in
            // Only a pointer that moved: a view changing under a still one must not bring the controls back.
            guard case .active(let point) = phase, point != lastPointer else { return }
            lastPointer = point
            overlay.poke()
        }
        // The picture's own controls, over its foot only while wanted: the tester's Dock is under them.
        .overlay(alignment: .bottomLeading) {
            viewControls
                .onHover { overControls = $0; if !$0 { overlay.poke() } }
                .opacity(controlsShown ? 1 : 0)
                .allowsHitTesting(controlsShown)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: controlsShown)
                .padding(12)
        }
        .overlay(alignment: .top) { topNotices }
        .onAppear { overlay.poke() }
        .onChange(of: saying) { old, new in if !Set(new).subtracting(old).isEmpty { overlay.poke() } }
        .onChange(of: tile.inControl) { _, _ in overlay.poke() }
        .onChange(of: tile.captured) { _, captured in if !captured { overlay.poke() } }
        // A menu from the controls holds them; it is one for the whole app, which only ever keeps them a little longer.
        .onChange(of: menus.open != nil) { _, open in if !open { overlay.poke() } }
        .task(id: windowHintEligible) {
            guard windowHintEligible, !windowHintOffered,
                  LabOverlayRules.offersHint(dismissed: windowHintDismissed, seen: windowHintSeen) else { return }
            windowHintOffered = true
            windowHintSeen += 1
            windowHintUp = true
            try? await Task.sleep(nanoseconds: UInt64(LabOverlayRules.hintSeconds * 1_000_000_000))
            windowHintUp = false
        }
        .task(id: tile.gaze) {
            // "Gaze ready" is said for a while, then leaves the picture alone.
            gazeSettled = false
            guard tile.gaze.isReady else { return }
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if !Task.isCancelled { gazeSettled = true }
        }
    }

    private var noticed: LabMachineNoticeRules.Result {
        LabMachineNoticeRules.resolve(.init(machine: tile.label, secureInputActive: signals.secureInputActive,
                                            localInputDuringControl: signals.localInputDuringControl,
                                            screenLocked: facts.locked, controlledByOtherHost: facts.controlledBy,
                                            linkLost: !isThisMac && tile.wasConnected && !tile.isConnected,
                                            inputUnavailable: fleet.inputUnavailable(tile), recording: tile.recorded,
                                            inputHeatmap: tile.heatMode == .clicks || tile.heatMode == .pointer,
                                            mac: LabPlatformCopy.isMacLike(controls.hub.family(for: tile.id))))
    }

    private var topNotices: some View {
        VStack(spacing: 6) {
            LabNoticeStrip(notices: noticed.notices,
                           stopControlWhy: tile.inControl || tile.controlPending ? nil : "You are not in control.",
                           stopControl: { fleet.setControl(false, on: tile) },
                           wakeWhy: controls.hub.canWake(tile.id) ? nil : "\(tile.label) has not told this Mac its network address.",
                           wake: wake,
                           askInput: { controls.send(.askPermission(.inputMonitoring)) })
            if fleet.isTalking(toAnyOf: [tile.id]) { LabTalkPill(fleet: fleet) }
            LabMarkPill(fleet: fleet)
            gazeNotice
            if let toast = controls.toast { LabToastView(toast: toast, ask: { controls.send(.askPermission($0.permission)) }) }
            if let denied = tile.deniedPermission {
                LabToastView(toast: LabToast(text: fleet.notice ?? LabPlatformCopy.refused(denied, controls.hub.family(for: tile.id), machine: tile.label), failed: true,
                                             ask: controls.blocked(.askPermission(denied)) == nil
                                                ? .init(machineID: tile.id, machine: tile.label, permission: denied) : nil),
                             ask: { controls.send(.askPermission($0.permission)) })
            } else if let notice = fleet.notice { floatingText(notice) }
            // Hints are under the toolbar with the notices, never over the tester's Dock.
            hint
            windowHint
        }
        .padding(.top, noticeTop).padding(.horizontal, 10)
    }

    /// Under the pens (and the "control paused" chip), which lie along the top of the picture while drawing.
    private var noticeTop: CGFloat {
        guard tile.drawing else { return 10 }
        let picture = actualPixels ? 0 : LabGeometryRules.fit(aspect: tile.screenAspect, in: area).minY
        let chip = LabDrawControlRules.paused(inControl: tile.inControl, drawing: tile.drawing) ? LabPill.height + 6 : 0
        return picture + 6 + LabPill.height + chip + 8
    }

    /// The gaze's words with what can be done next. The dots' progress has its own panel.
    @ViewBuilder private var gazeNotice: some View {
        let quiet: Bool = {
            if case .calibrating = tile.gaze { return true }
            return tile.gaze.isReady && gazeSettled && !tile.gazeLost
        }()
        if !quiet, let words = LabGazeText.status(tile.gaze, machine: tile.label) {
            HStack(spacing: 8) {
                Text(tile.gazeLost ? "Gaze lost: the camera or face is not there" : words)
                ExperimentalTag()
                switch tile.gaze {
                case .ready: Button("Recalibrate") { fleet.calibrateGaze(on: tile) }.buttonStyle(.labPill(.quiet, .mini)).unavailable(because: fleet.gazeBlockReason(for: tile))
                case .failed:
                    Button("Try again") { fleet.calibrateGaze(on: tile) }.buttonStyle(.labPill(.quiet, .mini)).unavailable(because: fleet.gazeBlockReason(for: tile))
                    Button("Dismiss") { fleet.stopGaze(on: tile) }.buttonStyle(.labPill(.quiet, .mini))
                case .waitingCamera, .waitingPermission: Button("Cancel") { fleet.stopGaze(on: tile) }.buttonStyle(.labPill(.quiet, .mini))
                default: EmptyView()
                }
            }
            .labPill(trailing: 6)
        }
    }

    private func wake() {
        if !controls.hub.canWake(tile.id) { controls.say("\(tile.label) has not told this Mac its network address.", failed: true); return }
        fleet.logMachine(.machineWake, on: tile.id)
        if controls.hub.wake(tile.id) { controls.say("Wake signal sent. Wake may not work on this network.") }
        else { controls.say("The wake signal could not be sent.", failed: true) }
    }

    // MARK: Edge states

    /// Link lost, a permission gone or a calibration running. Locked and someone else in control are notices.
    @ViewBuilder private var overlays: some View {
        if isThisMac && !tile.isConnected, let host = fleet.thisMacState {
            thisMacCover(host)
        } else if let s = tile.silentSeconds {
            cover("wifi.exclamationmark", LabLivenessRules.label(seconds: s, linked: tile.isConnected),
                  "The picture is the last one received." + (tile.recorded ? " The recording marks the gap." : "")) { EmptyView() }
        } else if case .asleep = model.state(of: tile) {
            cover("moon", "\(tile.label) is asleep", "Wake may not work on this network.") {
                Button("Wake", action: wake).buttonStyle(.labPill(.white, .small)).padding(.top, 8)
            }
        } else if noticed.reconnecting {
            cover("wifi.exclamationmark", "Reconnecting\u{2026}",
                  "Control and talk come back by themselves." + (tile.recorded ? " The recording marks the gap." : "")) { EmptyView() }
        } else if !facts.locked, let o = LabTileStateRules.overlay(link: tile.link, hasScreen: tile.hasScreen, problem: tile.problem,
                                                                        takeRunning: tile.recorded, wasConnected: tile.wasConnected) {
            cover(o.symbol, o.text, nil) {
                if let notice = model.hub.permissionNotice(for: tile.id) {
                    LabSetupNotice(notice: notice, deviceName: tile.label, reason: fleet.showSetupBlockReason(for: tile)) { fleet.showSetup(on: tile) }
                }
            }
        }
        if case let .calibrating(step, total) = tile.gaze {
            VStack(spacing: 6) {
                ProgressView(value: Double(step), total: Double(total)).progressViewStyle(.linear).frame(width: 160)
                Text(LabGazeTileRules.progressWords(step: step, total: total)).font(.lab(.small, .semibold))
            }
            .padding(16).labFloating(corner: LabRadius.field)
        }
    }

    /// This Mac is not up: where its start is, and the way on.
    @ViewBuilder private func thisMacCover(_ host: LabThisMacState) -> some View {
        switch host {
        case .notIncluded: cover("shippingbox", LabThisMac.notIncluded, nil) { EmptyView() }
        case .off:
            cover("laptopcomputer", LabThisMac.tryTitle, LabThisMac.askLine) {
                Button("Start") { fleet.startThisMac() }.buttonStyle(.labPill(.white, .small)).padding(.top, 8)
            }
        case .failed(let why):
            cover("exclamationmark.triangle", why, nil) {
                Button("Try again") { fleet.startThisMac() }.buttonStyle(.labPill(.white, .small)).padding(.top, 8)
            }
        case .running where tile.problem != nil:
            cover("exclamationmark.triangle", tile.problem ?? LabThisMac.noAnswer, nil) {
                Button("Try again") { fleet.startThisMac() }.buttonStyle(.labPill(.white, .small)).padding(.top, 8)
            }
        case .starting, .running:
            cover("laptopcomputer", "Starting This Mac\u{2026}", LabThisMac.askLine) { EmptyView() }
        }
    }

    private func cover<C: View>(_ symbol: String, _ title: String, _ detail: String?, @ViewBuilder _ extra: () -> C) -> some View {
        ZStack {
            LabColor.night.opacity(tile.hasScreen ? 0.7 : 0)
            VStack(spacing: 8) {
                Image(systemName: symbol).labIcon(26).foregroundStyle(LabColor.onAct.opacity(0.8))
                Text(title).font(.lab(.section, .semibold)).foregroundStyle(LabColor.onAct).multilineTextAlignment(.center)
                if let detail { Text(detail).font(.lab(.small)).foregroundStyle(LabColor.onAct.opacity(0.8)).multilineTextAlignment(.center) }
                extra()
            }
            .padding(.horizontal, 30)
        }
        .accessibilityElement(children: .contain)
    }

    private func floatingText(_ text: String) -> some View {
        Text(text).labPill()
    }

    // MARK: Hints

    @ViewBuilder private var hint: some View {
        if isThisMac && tile.recorded && !recordingNoteShown {
            floatingText(LabThisMac.recordingNote).allowsHitTesting(false)
                .task { try? await Task.sleep(nanoseconds: 8_000_000_000); if !Task.isCancelled { recordingNoteShown = true } }
        }
        if tile.inControl, let words = tile.controlHint { floatingText(words).allowsHitTesting(false) }
        if tile.captured && !hintShown {
            floatingText(LabCaptureRules.hint(machine: tile.label)).allowsHitTesting(false)
                .task { try? await Task.sleep(nanoseconds: 6_000_000_000); if !Task.isCancelled { hintShown = true } }
        } else if tile.inControl && !tile.captured && !tile.drawing && !newbie.isRunning {
            floatingText("Click the screen to type on \(tile.label)").allowsHitTesting(false)
                .opacity(controlsShown ? 1 : 0)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: controlsShown)
        } else if tile.controlPending {
            floatingText("Asking \(tile.label) for control\u{2026}").allowsHitTesting(false)
        }
    }

    /// The first windows a person opens say the three keys, for a few seconds or until they close the line.
    @ViewBuilder private var windowHint: some View {
        if windowHintUp && !windowHintDismissed && windowHintEligible {
            HStack(spacing: 8) {
                Text(LabWindowHint.words(canPoint: fleet.canPoint(tile)))
                Button { windowHintDismissed = true } label: {
                    Image(systemName: "xmark").labIcon(11, .semibold)
                }
                .buttonStyle(.labPill(.plain, .small, round: true)).labHandCursor()
                .help("Do not show this again").accessibilityLabel("Dismiss the hint")
            }
            .labPill(trailing: LabPill.inset)
            .labArrowCursor()
        }
    }

    /// The picture's own controls: how it is shown and what is drawn over it, in one floating cluster.
    private var viewControls: some View {
        HStack(spacing: 4) {
            pictureMenu
            if tile.hasScreen || tile.stillImage != nil {
                LabBarDivider()
                LabHeatControl(mode: $tile.heatMode) { heatExtraRows() }
            }
            // While it runs, its card is the way in.
            if !newbie.isRunning && !newbie.isShown && fleet.offers(.newbie, on: tile.id) {
                LabBarDivider()
                Button(action: openNewbie) { LabBarLabel(area.width < 700 ? "Newbie\u{2026}" : "Newbie: AI tester\u{2026} (Experimental)", symbol: "sparkles") }
                    .buttonStyle(.plain)
                    .unavailable(because: newbieWhy)
                    .help(newbieWhy ?? "An AI tester tries a task on this machine")
                    .accessibilityLabel("Newbie, experimental")
            }
        }
        .labPillBar()
        .labArrowCursor()
        .fixedSize()
    }

    private func heatExtraRows() -> [(heading: String?, rows: [LabMenuRow])] {
        var input: [LabMenuRow] = []
        if fleet.inputUnavailable(tile) {
            let mac = LabPlatformCopy.isMacLike(controls.hub.family(for: tile.id))
            input.append(.note(mac ? "Input Monitoring is off on \(tile.label)" : "\(tile.label) cannot read clicks and keys", id: "input-off"))
            if mac { input.append(LabMenuRow("Ask on \(tile.label)") { controls.send(.askPermission(.inputMonitoring)) }) }
        }
        var dot = LabMenuRow.toggle("Gaze dot (Experimental)", isOn: tile.showGazeDot) { tile.showGazeDot = $0 }
        dot.off = !tile.gaze.isReady
        return [(nil, input), (nil, [dot])]
    }

    private var pictureMenu: some View {
        LabMenuButton(name: "Picture", above: true, rows: {
            LabPictureMenu.rows(actualPixels: $actualPixels, quality: $quality, qualityNote: fleet.qualityNote(for: tile),
                                displays: displays, display: $display)
        }) {
            LabBarLabel((tile.inControl ? "In control" : "Watching only") + " \u{00B7} " + (actualPixels ? "Actual pixels" : "Fit"),
                        symbol: "aspectratio", menu: true)
        }
        .buttonStyle(.plain).fixedSize()
        .help("Picture: fit or actual pixels, quality, display")
        .accessibilityLabel("Picture")
    }
}

// MARK: Type text

struct LabTypeTextSheet: View {
    let fleet: LabControlRoomModel
    let tile: LabTile
    let controls: LabMachineControls
    let done: () -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    /// The agent types the characters themselves; an older one only takes key presses.
    private var typesCharacters: Bool { controls.blocked(.typeText("")) == nil }

    var body: some View {
        LabDialog(title: "Type text on \(tile.label)",
                  message: typesCharacters ? "Typed into whatever has the cursor there, in any keyboard layout."
                                           : "Sent as key presses of a US keyboard, into whatever has the cursor there. Another layout may change some symbols.",
                  width: 460) {
            TextEditor(text: $text).font(.system(size: 13, design: .monospaced)).focused($focused)
                .scrollContentBackground(.hidden)
                .frame(height: 90).padding(10)
                .labCard(corner: LabRadius.note)
                .accessibilityLabel("Text to type")
        } buttons: {
            Spacer()
            Button("Cancel", action: done).buttonStyle(.labPill()).keyboardShortcut(.cancelAction)
            let textWhy = typesCharacters ? LabSendRules.typeBlockReason(text) : LabTypeRules.blockReason(text)
            Button("Type it", action: type)
                .buttonStyle(.labPill(.main))
                .unavailable(because: tile.inControl ? textWhy : "Take control first.")
        }
        .onAppear { focused = true }
    }

    private func type() {
        if typesCharacters { controls.send(.typeText(text)) }
        else { fleet.sendTyped(LabTypeRules.strokes(for: text).strokes, to: tile) }
        done()
    }
}
