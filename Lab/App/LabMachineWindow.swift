//
//  LabMachineWindow.swift
//
//  One machine in a window of its own (docs/specs/lab-machines.md, "The machine window"): the toolbar (View / Control,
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
                Text("This machine is no longer paired.").font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 960, minHeight: 560)
    }
}

private enum LabMachineMode: String, CaseIterable { case view, control }
private enum LabMachineSheet: String, Identifiable { case typeText, openApp, openURL; var id: String { rawValue } }

private struct LabMachineContent: View {
    @ObservedObject var model: LabModel
    @ObservedObject var hub: LabDeviceHub
    @ObservedObject var fleet: LabControlRoomModel
    @ObservedObject var tile: LabTile
    @StateObject private var controls: LabMachineControls
    @State private var quality = LabStreamQuality.auto
    @State private var window: NSWindow?
    @State private var showInspector = false
    @State private var showVolume = false
    @State private var showBrightness = false
    @State private var sheet: LabMachineSheet?
    @State private var actualPixels = false
    @FocusState private var focused: Bool

    init(model: LabModel, hub: LabDeviceHub, fleet: LabControlRoomModel, tile: LabTile) {
        self.model = model; self.hub = hub; self.fleet = fleet; self.tile = tile
        _controls = StateObject(wrappedValue: LabMachineControls(hub: hub, fleet: fleet, id: tile.id))
    }

    private var away: String? { tile.isConnected ? nil : "\(tile.label) is not connected." }
    private var facts: LabMachineFacts {
        LabMachineInfoRules.facts(tile.facts, info: hub.info(for: tile.id), holder: hub.holder(for: tile.id))
    }
    private var displays: [LabDisplayInfo] { LabMachineInfoRules.displays(hub.info(for: tile.id)?.displays) }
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
        LabMachineScreen(model: model, fleet: fleet, tile: tile, controls: controls, actualPixels: $actualPixels,
                         quality: $quality, displays: displays, display: display, facts: facts,
                         signals: LabMachineSignals(secureInputActive: hub.info(for: tile.id)?.secureInput == true))
            .focusable().focused($focused).focusEffectDisabled()
            .onKeyPress(phases: [.down, .up]) { press in handle(press) }
            .inspector(isPresented: $showInspector) {
                LabInspector(model: model, fleet: fleet, tile: tile, controls: controls)
                    .inspectorColumnWidth(min: 250, ideal: 280, max: 360)
            }
            .navigationTitle(tile.label)
            .navigationSubtitle(subtitle)
            .toolbar { toolbar }
            .background(LabWindowReader(window: $window, willClose: { fleet.windowClosed(tile.id) }))
            .sheet(item: $sheet) { which in
                switch which {
                case .typeText: LabTypeTextSheet(fleet: fleet, tile: tile, controls: controls) { sheet = nil }
                case .openApp: LabOpenAppSheet(machine: tile.label, apps: controls.apps,
                                               open: { controls.send(.openApp(bundleID: $0)) }, done: { sheet = nil })
                case .openURL: LabOpenURLSheet(machine: tile.label, open: { controls.send(.openURL($0)) }, done: { sheet = nil })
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
            .onDisappear { fleet.windowClosed(tile.id) }
            .onChange(of: window) { _, _ in registerTalkKey() }
            .onChange(of: hub.info(for: tile.id)) { _, _ in controls.reported() }
            .onChange(of: showInspector) { _, shown in if shown { Task { await controls.refreshApps() } } }
            .onChange(of: fleet.controlRequests[tile.id]) { _, _ in takeRequest() }
            .onChange(of: tile.isConnected) { _, _ in takeRequest() }
            .onChange(of: quality) { _, new in qualityChanged(new) }
            .onChange(of: tile.inControl) { _, on in
                guard on, tile.wantsFullScreen else { return }
                tile.wantsFullScreen = false
                fleet.toggleFullScreen(tile, on: window?.screen)
            }
    }

    private func registerTalkKey() {
        guard let window else { return }
        let id = tile.id
        LabTalkKey.shared.register(window) { [id] }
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
        guard press.modifiers.subtracting([.capsLock, .numericPad, .function]).isEmpty else { return .ignored }
        let down = press.phase == .down
        if press.key == .space {
            if down { if away == nil { fleet.talkDown([tile.id], source: .key) } } else { fleet.talkUp(.key) }
            return .handled
        }
        guard down else { return .ignored }
        switch press.characters.lowercased() {
        case "m": fleet.setMuted(!tile.muted, on: tile); return .handled
        case "d": fleet.setDrawing(!tile.drawing, on: tile); return .handled
        case "p": if tile.pointing || fleet.pointerBlockReason(for: tile) == nil { fleet.setPointing(!tile.pointing, on: tile) }; return .handled
        default: return .ignored
        }
    }

    // MARK: Toolbar

    private var mode: Binding<LabMachineMode> {
        Binding(get: { tile.inControl || tile.controlPending ? .control : .view }, set: { new in
            if new == .view { fleet.setControl(false, on: tile) }
            else {
                let preference = LabControlOpens(rawValue: UserDefaults.standard.string(forKey: LabControlOpens.key) ?? "") ?? .fullScreen
                fleet.takeControl(of: tile, fullScreen: LabControlOpens.opensFullScreen(preference, optionHeld: NSEvent.modifierFlags.contains(.option)))
            }
        })
    }

    /// Standard toolbar items, icon only, grouped by what they act on. The system gives them their size, padding and glass.
    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        // The switcher draws its own capsule (Segmented.swift), so the system's background is hidden on macOS 26.
        if #available(macOS 26, *) {
            ToolbarItem(placement: .principal) { modeSwitcher }.sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .principal) { modeSwitcher }
        }
        // Talk, hear, mark and keep: what you do with the person at the machine.
        ToolbarItemGroup(placement: .primaryAction) {
            talk
            Button { fleet.setMuted(!tile.muted, on: tile) } label: { Label("Listen", systemImage: tile.muted ? "headphones" : "headphones.circle.fill").foregroundStyle(tile.muted ? AnyShapeStyle(.primary) : AnyShapeStyle(Brand.green)) }
                .unavailable(because: away).help(away ?? (tile.muted ? "Listen to \(tile.label) (M)" : "Stop listening. It is still recorded. (M)"))
                .accessibilityAddTraits(tile.muted ? [] : .isSelected)
            let drawWhy = tile.hasScreen ? nil : "There is no picture to draw on yet."
            Button { fleet.setDrawing(!tile.drawing, on: tile) } label: { Label("Draw", systemImage: tile.drawing ? "pencil.tip.crop.circle.fill" : "pencil.tip.crop.circle") }
                .unavailable(because: drawWhy).help(drawWhy ?? "Draw on its screen (D)")
            LabPointerButton(fleet: fleet, tile: tile)
            gazeButton
            record
        }
        if #available(macOS 26, *) { ToolbarSpacer(.fixed, placement: .primaryAction) }
        // The machine itself.
        ToolbarItemGroup(placement: .primaryAction) {
            if tile.inControl {
                Menu {
                    ForEach(LabSendKey.allCases) { key in
                        Button("\(key.title)  \(key.symbols)") { fleet.sendKey(key, to: tile) }
                    }
                    Divider()
                    LabInputMenuItems(target: controls.target, typeText: { sheet = .typeText }, sendClipboard: controls.sendClipboard)
                } label: { Label("Send keys", systemImage: "keyboard") }
                    .help("Send keys: keys macOS keeps for itself, typing a text, and the clipboard")
            }
            apps
            let target = controls.target
            let levelsWhy = LabLevelRules.blockReason(name: tile.label, connected: tile.isConnected, levels: tile.levels)
            let soundWhy = target.allBlocked([.listAudioOutputs, .setInputVolume(0), .doNotDisturb(true)]) == nil ? nil : levelsWhy
            Button { showVolume = true } label: { Label("Volume", systemImage: "speaker.wave.2") }
                .unavailable(because: soundWhy).help(soundWhy ?? "Volume: its sound and Do Not Disturb")
                .popover(isPresented: $showVolume, arrowEdge: .bottom) { LabSoundPopover(tile: tile, fleet: fleet, controls: controls) }
            let screenWhy = target.allBlocked([.nightShift(true), .appearance(.dark), .selectDisplay(id: 0)]) == nil ? nil : levelsWhy
            Button { showBrightness = true } label: { Label("Brightness", systemImage: "sun.max") }
                .unavailable(because: screenWhy).help(screenWhy ?? "Its screen: brightness, Night Shift, appearance, display")
                .popover(isPresented: $showBrightness, arrowEdge: .bottom) { LabDisplayPopover(tile: tile, fleet: fleet, controls: controls) }
            power
        }
        if #available(macOS 26, *) { ToolbarSpacer(.fixed, placement: .primaryAction) }
        // This window.
        ToolbarItemGroup(placement: .primaryAction) {
            let fullWhy = tile.inControl ? nil : "Switch to Control first: full screen is for using this machine."
            Button { fleet.toggleFullScreen(tile, on: window?.screen) } label: { Label("Full screen", systemImage: "arrow.up.left.and.arrow.down.right") }
                .unavailable(because: fullWhy).help(fullWhy ?? "Full screen (\u{2303}\u{2318}F)")
                .keyboardShortcut("f", modifiers: [.control, .command])
            Button { showInspector.toggle() } label: { Label("Inspector", systemImage: "sidebar.right") }
                .keyboardShortcut("i", modifiers: [.option, .command]).help("Inspector (\u{2325}\u{2318}I)")
        }
    }

    private var modeSwitcher: some View {
        GreenroomSegmented("Mode", selection: mode, options: LabMachineMode.allCases, toolbar: true) { m in
            Text(m == .view ? "View" : "Control")
        }
        .segmentsEnabled { $0 == .view || controlWhy == nil }
        .segmentHelp { $0 == .view ? "Watch only" : (controlWhy ?? "Use its keyboard and mouse. Hold \u{2325} for the other of full screen and this window.") }
    }

    /// Not a `Button`: it needs the mouse going down and up. The frame is a toolbar button's hit area.
    private var talk: some View {
        LabTalkButton(fleet: fleet, ids: [tile.id], reason: away) { talking in
            Image(systemName: talking ? "mic.fill" : "mic").frame(width: 36, height: 28)
        }
    }

    private var subtitle: String {
        let state = state
        let word: String
        if case .recording(let ms) = state { word = "\(state.word) \(LabConsoleRules.clock(ms: ms))" } else { word = state.word }
        let silent = tile.silentSeconds != nil && word != state.word ? (tile.isConnected ? "Not responding" : "Reconnecting") : nil
        return [word, silent, tile.roundTripMs.map { "\($0) ms" }].compactMap { $0 }.joined(separator: " \u{00B7} ")
    }

    /// A menu, or a faded button with the reason when this machine can do none of it.
    @ViewBuilder private var power: some View {
        if let why = controls.target.allBlocked(LabPowerMenuItems.commands) {
            Button {} label: { Label("Power", systemImage: "power") }.unavailable(because: why).help(why)
        } else {
            Menu {
                LabPowerMenuItems(target: controls.target,
                                  keepAwake: controls.keepAwake ?? hub.info(for: tile.id)?.keepAwake ?? false)
            } label: { Label("Power", systemImage: "power") }
                .menuIndicator(.hidden).help("Power: lock, sleep, restart, shut down")
        }
    }

    @ViewBuilder private var apps: some View {
        if let why = controls.target.allBlocked(LabAppMenuItems.commands) {
            Button {} label: { Label("Apps", systemImage: "square.grid.2x2") }.unavailable(because: why).help(why)
        } else {
            Menu {
                LabAppMenuItems(target: controls.target, apps: controls.apps, openApp: { sheet = .openApp },
                                openURL: { sheet = .openURL }, refresh: { Task { await controls.refreshApps() } })
            } label: { Label("Apps", systemImage: "square.grid.2x2") }
                .menuIndicator(.hidden).help("Apps: open, quit and hide")
        }
    }

    private var gazeButton: some View {
        let why = fleet.gazeBlockReason(for: tile)
        let ready = tile.gaze.isReady
        return Button { fleet.calibrateGaze(on: tile) } label: {
            Label(ready ? "Recalibrate gaze" : "Calibrate gaze", systemImage: ready ? "eye.fill" : "eye")
                .foregroundStyle(ready ? AnyShapeStyle(Brand.green) : AnyShapeStyle(.primary))
        }
        .unavailable(because: why)
        .help(why ?? (ready ? "Recalibrate gaze (Experimental)" : "Calibrate gaze (Experimental): the tester follows nine dots, about 15 seconds"))
    }

    @ViewBuilder private var record: some View {
        if tile.recorded {
            Button { fleet.stop() } label: { Label("Stop", systemImage: "stop.fill") }
                .help(fleet.state == .starting ? "Cancel: the recording has not started yet" : "Stop the recording")
        } else {
            let why = fleet.recordBlockReason([tile.id])
            Button { model.record([tile.id]) } label: { Label("Record", systemImage: "record.circle") }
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @State private var dragOffset: CGSize = .zero
    @State private var gazeSettled = false
    @AppStorage("labCaptureHintShown") private var hintShown = false

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black
                if actualPixels, let pixels = fleet.screenSize(of: tile) {
                    ScrollView([.horizontal, .vertical]) { stage(CGSize(width: pixels.width / displayScale, height: pixels.height / displayScale)) }
                } else {
                    stage(LabGeometryRules.fit(aspect: tile.screenAspect, in: geo.size).size)
                }
                overlays
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .overlay { if tile.captured { Rectangle().strokeBorder(Brand.green, lineWidth: 2).allowsHitTesting(false) } }
        .overlay(alignment: .bottom) { hint }
        // Beside the Picture pill, not over the tester's menu bar, where it would take their clicks in Control.
        .overlay(alignment: .bottomLeading) { HStack(spacing: 0) { pill; heatControl } }
        .overlay(alignment: .topLeading) { if tile.recorded { LabRecPill(ms: fleet.clockMs, paused: fleet.state == .paused, starting: fleet.state == .starting).padding(12) } }
        .overlay(alignment: .top) { topNotices }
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
                                            linkLost: tile.wasConnected && !tile.isConnected))
    }

    private var topNotices: some View {
        VStack(spacing: 6) {
            LabNoticeStrip(notices: noticed.notices,
                           stopControlWhy: tile.inControl || tile.controlPending ? nil : "You are not in control.",
                           stopControl: { fleet.setControl(false, on: tile) },
                           wakeWhy: controls.hub.canWake(tile.id) ? nil : "\(tile.label) has not told this Mac its network address.",
                           wake: wake)
            if fleet.isTalking(toAnyOf: [tile.id]) { LabTalkPill(fleet: fleet) }
            gazeNotice
            if let toast = controls.toast { LabToastView(toast: toast, ask: { controls.send(.askPermission($0.permission)) }) }
            if let denied = tile.deniedPermission {
                LabToastView(toast: LabToast(text: fleet.notice ?? "\(denied.name) is off on \(tile.label).", failed: true,
                                             ask: controls.blocked(.askPermission(denied)) == nil
                                                ? .init(machineID: tile.id, machine: tile.label, permission: denied) : nil),
                             ask: { controls.send(.askPermission($0.permission)) })
            } else if let notice = fleet.notice { floatingText(notice) }
        }
        .padding(.top, 10).padding(.horizontal, 10)
    }

    /// The gaze's words with what can be done next. The dots' progress has its own panel.
    @ViewBuilder private var gazeNotice: some View {
        let quiet: Bool = {
            if case .calibrating = tile.gaze { return true }
            return tile.gaze.isReady && gazeSettled && !tile.gazeLost
        }()
        if !quiet, let words = LabGazeText.status(tile.gaze, machine: tile.label) {
            HStack(spacing: 8) {
                Text(tile.gazeLost ? "Gaze lost: the camera or face is not there" : words).font(.system(size: 12.5))
                ExperimentalTag()
                switch tile.gaze {
                case .ready: Button("Recalibrate") { fleet.calibrateGaze(on: tile) }.controlSize(.small).unavailable(because: fleet.gazeBlockReason(for: tile))
                case .failed:
                    Button("Try again") { fleet.calibrateGaze(on: tile) }.controlSize(.small).unavailable(because: fleet.gazeBlockReason(for: tile))
                    Button("Dismiss") { fleet.stopGaze(on: tile) }.controlSize(.small)
                case .waitingCamera, .waitingPermission: Button("Cancel") { fleet.stopGaze(on: tile) }.controlSize(.small)
                default: EmptyView()
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 6).greenroomGlass(in: Capsule())
        }
    }

    private func wake() {
        fleet.logMachine(.machineWake, on: tile.id)
        if controls.hub.wake(tile.id) { controls.say("Wake signal sent. Wake may not work on this network.") }
        else { controls.say("The wake signal could not be sent.", failed: true) }
    }

    private func stage(_ size: CGSize) -> some View {
        let rect = CGRect(origin: .zero, size: size)
        let reference = LabMarkRules.referenceSize(aspect: tile.screenAspect)
        return ZStack(alignment: .topLeading) {
            if tile.hasScreen || tile.stillImage != nil {
                Group {
                    if let image = tile.stillImage { Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill) }
                    else { LabPictureView(port: tile.screenPort) }
                }
                .frame(width: size.width, height: size.height)
                LabLiveHeatLayer(fleet: fleet, tile: tile).frame(width: size.width, height: size.height)
                camera(in: rect)
                LabPenLayer(tile: tile, annotation: tile.annotation, reference: reference, done: { fleet.closeDrawing(on: tile) }).frame(width: size.width, height: size.height)
                if tile.inControl { LabControlCapture(tile: tile, model: fleet).frame(width: size.width, height: size.height) }
                if tile.pointing { LabPointerCapture(tile: tile, model: fleet).frame(width: size.width, height: size.height) }
                if tile.drawing { drawBar(width: size.width) }
            }
        }
        .frame(width: size.width, height: size.height)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(tile.label)\u{2019}s screen")
    }

    @ViewBuilder private func camera(in picture: CGRect) -> some View {
        if (tile.hasCamera || tile.stillCamera != nil) && !tile.cameraHidden {
            let r = LabCameraInsetRules.rect(in: picture, cameraAspect: tile.cameraAspect, corner: tile.cameraCorner)
            Group {
                if let image = tile.stillCamera { Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill) }
                else { LabPictureView(port: tile.cameraPort, gravity: .resizeAspectFill) }
            }
            .frame(width: r.width, height: r.height)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(.white.opacity(0.75), lineWidth: 1))
            .offset(x: r.minX + dragOffset.width, y: r.minY + dragOffset.height)
            .gesture(DragGesture()
                .onChanged { dragOffset = $0.translation }
                .onEnded { value in
                    let end = CGPoint(x: r.midX + value.translation.width, y: r.midY + value.translation.height)
                    dragOffset = .zero
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) {
                        tile.cameraCorner = LabCameraInsetRules.nearestCorner(to: end, in: picture)
                    }
                })
            .onTapGesture(count: 2) { fleet.toggleCameraHidden(on: tile) }
            .help("Drag to a corner. Double-click to hide.")
            .accessibilityLabel("\(tile.label)\u{2019}s camera")
        }
    }

    private func drawBar(width: CGFloat) -> some View {
        LabDrawBar(model: tile.annotation, onDone: { fleet.closeDrawing(on: tile) })
            .tint(Brand.green)
            .scaleEffect(min(1, width / 580), anchor: .top)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.top, 6)
    }

    // MARK: Edge states

    /// Link lost, a permission gone or a calibration running. Locked and someone else in control are notices.
    @ViewBuilder private var overlays: some View {
        if let s = tile.silentSeconds {
            cover("wifi.exclamationmark", LabLivenessRules.label(seconds: s, linked: tile.isConnected),
                  "The picture is the last one received." + (tile.recorded ? " The recording marks the gap." : "")) { EmptyView() }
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
                Text(LabGazeTileRules.progressWords(step: step, total: total)).font(.system(size: 12.5, weight: .medium))
            }
            .padding(14).greenroomGlass(in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func cover<C: View>(_ symbol: String, _ title: String, _ detail: String?, @ViewBuilder _ extra: () -> C) -> some View {
        ZStack {
            Color.black.opacity(tile.hasScreen ? 0.6 : 0)
            VStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 22)).foregroundStyle(.white.opacity(0.8))
                Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white).multilineTextAlignment(.center)
                if let detail { Text(detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center) }
                extra()
            }
            .padding(.horizontal, 30)
        }
        .accessibilityElement(children: .contain)
    }

    private func floatingText(_ text: String) -> some View {
        Text(text).font(.system(size: 12.5)).padding(.horizontal, 14).padding(.vertical, 8).greenroomGlass(in: Capsule())
    }

    // MARK: Hints

    @ViewBuilder private var hint: some View {
        if tile.captured && !hintShown {
            floatingText(LabCaptureRules.hint(machine: tile.label)).padding(.bottom, 14).allowsHitTesting(false)
                .task { try? await Task.sleep(nanoseconds: 6_000_000_000); if !Task.isCancelled { hintShown = true } }
        } else if tile.inControl && !tile.captured {
            floatingText("Click the screen to type on \(tile.label)").padding(.bottom, 14).allowsHitTesting(false)
        } else if tile.controlPending {
            floatingText("Asking \(tile.label) for control\u{2026}").padding(.bottom, 14).allowsHitTesting(false)
        }
    }

    @ViewBuilder private var heatControl: some View {
        if tile.hasScreen || tile.stillImage != nil {
            LabHeatControl(mode: $tile.heatMode, range: nil) {
                Divider()
                Toggle("Gaze dot (Experimental)", isOn: $tile.showGazeDot).disabled(!tile.gaze.isReady)
            }
        }
    }

    private var pill: some View {
        Menu {
            LabPictureMenuItems(actualPixels: $actualPixels, quality: $quality, qualityNote: fleet.qualityNote(for: tile),
                                displays: displays, display: $display)
        } label: {
            Text((tile.inControl ? "In control" : "Watching only") + " \u{00B7} " + (actualPixels ? "Actual pixels" : "Fit")).font(.system(size: 11.5))
        }
        .menuStyle(.button).buttonStyle(.plain).fixedSize()
        .padding(.horizontal, 12).padding(.vertical, 6).greenroomGlass(in: Capsule(), interactive: true)
        .padding(12)
        .accessibilityLabel("Picture")
    }
}

/// The pen canvas over the picture, only taking the mouse while a drawing tool is picked.
private struct LabPenLayer: View {
    let tile: LabTile
    @ObservedObject var annotation: ScreenAnnotationModel
    let reference: CGSize
    let done: () -> Void

    var body: some View {
        let live = tile.drawing && annotation.tool != .pointer
        LabAnnotationCanvas(tile: tile, reference: reference, active: live, done: done).allowsHitTesting(live)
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
        VStack(alignment: .leading, spacing: 12) {
            Text("Type text on \(tile.label)").font(.system(size: 17, weight: .bold))
            Text(typesCharacters ? "Typed into whatever has the cursor there, in any keyboard layout."
                                 : "Sent as key presses of a US keyboard, into whatever has the cursor there. Another layout may change some symbols.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $text).font(.system(size: 12, design: .monospaced)).focused($focused)
                .frame(height: 90).padding(4)
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
                .accessibilityLabel("Text to type")
            HStack {
                Spacer()
                Button("Cancel", action: done).keyboardShortcut(.cancelAction)
                let textWhy = typesCharacters ? LabSendRules.typeBlockReason(text) : LabTypeRules.blockReason(text)
                Button("Type it", action: type)
                    .buttonStyle(.borderedProminent).tint(Brand.buttonFill)
                    .unavailable(because: tile.inControl ? textWhy : "Take control first.")
            }
        }
        .padding(22).frame(width: 440)
        .onAppear { focused = true }
    }

    private func type() {
        if typesCharacters { controls.send(.typeText(text)) }
        else { fleet.sendTyped(LabTypeRules.strokes(for: text).strokes, to: tile) }
        done()
    }
}

// MARK: Inspector

struct LabInspector: View {
    @ObservedObject var model: LabModel
    @ObservedObject var fleet: LabControlRoomModel
    @ObservedObject var tile: LabTile
    @ObservedObject var controls: LabMachineControls

    var body: some View {
        let status = model.hub.statuses[tile.id]
        let info = status?.info
        let facts = LabMachineInfoRules.facts(tile.facts, info: info, holder: status?.holder)
        let displays = LabMachineInfoRules.displays(info?.displays)
        let missing = "Not reported"
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                section("System") {
                    row("Model", facts.model ?? missing)
                    row("Chip and memory", LabMachineInfoRules.chipLine(chip: info?.chip, memoryBytes: info?.memoryBytes) ?? missing)
                    row("System", info?.osVersion.map { "macOS \($0)" } ?? (status?.system.isEmpty == false ? status?.system : nil) ?? missing)
                    row("Disk free", LabMachineInfoRules.diskLine(free: info?.diskFreeBytes, total: info?.diskTotalBytes) ?? missing)
                }
                section("Power and network") {
                    row("Battery", LabMachineInfoRules.batteryLine(percent: facts.batteryPercent, charging: info?.charging, onAC: info?.onAC) ?? missing)
                    row("Wi-Fi", tile.silentSeconds != nil ? "\u{2014}" : LabMachineInfoRules.wifiLine(info?.wifi) ?? facts.wifi ?? missing)
                    row("Round trip", tile.roundTripMs.map { "\($0) ms" } ?? "Not measured", mono: true)
                }
                if !displays.isEmpty {
                    section("Displays") { ForEach(displays) { quiet($0.menuTitle) } }
                }
                section("Agent") {
                    row("Version", model.hub.paired.first { $0.id == tile.id }?.agentVersion ?? missing, mono: true)
                    LabUpdateRow(display: model.hub.updateDisplay(for: tile.id), deviceName: tile.label) { fleet.update(tile) }
                }
                section("Permissions") {
                    if let p = status?.permissions {
                        ForEach(SetupPermission.allCases, id: \.self) { permission in
                            row(permission.name, permission.allowed(p) ? "Allowed" : "Not allowed")
                            if !permission.allowed(p) {
                                LabAskButton(machine: tile.label, permission: permission, why: controls.blocked(.askPermission(permission))) {
                                    controls.send(.askPermission(permission))
                                }
                                .frame(maxWidth: .infinity, alignment: .trailing)
                            }
                        }
                        if !SetupRules.missing(p).isEmpty {
                            let why = fleet.showSetupBlockReason(for: tile)
                            Button(LabDeviceRules.showSetupTitle(name: tile.label)) { fleet.showSetup(on: tile) }
                                .controlSize(.small).unavailable(because: why)
                        }
                    } else { quiet("Not reported yet.") }
                }
                section("Apps running") { appList }
                section("Notes") {
                    if tile.recorded { LabNoteField(fleet: fleet, device: tile.id, prompt: "Add a note about \(tile.label)\u{2026}") }
                    let notes = fleet.notes(about: tile)
                    if notes.isEmpty && !tile.recorded { quiet("Record this machine to write notes about it.") }
                    ForEach(notes) { n in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(n.offsetLabel).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                            Text(n.text).font(.system(size: 12.5))
                        }
                    }
                }
                section("Recent clicks") {
                    if tile.recentClicks.isEmpty { quiet("None yet.") }
                    else { LabClickMap(clicks: tile.recentClicks, aspect: tile.screenAspect) }
                }
                section("Gaze (Experimental)") {
                    quiet(LabGazeText.status(tile.gaze, machine: tile.label) ?? "Not calibrated.")
                    HStack {
                        Button(tile.gaze.isReady ? "Recalibrate" : "Calibrate gaze") { fleet.calibrateGaze(on: tile) }
                            .controlSize(.small).unavailable(because: fleet.gazeBlockReason(for: tile))
                        if tile.gaze.isActive { Button("Turn off") { fleet.stopGaze(on: tile) }.controlSize(.small) }
                    }
                }
                if !tile.annotation.marks.isEmpty {
                    HStack {
                        quiet("Marks are on its screen")
                        Button("Clear") { fleet.clearMarks(on: tile) }.buttonStyle(.plain).font(.system(size: 11, weight: .semibold)).foregroundStyle(Brand.link)
                    }
                }
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityLabel("Inspector for \(tile.label)")
    }

    private func row(_ title: String, _ value: String, mono: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value).multilineTextAlignment(.trailing).font(.system(size: mono ? 11 : 12, design: mono ? .monospaced : .default))
                .foregroundStyle(value == "Not reported" ? .secondary : .primary)
        }
        .font(.system(size: 12))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var appList: some View {
        if let why = controls.blocked(.listApps) { quiet(why) }
        else {
            if controls.apps.isEmpty { quiet("No apps to show.") }
            ForEach(controls.apps, id: \.pid) { app in
                let id = app.bundleID ?? ""
                let why = app.bundleID == nil ? "\(app.name) cannot be asked to quit." : controls.blocked(.quitApp(bundleID: id))
                HStack {
                    Text(app.name).font(.system(size: 12)).lineLimit(1)
                    Spacer(minLength: 8)
                    Button("Quit") { controls.send(.quitApp(bundleID: id)) }.controlSize(.small).unavailable(because: why)
                }
                .contextMenu {
                    LabCommandButton(title: "Force quit\u{2026}", command: .forceQuitApp(bundleID: id), target: controls.target)
                }
            }
            Button("Refresh") { Task { await controls.refreshApps() } }.buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(Brand.link)
        }
    }

    private func quiet(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.system(size: 11, weight: .semibold, design: .monospaced)).tracking(0.88).foregroundStyle(Brand.text)
            content()
        }
    }
}

struct LabClickMap: View {
    let clicks: [LabClickDot]
    let aspect: CGFloat

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.quinary)
                ForEach(Array(clicks.suffix(12).enumerated()), id: \.element.id) { i, c in
                    Circle().fill(Brand.green.opacity(0.35 + 0.65 * Double(i + 1) / Double(min(12, clicks.count))))
                        .frame(width: 8, height: 8).position(x: c.x * g.size.width, y: c.y * g.size.height)
                }
            }
        }
        .aspectRatio(aspect > 0 ? aspect : 16.0 / 9, contentMode: .fit)
        .accessibilityLabel("\(min(12, clicks.count)) recent clicks")
    }
}
