//
//  LabMachineWindow.swift
//
//  The session window (docs/specs/lab-web.md LW10, drawings 12 to 17): one laptop at a time, two switched at the top.
//  The bar has View / Control, the recording's clock, Full screen and End session; under the screen are the sections row
//  and Talk, Listen, Draw, Point, More and Record; beside it the tester's camera and the notes, or the laptop's details
//  (⌥⌘I). View only watches; in Control a click on the screen captures the keyboard and pointer and ⌃⌥ gives them back
//  (`LabCaptureRules`, `LabControlViews.swift`). Notices are `LabMachineNotices.swift`; what the machine controls do is
//  `LabMachineControls.swift`; the drawn parts are `Session/LabSessionParts.swift`.
//
import AppKit
import SwiftUI

struct LabMachineWindow: View {
    @ObservedObject var model: LabModel

    var body: some View {
        LabSessionRoot(model: model, fleet: model.fleet, hub: model.hub, laptops: model.laptops)
            .frame(minWidth: 960, minHeight: 620)
            .labBase()
            .labWindowChrome()
    }
}

private struct LabSessionRoot: View {
    @ObservedObject var model: LabModel
    @ObservedObject var fleet: LabControlRoomModel
    @ObservedObject var hub: LabDeviceHub
    @ObservedObject var laptops: LabLaptopSessions
    @State private var window: NSWindow?
    /// The laptop whose picture this window holds open.
    @State private var held: String?
    @State private var ending = false

    private var shown: String? { model.shownMachine }
    private var row: LabLaptopRow? { laptops.rows.first { $0.id == shown } }

    var body: some View {
        Group {
            if let shown, let tile = fleet.tile(shown), tile.isConnected || tile.wasConnected || row?.lab == nil || row?.paired == true {
                LabMachineContent(model: model, hub: hub, fleet: fleet, tile: tile, switches: switches, chosen: chosen, endSession: { ending = true })
                    .id(tile.id)
            } else {
                waiting
            }
        }
        .navigationTitle(title)
        .background(LabWindowReader(window: $window, willClose: { close() }))
        .labStopQuestion(fleet, in: .session)
        .background(Color.clear.sheet(isPresented: $ending) {
            LabAskDialog(title: "End the session?",
                         message: fleet.state == .idle ? "\(LabLaptopsRules.names(ids.map(name))) can then be used by others."
                                                       : "The recording is stopped and saved first.",
                         confirm: "End session", destructive: true, cancel: { ending = false }) { ending = false; end() }
        })
        .onAppear { hold(shown) }
        .onChange(of: shown) { _, new in hold(new) }
    }

    private var title: String { shown.map(name) ?? "Session" }

    private func name(_ id: String) -> String { fleet.tile(id)?.label ?? laptops.rows.first { $0.id == id }?.name ?? "the laptop" }

    /// The laptops of this session: the lab's that are running, and the one shown.
    private var ids: [String] {
        var ids = laptops.rows.filter { $0.lab != nil && $0.phase != .idle }.map(\.id)
        if let shown, !ids.contains(shown) { ids.append(shown) }
        return ids
    }

    private var switches: [LabSessionSwitch] {
        ids.count < 2 ? [] : ids.map { LabSessionSwitch(id: $0, name: name($0), live: fleet.tile($0)?.isConnected == true) }
    }

    private var chosen: Binding<String> {
        Binding(get: { shown ?? "" }, set: { model.shownMachine = $0 })
    }

    /// Only the shown laptop is held open, and a left one is let go of: no control, no AI run going unseen.
    private func hold(_ id: String?) {
        var listening = false
        if let old = held, old != id {
            listening = fleet.tile(old)?.muted == false
            if let tile = fleet.tile(old), tile.inControl { fleet.setControl(false, on: tile) }
            LabNewbie.shared.pauseRun(on: old)
            fleet.windowClosed(old)
        }
        held = id
        if let id { fleet.windowOpened(id) }
        if listening, let id, let tile = fleet.tile(id), tile.isConnected { fleet.setMuted(false, on: tile) }
        fleet.setColumn(ids.count > 1 ? Set(ids) : [])
    }

    private func close() {
        fleet.dropNews()
        if let held {
            LabNewbie.shared.stopRun(on: held)
            fleet.windowClosed(held)
        }
        held = nil
        fleet.setColumn([])
        fleet.stopThisMac()
    }

    private func end() {
        if fleet.state.canStop { fleet.stopWithoutAsking() }
        ids.forEach { fleet.forgetNotices(of: $0) }
        let lab = laptops.rows.filter { ids.contains($0.id) && $0.lab != nil && $0.phase != .idle }.map(\.id)
        window?.close()
        model.sessionEnded()
        Task { for id in lab { await laptops.end(id) } }
    }

    // MARK: Before there is a screen (drawings 12 and 13)

    private var waiting: some View {
        let id = shown ?? ""
        let label = name(id)
        let problem = row?.problem
        let connecting = row?.phase == .starting || row?.phase == .connecting || (fleet.tile(id) != nil && problem == nil)
        return VStack(spacing: 0) {
            LabSessionHeader(title: label, subtitle: model.sessionSubtitle(), mode: { EmptyView() },
                             trailing: AnyView(HStack(spacing: 10) {
                                 // Others may still be recording while this one is gone.
                                 LabRecordingControls(model: model, fleet: fleet, place: .session)
                                 Button(connecting ? "Cancel" : "Close") {
                                     if connecting { Task { await laptops.end(id) } }
                                     window?.close()
                                 }
                                 .buttonStyle(.labPill(.quiet, .medium))
                                 LabAccountButton(cloud: model.cloud)
                             }))
            LabTakeEndedBanner(model: model, fleet: fleet)
            HStack(spacing: 16) {
                if !switches.isEmpty { LabSessionColumn(fleet: fleet, laptops: switches, chosen: chosen) }
                VStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: LabRadius.card, style: .continuous).fill(LabColor.stageDark)
                        if connecting { LabSessionConnecting(laptop: label) }
                        else {
                            LabSessionFailed(laptop: label, problem: problem, openSettings: LabSystemSettings.openLocalNetwork,
                                             retry: problem == .bookingOver || problem == .accessTaken || problem == nil ? nil
                                                : { laptops.dismiss(id); Task { await laptops.refresh(); await laptops.start(id) } })
                        }
                    }
                    LabSessionControls(values: LabSessionControlValues(listenWhy: "Not connected yet.", drawWhy: "Not connected yet.",
                                                                       pointWhy: "Not connected yet.", recordWhy: "Not connected yet.", faded: true),
                                       talk: { compact in AnyView(LabSessionControl(title: compact ? nil : "Hold to talk", symbol: "mic", look: .main,
                                                                                    round: compact).opacity(0.45)) })
                }
                LabSessionSidePanel(camera: nil, tester: "", notes: [], writing: false, clock: "").frame(width: 340)
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
        }
        .background(LabColor.surface)
    }
}

/// System Settings, where Local Network is allowed.
enum LabSystemSettings {
    static func openLocalNetwork() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_LocalNetwork") { NSWorkspace.shared.open(url) }
    }
}

private enum LabMachineMode: String, CaseIterable { case view, control }
private enum LabMachineSheet: String, Identifiable { case typeText, openApp, openURL, openWebsite, closeWebsite, newbie, book; var id: String { rawValue } }

private struct LabMachineContent: View {
    @Environment(\.openWindow) private var openWindow
    @ObservedObject var model: LabModel
    @ObservedObject var hub: LabDeviceHub
    @ObservedObject var fleet: LabControlRoomModel
    @ObservedObject var tile: LabTile
    @ObservedObject private var actions: LabActions
    let switches: [LabSessionSwitch]
    let chosen: Binding<String>
    let endSession: () -> Void
    @StateObject private var controls: LabMachineControls
    @ObservedObject private var newbie = LabNewbie.shared
    @ObservedObject private var tagNames = LabTagNames.shared
    @State private var newbieSmall = false
    /// Close was pressed during a run.
    @State private var askingClose = false
    @State private var quality = LabStreamQuality.auto
    @State private var window: NSWindow?
    @State private var showInspector = false
    @AppStorage("labSessionPanelShown") private var showPanel = true
    @State private var showVolume = false
    @State private var showBrightness = false
    @State private var sheet: LabMachineSheet?
    @State private var actualPixels = false
    /// Under this width the controls are icons.
    @State private var narrow = false
    @State private var noteStartedAt: Int?
    @AppStorage(LabRecordingPrefs.recordCamera) private var recordCamera = true
    @FocusState private var focused: Bool

    init(model: LabModel, hub: LabDeviceHub, fleet: LabControlRoomModel, tile: LabTile, switches: [LabSessionSwitch],
         chosen: Binding<String>, endSession: @escaping () -> Void) {
        self.model = model; self.hub = hub; self.fleet = fleet; self.tile = tile
        self.actions = model.actions
        self.switches = switches; self.chosen = chosen; self.endSession = endSession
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
    private var side: Bool { showInspector || showPanel }

    var body: some View {
        VStack(spacing: 0) {
            header
            LabTakeEndedBanner(model: model, fleet: fleet)
            HStack(spacing: 16) {
                if !switches.isEmpty { LabSessionColumn(fleet: fleet, laptops: switches, chosen: chosen) }
                VStack(spacing: 10) {
                    stageCard
                    sessionControls
                }
                if showInspector {
                    VStack(spacing: 0) {
                        HStack {
                            Text("Laptop details").font(.lab(.heading, .semibold))
                            Spacer()
                            Button { showInspector = false } label: { Image(systemName: "xmark").labIcon(11, .semibold) }
                                .buttonStyle(.labPill(.plain, .mini, round: true)).accessibilityLabel("Close details")
                        }
                        .padding(.horizontal, 16).padding(.top, 10)
                        LabInspector(model: model, fleet: fleet, tile: tile, controls: controls)
                    }
                    .frame(width: 340)
                    .labCard()
                } else if showPanel {
                    sidePanel.frame(width: narrow ? 280 : 340)
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 20)
        }
        .background(LabColor.surface)
        .background {
            GeometryReader { geo in
                Color.clear.onAppear { narrow = geo.size.width < 1200 }
                    .onChange(of: geo.size.width) { _, width in narrow = width < 1200 }
            }
        }
        .background { shortcuts }
        .navigationSubtitle(model.sessionSubtitle())
        .background(LabWindowReader(window: $window, willClose: {}))
        // Minimised, Stop is out of sight: the run waits.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didMiniaturizeNotification)) { note in
            if let minimised = note.object as? NSWindow, minimised === window { newbie.pauseRun(on: tile.id) }
        }
        // A run is never left going with no Stop on show: Close asks first, and however it closes, the run stops.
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
            case .book:
                LabBookingContainer(labs: model.labs, preselect: model.labLaptopID(tile.id)) { sheet = nil }
            }
        }
        .sheet(item: $controls.confirm) { ask in
            LabConfirmSheet(ask: ask, cancel: { controls.confirm = nil }, confirm: { controls.confirmed(ask) })
        }
        .background(Color.clear.sheet(item: $actions.sheet) { which in
            switch which {
            case .prepare(let ids): LabPrepareSheet(actions: actions, fleet: fleet, ids: ids, done: { actions.sheet = nil })
            case .switchNetwork(let id, let ssid):
                LabSwitchSheet(machine: actions.name(id), ssid: ssid, cancel: { actions.sheet = nil }, confirm: {
                    actions.sheet = nil
                    actions.show(LabToast(text: LabNetworkRules.switching(machine: actions.name(id), ssid: ssid), failed: false))
                    hub.requestNetwork(.switchTo(ssid), on: id)
                })
            default: EmptyView()
            }
        })
        .background(Color.clear.sheet(item: $actions.confirm) { ask in
            LabConfirmSheet(ask: ask, cancel: { actions.confirm = nil }, confirm: { actions.confirmed(ask) })
        })
        .task(id: hub.capabilities(for: tile.id).names) { await controls.refreshApps() }
        .task(id: controls.toast?.id) {
            guard controls.toast != nil else { return }
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            if !Task.isCancelled { controls.toast = nil }
        }
        .task(id: fleet.web.openBlockReason([tile.id]) == nil) { model.openPendingWebsite(on: tile.id) }
        .onAppear {
            quality = LabStreamQuality.stored(machine: tile.id)
            registerTalkKey()
            fleet.prepareTalk()
            focused = true
            takeRequest()
        }
        .onChange(of: window) { _, _ in registerTalkKey() }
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
        startControl(fullScreen: fullScreen)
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
        if down, press.characters.lowercased() == "f" { fleet.toggleFullScreen(tile, on: window?.screen); return .handled }
        guard down, let key else { return .ignored }
        switch key {
        case .listen: fleet.setMuted(!tile.muted, on: tile)
        case .draw: fleet.setDrawing(!tile.drawing, on: tile)
        case .pointer: if tile.pointing || fleet.pointerBlockReason(for: tile) == nil { fleet.setPointing(!tile.pointing, on: tile) }
        case .talk: break
        }
        return .handled
    }

    /// Menu-like keys held by buttons that are not seen.
    private var shortcuts: some View {
        Group {
            Button("") { fleet.toggleFullScreen(tile, on: window?.screen) }.keyboardShortcut(LabShortcuts.fullScreen.keyboard)
            Button("") { showInspector.toggle() }.keyboardShortcut(LabShortcuts.inspector.keyboard)
        }
        .opacity(0).accessibilityHidden(true)
    }

    // MARK: Top bar

    private var mode: Binding<LabMachineMode> {
        Binding(get: { tile.inControl || tile.controlPending ? .control : .view }, set: { new in
            if new == .view { return fleet.setControl(false, on: tile) }
            let preference = LabControlOpens(rawValue: UserDefaults.standard.string(forKey: LabControlOpens.key) ?? "") ?? .fullScreen
            startControl(fullScreen: LabControlOpens.opensFullScreen(preference, optionHeld: NSEvent.modifierFlags.contains(.option)))
        })
    }

    /// Full screen opens at the press, and closes again if control is refused (CR45).
    private func startControl(fullScreen: Bool) {
        fleet.takeControl(of: tile, fullScreen: fullScreen)
        if fullScreen, tile.controlPending { fleet.openFullScreen(tile, on: window?.screen) }
    }

    private var header: some View {
        LabSessionHeader(title: tile.label, subtitle: model.sessionSubtitle(), mode: {
            // The one line saying what is not here, where View | Control would be missed.
            if !hub.offers(.control, on: tile.id) {
                Text(LabThisMac.why).font(.lab(.caption)).foregroundStyle(LabColor.muted)
                    .multilineTextAlignment(.center).lineLimit(2).frame(maxWidth: 360).help(LabThisMac.why)
            }
        }, trailing: AnyView(HStack(spacing: 10) {
            if hub.offers(.control, on: tile.id) { modeSwitcher }
            Button(action: endSession) { Text("End session").foregroundStyle(LabColor.red) }
                .buttonStyle(.labPill(.quiet, .medium))
            LabAccountButton(cloud: model.cloud)
        }))
    }

    private var modeSwitcher: some View {
        LabSegmented("Mode", selection: mode, options: LabMachineMode.allCases) { m in
            Text(m == .view ? "View" : "Control")
        }
        .segmentsEnabled { $0 == .view || controlWhy == nil }
        .segmentHelp { $0 == .view ? "Watch only" : (controlWhy ?? "Use its keyboard and mouse. Hold \u{2325} for the other of full screen and this window.") }
        .fixedSize()
    }

    // MARK: Beside the name, on the picture (CR44): only what is wrong

    private var stageCard: some View {
        VStack(spacing: 8) {
            chips.padding(.horizontal, 12).padding(.top, 12)
                .zIndex(1)
            stage
        }
        .background(LabColor.stageDark)
        .clipShape(RoundedRectangle(cornerRadius: LabRadius.card, style: .continuous))
    }

    private var chips: some View {
        HStack(alignment: .top, spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    LabStageChip(text: tile.label)
                    if hub.offers(.control, on: tile.id) {
                        LabStageChip(text: LabSessionRailRules.control(inControl: tile.inControl, pending: tile.controlPending, other: facts.controlledBy))
                    }
                    problems
                }
            }
            Spacer(minLength: 0)
            if let laptop = model.labLaptopID(tile.id), let next = model.takenLater(laptop) { LabStageChip(text: next, look: .warn) }
            LabSectionsBar(fleet: fleet, tile: tile, part: .current)
            if fleet.state != .idle { recordingChip }
        }
    }

    private var recordingChip: some View {
        let words = fleet.state == .starting ? "Starting" : fleet.state == .paused ? "Paused" : "Recording"
        let running = fleet.state.isRunning
        return LabStageChip(text: fleet.state == .starting ? words : "\(words) \(LabConsoleRules.clock(ms: fleet.clockMs))",
                            look: fleet.state == .paused ? .plain : .red,
                            help: running ? (fleet.state == .paused ? "Resume the recording (\u{2318}P)" : "Pause the recording (\u{2318}P)") : nil,
                            action: running ? { fleet.pauseOrResume() } : nil)
    }

    @ViewBuilder private var problems: some View {
        switch state {
        case .running, .inUse, .updateAvailable, .recording, .starting:
            if tile.silentSeconds != nil { LabStageChip(text: tile.isConnected ? "Not responding" : "Reconnecting", look: .warn) }
        default:
            LabStageChip(text: state.word, look: .warn)
        }
        if tile.isConnected {
            let inputSaid = fleet.inputUnavailable(tile) && (tile.recorded || tile.heatMode == .clicks || tile.heatMode == .pointer)
            let missing = hub.missingPermissions(for: tile.id)
            ForEach(LabSessionRailRules.notReady(missing.map(\.name), inputSaid: inputSaid, inputName: SetupPermission.inputMonitoring.name),
                    id: \.name) { item in
                if let p = missing.first(where: { $0.name == item.name }) {
                    let can = controls.blocked(.askPermission(p)) == nil
                    LabStageChip(text: item.words, look: .warn, button: can ? "Ask" : nil, help: "Shows a prompt on \(tile.label)",
                                 action: can ? { controls.send(.askPermission(p)) } : nil)
                }
            }
        }
        if let website = model.websiteProblem(tile.id) { LabStageChip(text: website, look: .warn) }
        // Another laptop being recorded without its clicks: said here too, while it can still be fixed.
        let others = fleet.recordedWithoutInput.filter { $0.id != tile.id }
        if !others.isEmpty {
            let names = others.map(\.label).formatted(.list(type: .and))
            LabStageChip(text: "\(names): clicks are not recorded", look: .warn, button: "Ask") { fleet.askForInput(others) }
        }
    }

    // MARK: The screen and under it

    private var stage: some View {
        LabNewbieFrame(state: newbie.state(on: tile.id), aspect: tile.screenAspect, actualPixels: actualPixels,
                       actions: newbie.actions(on: tile.id, again: { sheet = .newbie }), collapsed: $newbieSmall) {
            LabMachineScreen(model: model, fleet: fleet, tile: tile, controls: controls, actualPixels: $actualPixels,
                             showsCamera: !side, facts: facts,
                             signals: LabMachineSignals(secureInputActive: hub.info(for: tile.id)?.secureInput == true),
                             newbie: newbie.state(on: tile.id))
                .focusable().focused($focused).focusEffectDisabled()
                .onKeyPress(phases: [.down, .up]) { press in handle(press) }
        }
        .overlay(alignment: .top) { ending }
        .overlay(alignment: .bottom) {
            if let toast = actions.toast {
                LabToastView(toast: toast, ask: { actions.send(.askPermission($0.permission), on: [$0.machineID]) }, close: { actions.dismissToast() })
                    .onTapGesture { actions.dismissToast() }.help("Click to dismiss").padding(12)
            }
        }
        .background { Color.clear.labCardPopover(isPresented: $showVolume, name: "Sound") { LabSoundPopover(tile: tile, fleet: fleet, controls: controls) } }
        .background { Color.clear.labCardPopover(isPresented: $showBrightness, name: "Display") { LabDisplayPopover(tile: tile, fleet: fleet, controls: controls) } }
    }

    private var ending: some View {
        TimelineView(.periodic(from: .now, by: 10)) { time in
            if let minutes = LabLaptopsRules.endingSoon(ends: model.bookingEnds(tile.id), now: time.date.timeIntervalSince1970 * 1000) {
                LabEndingNotice(minutes: minutes, bookMore: { sheet = .book }).padding(.top, 14).padding(.horizontal, 14)
            }
        }
    }

    private var sessionControls: some View {
        LabSessionControls(values: LabSessionControlValues(
            talk: hub.offers(.talk, on: tile.id), listen: hub.offers(.listen, on: tile.id), draw: hub.offers(.draw, on: tile.id),
            point: hub.offers(.pointer, on: tile.id), listening: !tile.muted, drawing: tile.drawing, pointing: tile.pointing,
            listenWhy: away, drawWhy: tile.hasScreen ? nil : "There is no picture to draw on yet.",
            pointWhy: tile.pointing ? nil : fleet.pointerBlockReason(for: tile),
            tester: fleet.testerNames[tile.id] ?? "", testerFixed: fleet.session != nil,
            recorded: tile.recorded, recordWhy: fleet.recordBlockReason([tile.id])),
            talk: { compact in AnyView(talk(compact)) },
            testerName: Binding(get: { fleet.testerNames[tile.id] ?? "" }, set: { fleet.testerNames[tile.id] = $0 }),
            listen: { fleet.setMuted(!tile.muted, on: tile) },
            draw: { fleet.setDrawing(!tile.drawing, on: tile) },
            point: { fleet.setPointing(!tile.pointing, on: tile) },
            addSection: AnyView(LabSectionsBar(fleet: fleet, tile: tile, part: .add)),
            more: moreRows,
            record: { model.record(recordable) },
            stop: { fleet.askToStop(in: .session) })
    }

    /// Record takes every laptop of this session that can be recorded now.
    private var recordable: [String] {
        let all = switches.isEmpty ? [tile.id] : switches.map(\.id).filter { fleet.recordBlockReason([$0]) == nil }
        return all.contains(tile.id) ? all : [tile.id]
    }

    /// Not a `Button`: it needs the mouse going down and up.
    private func talk(_ compact: Bool) -> some View {
        LabTalkButton(fleet: fleet, ids: [tile.id], reason: away, fills: false) { talking in
            LabSessionControl(title: compact ? nil : talking ? "Talking" : "Hold to talk", symbol: talking ? "mic.fill" : "mic",
                              look: talking ? .on : .main, round: compact)
        }
    }

    // MARK: Beside the screen

    private var sidePanel: some View {
        let camera: AnyView? = (tile.hasCamera || tile.stillCamera != nil) && !tile.cameraHidden ? AnyView(Group {
            if let image = tile.stillCamera { Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fill) }
            else { LabPictureView(port: tile.cameraPort, gravity: .resizeAspectFill) }
        }) : nil
        return LabSessionSidePanel(
            camera: camera, tester: tile.label, notes: notes, writing: fleet.state.isRunning && tile.recorded,
            clock: LabConsoleRules.clock(ms: fleet.clockMs),
            tagNames: LabTag.named.map { ($0, tagNames.name($0)) },
            storage: fleet.storageLine.map(\.text),
            mark: { fleet.mark($0, scope: .machine(tile.id)) },
            submit: { text in
                fleet.submitNote(text, startedAt: noteStartedAt, device: tile.id)
                return fleet.noteBlockReason == nil
            },
            began: { noteStartedAt = fleet.noteStart() },
            close: { showPanel = false })
    }

    private var notes: [LabSessionNote] {
        fleet.notes(about: tile).map { note in
            let mark = fleet.takeMarks[note.id]
            return LabSessionNote(id: note.id, time: LabConsoleRules.clock(ms: note.atMs), tag: mark?.tag, tagName: mark?.name ?? "", text: note.text)
        }
    }

    // MARK: More (drawing 16): everything else, one press away

    private func moreRows() -> [LabMenuRow] {
        var live: [LabMenuRow] = []
        if fleet.state.isRunning {
            live.append(LabMenuRow(fleet.state == .paused ? "Resume recording" : "Pause recording") { fleet.pauseOrResume() })
        }
        live.append(.toggle("Camera and notes", isOn: showPanel && !showInspector) { showPanel = $0; showInspector = false })
        var first: [LabMenuRow] = []
        let ready = tile.gaze.isReady
        first.append(LabMenuRow(ready ? "Recalibrate eyes (Experimental)" : "Calibrate eyes (Experimental)", id: "gaze",
                                unavailable: fleet.gazeBlockReason(for: tile), help: "The tester follows nine dots, about 15 seconds") { fleet.calibrateGaze(on: tile) })
        if ready {
            first.append(.toggle("Gaze dot (Experimental)", isOn: tile.showGazeDot) { tile.showGazeDot = $0 })
            first.append(LabMenuRow("Turn gaze off") { fleet.stopGaze(on: tile) })
        }
        if fleet.offers(.newbie, on: tile.id) {
            first.append(LabMenuRow("Newbie, the AI tester\u{2026} (Beta)", id: "newbie", unavailable: newbieWhy,
                                    help: "An AI tester tries a task on this laptop") { sheet = .newbie })
        }
        first.append(.toggle("Record without camera", isOn: !recordCamera,
                             unavailable: fleet.session == nil ? nil : "Chosen before the first recording.") { recordCamera = !$0 })
        first.append(.page("Heatmap") { heatRows() })

        var machine: [LabMenuRow] = []
        if hub.offers(.control, on: tile.id) {
            machine.append(.page("Keys, text and clipboard", unavailable: tile.inControl ? nil : "Take control first.") { keyRows() })
        }
        machine.append(.page("Apps and websites") { appRows() })
        if !isThisMac {
            machine.append(LabMenuRow("Sound\u{2026}", unavailable: soundWhy) { showVolume = true })
            machine.append(LabMenuRow("Display\u{2026}", unavailable: screenWhy) { showBrightness = true })
            if let report = hub.network(for: tile.id) {
                machine.append(.page("Wi-Fi") {
                    LabMenuItems.wifi(report, away: away, send: { hub.requestNetwork($0, on: tile.id) },
                                      pick: { actions.sheet = .switchNetwork(tile.id, ssid: $0) })
                })
            }
            machine.append(.page("Power") { LabMenuItems.power(controls.target, keepAwake: controls.keepAwake ?? hub.info(for: tile.id)?.keepAwake ?? false) })
            if hub.canWake(tile.id) { machine.append(LabMenuRow("Wake", unavailable: tile.isConnected ? "It is awake." : nil) { actions.wake(tile.id) }) }
            machine.append(LabMenuRow("Prepare for test\u{2026}", unavailable: away) { actions.openPrepare([tile.id]) })
            machine.append(LabMenuRow("Finish test\u{2026}", unavailable: actions.blockReason(.finish(LabAfterTest()), on: [tile.id])) { actions.finishTest(tile.id) })
            machine.append(LabMenuRow("Show which laptop this is", unavailable: away) { fleet.identify(tile) })
            if case .available = hub.updateDisplay(for: tile.id) { machine.append(LabMenuRow("Update its Lab agent") { fleet.update(tile) }) }
            if !hub.missingPermissions(for: tile.id).isEmpty {
                machine.append(LabMenuRow(LabDeviceRules.showSetupTitle(name: tile.label), unavailable: fleet.showSetupBlockReason(for: tile)) { fleet.showSetup(on: tile) })
            }
        }

        var view: [LabMenuRow] = [.page("Picture") {
            LabPictureMenu.rows(actualPixels: $actualPixels, quality: $quality, qualityNote: fleet.qualityNote(for: tile),
                                displays: displays, display: display)
        }]
        var details = LabMenuRow("Laptop details and permissions") { showInspector = true }
        details.keys = LabShortcuts.inspector.keys
        var full = LabMenuRow("Full screen", unavailable: LabFullScreenRules.openBlockReason(name: tile.label, connected: tile.isConnected,
                                                                                              hasScreen: tile.hasScreen, inControl: tile.inControl)) {
            fleet.toggleFullScreen(tile, on: window?.screen)
        }
        full.keys = LabShortcuts.fullScreen.keys
        var keys = LabMenuRow("Keyboard shortcuts") { openWindow(id: LabShortcutsView.windowID) }
        keys.keys = LabShortcuts.help.keys
        view += [details, full, keys]
        return LabMenuRules.groups([live, first, machine, view])
    }

    private func heatRows() -> [LabMenuRow] {
        var rows = LabHeatmapMode.allCases.map { m in
            LabMenuRow.choice(m.isExperimental ? "\(m.title) (Experimental)" : m.title, id: "mode-\(m.title)", chosen: tile.heatMode == m) { tile.heatMode = m }
        }
        if fleet.inputUnavailable(tile) {
            let mac = LabPlatformCopy.isMacLike(hub.family(for: tile.id))
            rows.append(.note(mac ? "Input Monitoring is off on \(tile.label)" : "\(tile.label) cannot read clicks and keys", id: "input-off"))
            if mac { rows.append(LabMenuRow("Ask on \(tile.label)") { controls.send(.askPermission(.inputMonitoring)) }) }
        }
        return rows
    }

    private var soundWhy: String? {
        let blocked = controls.target.allBlocked([.listAudioOutputs, .setInputVolume(0), .doNotDisturb(true)]) != nil
        return blocked ? LabLevelRules.blockReason(name: tile.label, connected: tile.isConnected, levels: tile.levels) : nil
    }

    private var screenWhy: String? {
        let blocked = controls.target.allBlocked([.nightShift(true), .appearance(.dark), .selectDisplay(id: 0)]) != nil
        return blocked ? LabLevelRules.blockReason(name: tile.label, connected: tile.isConnected, levels: tile.levels) : nil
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

    private func appRows() -> [LabMenuRow] {
        let web = LabMenuItems.website(openWhy: fleet.web.openBlockReason([tile.id]), closable: fleet.web.closeBlockReason([tile.id]) == nil,
                                       line: fleet.web.line(tile.id)) { sheet = $0 ? .closeWebsite : .openWebsite }
        let apps = LabMenuItems.apps(controls.target, apps: controls.apps, openApp: { sheet = .openApp },
                                     openURL: { sheet = .openURL }, refresh: { Task { await controls.refreshApps() } })
        return LabMenuRules.groups([web, apps])
    }
}

// MARK: The screen

struct LabMachineScreen: View {
    @ObservedObject var model: LabModel
    @ObservedObject var fleet: LabControlRoomModel
    @ObservedObject var tile: LabTile
    @ObservedObject var controls: LabMachineControls
    @Binding var actualPixels: Bool
    /// The camera inset on the picture: only while the side panel, which shows it, is shut.
    var showsCamera = true
    let facts: LabMachineFacts
    let signals: LabMachineSignals
    var newbie = LabNewbieViewState()
    @Environment(\.displayScale) private var displayScale
    @State private var gazeSettled = false
    /// Standing notices closed by hand: they come back only after going away.
    @State private var closedNotices: Set<String> = []
    /// The screen's area, to keep the notices under the pens.
    @State private var area = CGSize.zero
    @AppStorage("labCaptureHintShown") private var hintShown = false
    @AppStorage(LabWindowHint.dismissedKey) private var windowHintDismissed = false
    @AppStorage(LabWindowHint.seenKey) private var windowHintSeen = 0
    @State private var windowHintUp = false
    /// Counted once per window, however often the line could show again.
    @State private var windowHintOffered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isThisMac: Bool { tile.id == LabThisMac.id }
    @AppStorage("labThisMacRecordingNoteShown") private var recordingNoteShown = false
    private var windowHintEligible: Bool { !isThisMac && tile.isConnected && tile.hasScreen && !tile.inControl && !tile.controlPending }
    var body: some View {
        GeometryReader { geo in
            ZStack {
                LabColor.stageDark
                if actualPixels, let pixels = fleet.screenSize(of: tile) {
                    ScrollView([.horizontal, .vertical]) { LabStage(fleet: fleet, tile: tile, size: CGSize(width: pixels.width / displayScale, height: pixels.height / displayScale), aim: newbie.mark, showsCamera: showsCamera) }
                } else {
                    LabStage(fleet: fleet, tile: tile, size: LabGeometryRules.fit(aspect: tile.screenAspect, in: geo.size.inset(12)).size, aim: newbie.mark, showsCamera: showsCamera)
                        .clipShape(RoundedRectangle(cornerRadius: LabRadius.note, style: .continuous))
                        .overlay { if tile.inControl { RoundedRectangle(cornerRadius: LabRadius.note, style: .continuous).strokeBorder(LabColor.live, lineWidth: 3).allowsHitTesting(false) } }
                }
                overlays
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .onAppear { area = geo.size }
            .onChange(of: geo.size) { _, size in area = size }
        }
        .overlay(alignment: .top) { topNotices }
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

    private var missingNow: [SetupPermission] { controls.hub.missingPermissions(for: tile.id) }

    private var noticed: LabMachineNoticeRules.Result {
        LabMachineNoticeRules.resolve(.init(machine: tile.label, secureInputActive: signals.secureInputActive,
                                            localInputDuringControl: signals.localInputDuringControl,
                                            screenLocked: facts.locked, controlledByOtherHost: facts.controlledBy,
                                            linkLost: !isThisMac && tile.wasConnected && !tile.isConnected,
                                            inputUnavailable: fleet.inputUnavailable(tile), recording: tile.recorded,
                                            inputHeatmap: tile.heatMode == .clicks || tile.heatMode == .pointer,
                                            mac: LabPlatformCopy.isMacLike(controls.hub.family(for: tile.id)),
                                            missing: missingNow, family: controls.hub.family(for: tile.id),
                                            canAsk: missingNow.first.map { controls.blocked(.askPermission($0)) == nil } ?? false))
    }

    private var topNotices: some View {
        VStack(spacing: 6) {
            LabNoticeStrip(notices: noticed.notices.filter { !closedNotices.contains($0.id) && $0.id != "permission" && $0.id != "otherHost" },
                           stopControlWhy: tile.inControl || tile.controlPending ? nil : "You are not in control.",
                           stopControl: { fleet.setControl(false, on: tile) },
                           wakeWhy: controls.hub.canWake(tile.id) ? nil : "\(tile.label) has not told this Mac its network address.",
                           wake: wake,
                           askInput: { controls.send(.askPermission(.inputMonitoring)) },
                           ask: { controls.send(.askPermission($0)) },
                           close: { closedNotices.insert($0.id) })
                .onChange(of: noticed.notices.map(\.id)) { _, now in closedNotices.formIntersection(now) }
            if fleet.isTalking(toAnyOf: [tile.id]) { LabTalkPill(fleet: fleet) }
            LabMarkPill(fleet: fleet)
            gazeNotice
            if let toast = controls.toast {
                LabToastView(toast: toast, ask: { controls.send(.askPermission($0.permission)) }, close: { controls.toast = nil })
            }
            if let denied = tile.deniedPermission {
                LabToastView(toast: LabToast(text: fleet.notice ?? LabPlatformCopy.refused(denied, controls.hub.family(for: tile.id), machine: tile.label), failed: true,
                                             ask: controls.blocked(.askPermission(denied)) == nil
                                                ? .init(machineID: tile.id, machine: tile.label, permission: denied) : nil),
                             ask: { controls.send(.askPermission($0.permission)) },
                             close: { tile.deniedPermission = nil; fleet.closeNotice() }, hover: { fleet.hoverNotice($0) })
            } else if let notice = fleet.notice {
                LabNoticePill(text: notice, close: { fleet.closeNotice() }, hover: { fleet.hoverNotice($0) })
            }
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
        } else if let lost = fleet.lostWords(tile), tile.silentSeconds != nil || noticed.reconnecting {
            cover("wifi.exclamationmark", lost, "\(LabLivenessRules.lostCheck) The picture is the last one received."
                  + (tile.recorded ? " The recording marks the gap." : "")) { EmptyView() }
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

extension CGSize {
    /// Smaller by `by` on every side, never below nothing.
    func inset(_ by: CGFloat) -> CGSize { CGSize(width: max(0, width - by * 2), height: max(0, height - by * 2)) }
}
