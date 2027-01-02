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
        .background(Color.clear.sheet(isPresented: $model.stopAsked) { stopQuestion })
        .background(Color.clear.sheet(isPresented: $ending) {
            let leaving = laptops.snapshot?.you.role.isHost == false
            let takes = leaving ? [] : laptops.snapshot?.recordings ?? []
            let words = laptops.snapshot.map({ LabLiveRecordRules.endWords($0).joined(separator: "\n\n") })
                ?? (fleet.state == .idle ? "\(LabLaptopsRules.names(ids.map(name))) can then be used by others."
                                         : "The recording is stopped and saved first.")
            if leaving {
                LabAskDialog(title: "Leave the session?", message: "It goes on without you.", confirm: "Leave", destructive: true,
                             cancel: { ending = false }) { ending = false; end() }
            } else {
                LabEndDialog(words: words, takes: takes, me: laptops.myEmail, cancel: { ending = false }) { ending = false; end() }
            }
        })
        .onAppear { hold(shown) }
        .onChange(of: shown) { _, new in hold(new) }
    }

    @ViewBuilder private var stopQuestion: some View {
        if let laptop = shown.flatMap(laptops.laptop(row:)), laptop.rec?.state == "on" {
            LabAskDialog(title: LabLiveRecordRules.stopTitle(laptop.name), message: LabLiveRecordRules.stopWords(tester: laptop.tester),
                         confirm: "Stop recording", destructive: true, cancel: { model.stopAsked = false }) {
                model.stopAsked = false
                Task { await laptops.record([laptop.laptop], on: false) }
            }
        } else {
            // It stopped while the question was coming up.
            Color.clear.onAppear { model.stopAsked = false }
        }
    }

    private var title: String { shown.map(name) ?? "Session" }

    private func name(_ id: String) -> String { fleet.tile(id)?.label ?? laptops.rows.first { $0.id == id }?.name ?? "the laptop" }

    private var ids: [String] { model.live.laptopIDs }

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
        window?.close()
        model.live.end()
    }

    // MARK: Before there is a screen (drawings 12 and 13)

    private var waiting: some View {
        let id = shown ?? ""
        let label = name(id)
        let problem = row?.problem
        let connecting = row?.phase == .starting || row?.phase == .connecting || (fleet.tile(id) != nil && problem == nil)
        return VStack(spacing: 0) {
            LabSessionHeader(title: model.liveName, subtitle: model.sessionHost(), mode: { EmptyView() },
                             trailing: AnyView(HStack(spacing: 10) {
                                 // Others may still be recording while this one is gone.
                                 LabRecordingControls(model: model, fleet: fleet, place: .session)
                                 Button(connecting ? "Cancel" : "Close") {
                                     if connecting { model.live.leave(id) }
                                     window?.close()
                                 }
                                 .buttonStyle(.labPill(.quiet, .medium))
                                 LabAccountButton(cloud: model.cloud)
                             }))
            LabTakeEndedBanner(model: model, fleet: fleet)
            HStack(spacing: 16) {
                if !switches.isEmpty { LabSessionColumn(fleet: fleet, laptops: switches, lab: { laptops.columnWord($0) }, chosen: chosen) }
                VStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: LabRadius.card, style: .continuous).fill(LabColor.stageDark)
                        if connecting { LabSessionConnecting(laptop: label) }
                        else {
                            LabSessionFailed(laptop: label, problem: problem, openSettings: LabSystemSettings.openLocalNetwork,
                                             retry: problem == .bookingOver || problem == .accessTaken || problem == nil ? nil
                                                : { model.live.retry(id) })
                        }
                    }
                    LabSessionControls(values: LabSessionControlValues(listenWhy: "Not connected yet.", drawWhy: "Not connected yet.",
                                                                       pointWhy: "Not connected yet.", recordWhy: "Not connected yet.", faded: true),
                                       talk: { compact in AnyView(LabSessionControl(title: compact ? nil : "Hold to talk", symbol: "mic", look: .main,
                                                                                    round: compact)) })
                }
                LabSidePanel(tab: .constant(.crew)) { LabSessionSidePanel(notes: [], writing: false, clock: "") }
                    .disabled(true).frame(width: 340)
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
    @ObservedObject private var laptops: LabLaptopSessions
    @ObservedObject private var actions: LabActions
    let switches: [LabSessionSwitch]
    let chosen: Binding<String>
    let endSession: () -> Void
    @StateObject private var controls: LabMachineControls
    @ObservedObject private var newbie = LabNewbie.shared
    @ObservedObject private var tagNames = LabTagNames.shared
    @State private var newbieSmall = false
    /// Close was pressed during a run.
    @State private var endingClosed: Set<String> = []
    @State private var askingClose = false
    @State private var quality = LabStreamQuality.auto
    @State private var window: NSWindow?
    @State private var showInspector = false
    @AppStorage("labSessionPanelShown") private var showPanel = true
    /// The picture's width, for the words beside it.
    @State private var stageWidth: CGFloat = 1000
    @State private var showRecordOptions = false
    @ObservedObject private var live: LabLiveSession
    @State private var sheet: LabMachineSheet?
    @State private var actualPixels = false
    /// Under this width the controls are icons.
    @State private var narrow = false
    @State private var noteStartedAt: Int?
    @AppStorage(LabRecordingPrefs.recordCamera) private var recordCamera = true
    @AppStorage(LabRecordingPrefs.recordMic) private var recordMic = true
    @FocusState private var focused: Bool

    init(model: LabModel, hub: LabDeviceHub, fleet: LabControlRoomModel, tile: LabTile, switches: [LabSessionSwitch],
         chosen: Binding<String>, endSession: @escaping () -> Void) {
        self.model = model; self.hub = hub; self.fleet = fleet; self.tile = tile
        self.actions = model.actions
        self.laptops = model.laptops
        self.live = model.live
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
    var body: some View {
        VStack(spacing: 0) {
            header
            LabTakeEndedBanner(model: model, fleet: fleet)
            HStack(spacing: 16) {
                if !switches.isEmpty { LabSessionColumn(fleet: fleet, laptops: switches, lab: { laptops.columnWord($0) }, chosen: chosen) }
                VStack(spacing: 10) {
                    stageCard
                    sessionControls
                }
                if showPanel { sidePanel.frame(width: narrow ? 290 : 340) }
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
        let sessions = laptops, tagNames = self.tagNames
        LabMarkKeys.shared.register(window, fleet: fleet, captured: { [weak tile] in
            MainActor.assumeIsolated { tile?.captured == true }
        }, lab: { [weak sessions] tag, check in
            MainActor.assumeIsolated {
                guard let sessions, sessions.records(id), let laptop = sessions.laptopID(id) else { return false }
                if !check { Task { await sessions.say("say", ["laptop": .text(laptop), "kind": .text("note"), "text": .text(tagNames.name(tag))]) } }
                return true
            }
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
            Button("") { showInspector.toggle(); if showInspector { showPanel = true; live.panel = .laptop } }.keyboardShortcut(LabShortcuts.inspector.keyboard)
        }
        .opacity(0).accessibilityHidden(true)
    }

    // MARK: Top bar

    private var mode: Binding<LabMachineMode> {
        Binding(get: { tile.inControl || tile.controlPending ? .control : .view }, set: { new in
            if new == .view { return fleet.setControl(false, on: tile) }
            startControl(fullScreen: true)
        })
    }

    /// Full screen opens at the press, and closes again if control is refused (CR45).
    private func startControl(fullScreen: Bool) {
        fleet.takeControl(of: tile, fullScreen: fullScreen)
        if fullScreen, tile.controlPending { fleet.openFullScreen(tile, on: window?.screen) }
    }

    private var header: some View {
        LabSessionHeader(title: model.liveName, subtitle: model.sessionHost(), back: { window?.performClose(nil) }, mode: {
            // The one line saying what is not here, where View | Control would be missed.
            if !hub.offers(.control, on: tile.id) {
                Text(LabThisMac.why).font(.lab(.caption)).foregroundStyle(LabColor.muted)
                    .multilineTextAlignment(.center).lineLimit(2).frame(maxWidth: 360).help(LabThisMac.why)
            }
        }, trailing: AnyView(HStack(spacing: 10) {
            if hub.offers(.control, on: tile.id), drives { modeSwitcher }
            recordBoth
            Button(action: endSession) { Text(laptops.snapshot?.you.role.isHost == false ? "Leave" : "End session").foregroundStyle(LabColor.red) }
                .buttonStyle(.labPill(.quiet, .medium))
            if !showPanel {
                Button { showPanel = true } label: { LabIconLabel(title: "Panel", symbol: "person.2") }
                    .buttonStyle(.labPill(.quiet, .medium)).help("Show the side panel")
            }
            LabAccountButton(cloud: model.cloud)
        }))
    }

    /// "Record both": the laptops of this session that are not recording, together.
    @ViewBuilder private var recordBoth: some View {
        if !switches.isEmpty {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                if server != nil, let all = LabLiveRecordRules.recordAll(laptops.snapshot?.laptops ?? [], now: laptops.serverNow), drives {
                    Button(all.words) { Task { await laptops.record(all.ids, on: true, camera: recordCamera, microphone: recordMic) } }
                        .buttonStyle(.labPill(.quiet, .medium))
                } else if server == nil {
                    let ids = switches.map(\.id).filter { fleet.recordBlockReason([$0]) == nil }
                    if ids.count > 1 {
                        Button(ids.count == 2 ? "Record both" : "Record all \(ids.count)") { model.record(ids) }.buttonStyle(.labPill(.quiet, .medium))
                    }
                }
            }
            .fixedSize()
        }
    }

    private var modeSwitcher: some View {
        LabSegmented("Mode", selection: mode, options: LabMachineMode.allCases) { m in
            Text(m == .view ? "View" : "Control")
        }
        .segmentsEnabled { $0 == .view || controlWhy == nil }
        .segmentHelp { $0 == .view ? "Watch only" : (controlWhy ?? "Use its keyboard and mouse, in full screen.") }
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
        .background {
            GeometryReader { geo in
                Color.clear.onAppear { stageWidth = geo.size.width }.onChange(of: geo.size.width) { _, new in stageWidth = new }
            }
        }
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
                    recordNotice
                    reachNotices
                    problems
                }
            }
            Spacer(minLength: 0)
            if let laptop = model.labLaptopID(tile.id), let next = model.takenLater(laptop) { LabStageChip(text: next, look: .warn) }
            if let server {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    HStack(spacing: 8) {
                        LabLiveSectionsBar(sessions: laptops, laptop: server, part: .current, captured: tile.captured)
                        if let chip = LabLiveRecordRules.chip(server, now: laptops.serverNow) { LabStageChip(text: chip, look: .red) }
                    }
                }
            } else {
                LabSectionsBar(fleet: fleet, tile: tile, part: .current)
                if fleet.state != .idle { recordingChip }
            }
            fullScreenButton
        }
    }

    /// This laptop, when it records itself (CR46).
    private var server: LabLiveLaptop? { laptops.records(tile.id) ? inSession : nil }

    /// Locked, its screen off, on battery: what a lab laptop says of itself (LA15).
    @ViewBuilder private var reachNotices: some View {
        if let l = inSession {
            ForEach(LabWords.reach(l.name, locked: l.locked, screenOff: l.screenOff, onBattery: l.onBattery), id: \.self) { words in
                if words == LabWords.screenOff(l.name), drives, controls.blocked(.displayWake) == nil {
                    LabStageChip(text: words, look: .warn, button: "Wake screen") { controls.send(.displayWake) }
                } else {
                    LabStageChip(text: words, look: .warn)
                }
            }
        }
    }

    /// What is wrong with recording, or where this recording goes, said before Record is pressed.
    @ViewBuilder private var recordNotice: some View {
        if let refused = laptops.refused, laptops.refusedCode == "host_workdrive" || laptops.refusedCode == "host_upload" {
            LabStageChip(text: refused, look: .warn, button: "Open website") {
                laptops.forgetRefusal()
                if let url = LabLaptopSessions.websiteLive { NSWorkspace.shared.open(url) }
            }
        } else if let refused = laptops.refused, server != nil {
            LabStageChip(text: refused, look: .warn, button: "OK") { laptops.forgetRefusal() }
        }
        if let server {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                if let words = LabLiveRecordRules.notice(server, now: laptops.serverNow) { LabStageChip(text: words, look: .warn) }
            }
        } else if model.cloud.account.signedIn, fleet.state == .idle, drives {
            LabStageChip(text: LabLiveRecordRules.savedOnMac)
        }
    }

    private var recordingChip: some View {
        let words = fleet.state == .starting ? "Starting" : "Recording"
        return LabStageChip(text: fleet.state == .starting ? words : "\(words) \(LabConsoleRules.clock(ms: fleet.clockMs))", look: .red)
    }

    /// With its words, as on the website; its picture alone when the row has no room for them.
    private var fullScreenButton: some View {
        let why = LabFullScreenRules.openBlockReason(name: tile.label, connected: tile.isConnected, hasScreen: tile.hasScreen,
                                                     inControl: tile.inControl)
        let compact = stageWidth < ((server.map { $0.rec?.state == "on" } ?? (fleet.state != .idle)) ? 700 : 560)
        return Button { fleet.toggleFullScreen(tile, on: window?.screen) } label: {
            if compact {
                Image(systemName: "viewfinder").labIcon(13, .semibold)
            } else {
                LabIconLabel(title: "Full screen", symbol: "viewfinder", iconSize: 13)
            }
        }
        .buttonStyle(.labPill(.white, .small, round: compact))
        .fixedSize()
        .accessibilityLabel("Full screen")
        .unavailable(because: why).help(why ?? "Full screen (\(LabShortcuts.fullScreen.keys))")
    }

    @ViewBuilder private var problems: some View {
        switch state {
        case .running, .inUse, .updateAvailable, .recording, .starting:
            if tile.silentSeconds != nil { LabStageChip(text: tile.isConnected ? "Not responding" : "Reconnecting", look: .warn) }
        default:
            LabStageChip(text: state.word, look: .warn)
        }
        if tile.isConnected {
            let inputSaid = fleet.inputUnavailable(tile) && (tile.recorded || tile.heat.readsInput)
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
                             facts: facts,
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
    }

    private var ending: some View {
        TimelineView(.periodic(from: .now, by: 10)) { time in
            let ends = model.bookingEnds(tile.id)
            if let minutes = LabLaptopsRules.endingSoon(ends: ends, now: time.date.timeIntervalSince1970 * 1000) {
                // Closed once for this laptop, this end and this notice: a longer booking says it again.
                let key = "\(tile.id):\(minutes):\(ends ?? 0)"
                if !endingClosed.contains(key) {
                    LabEndingNotice(laptop: tile.label, minutes: minutes, bookMore: { sheet = .book }, close: { endingClosed.insert(key) })
                        .padding(.top, 14).padding(.horizontal, 14)
                }
            }
        }
    }

    private var sessionControls: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in controlRow }.frame(height: 52)
    }

    private var controlRow: some View {
        let button = server.map { LabLiveRecordRules.button($0, now: laptops.serverNow) }
        return LabSessionControls(values: LabSessionControlValues(
            talk: hub.offers(.talk, on: tile.id), listen: hub.offers(.listen, on: tile.id), draw: hub.offers(.draw, on: tile.id) && drives,
            point: hub.offers(.pointer, on: tile.id) && drives, listening: !tile.muted, drawing: tile.drawing, pointing: tile.pointing,
            listenWhy: away, drawWhy: away ?? (tile.hasScreen ? nil : "There is no picture to draw on yet."),
            pointWhy: tile.pointing ? nil : fleet.pointerBlockReason(for: tile),
            recorded: button?.stop ?? tile.recorded, recordWhy: button == nil ? away ?? fleet.recordBlockReason([tile.id]) : nil,
            record: drives, server: button, faded: away != nil && !tile.recorded),
            talk: { compact in AnyView(talk(compact)) },
            listen: { fleet.setMuted(!tile.muted, on: tile) },
            draw: { fleet.setDrawing(!tile.drawing, on: tile) },
            point: { fleet.setPointing(!tile.pointing, on: tile) },
            addSection: { compact in
                server.map { AnyView(LabLiveSectionsBar(sessions: laptops, laptop: $0, part: .add, captured: tile.captured, compact: compact)) }
                    ?? AnyView(LabSectionsBar(fleet: fleet, tile: tile, compact: compact, part: .add))
            },
            recordOptions: AnyView(recordOptions),
            showOptions: $showRecordOptions,
            record: {
                guard let server, let button else { return model.record(recordable) }
                Task { await laptops.record([server.laptop], on: button.on, camera: recordCamera, microphone: recordMic) }
            },
            stop: {
                if server == nil { fleet.askToStop(in: .session) } else { model.stopAsked = true }
            })
    }

    /// Record takes the open laptop (lab-same.md, "Settled differences"); "Record both" at the top starts the rest.
    private var recordable: [String] { [tile.id] }

    /// Not a `Button`: it needs the mouse going down and up.
    private func talk(_ compact: Bool) -> some View {
        LabTalkButton(fleet: fleet, ids: [tile.id], reason: away, fills: false) { talking in
            LabSessionControl(title: compact ? nil : talking ? "Talking" : "Hold to talk", symbol: talking ? "mic.fill" : "mic",
                              look: talking ? .on : .main, round: compact)
        }
    }

    /// Camera and microphone in the recording, behind the arrow beside Record.
    private var recordOptions: some View {
        let why = server != nil || fleet.session == nil ? nil : "Chosen before the first recording."
        return VStack(alignment: .leading, spacing: 14) {
            Text("Record").font(.lab(.caption, .semibold)).foregroundStyle(LabColor.muted)
            Toggle("Camera", isOn: $recordCamera).toggleStyle(.labSwitch)
            if server.map({ laptops.offersMicrophone($0.laptop) }) ?? true { Toggle("Microphone", isOn: $recordMic).toggleStyle(.labSwitch) }
            if let why { Text(why).font(.lab(.caption)).foregroundStyle(LabColor.muted) }
        }
        .font(.lab(.small, .semibold))
        .disabled(why != nil)
        .padding(16).frame(width: 240, alignment: .leading)
        .labPopover()
    }

    // MARK: Beside the screen (CR47)

    private var sidePanel: some View {
        let tabs = LabLiveRules.panels(laptops.snapshot?.you.role)
        let tab = tabs.contains(live.panel) ? live.panel : .crew
        return LabSidePanel(tab: $live.panel, close: { showPanel = false }, tabs: tabs) {
            switch tab {
            case .crew:
                if let snapshot = laptops.snapshot, let laptop = laptops.laptopID(tile.id), snapshot.laptops.contains(where: { $0.laptop == laptop }) {
                    LabCrewPanel(sessions: laptops, snapshot: snapshot, laptop: laptop,
                                 tagNames: LabTag.named.map { ($0, tagNames.name($0)) })
                } else {
                    crew
                }
            case .test:
                LabTestPanel(fleet: fleet, tile: tile, actions: actions, tester: inSession?.tester ?? tester, newbieWhy: newbieWhy,
                             newbie: { sheet = .newbie }, server: testServer)
            case .heatmap:
                LabHeatPanel(fleet: fleet, tile: tile) { controls.send(.askPermission(.inputMonitoring)) }
            case .laptop:
                if showInspector { details } else { laptop }
            }
        }
    }

    /// A moderator watches, listens, talks, writes and sees the heatmap (CR47).
    private var drives: Bool { laptops.snapshot?.you.role.mayDrive ?? true }

    /// This laptop as the lab's session has it.
    private var inSession: LabLiveLaptop? { laptops.laptop(row: tile.id) }

    private var testServer: LabTestServer? {
        guard let l = inSession, laptops.snapshot?.you.role.mayDrive == true else { return nil }
        return LabTestServer(tester: l.tester ?? "",
                             rename: { name in Task { await laptops.say("tester", ["laptop": .text(l.laptop), "label": .text(name)]) } },
                             next: { Task { await laptops.say("next", ["laptop": .text(l.laptop), "round": .number(Double(l.round ?? 0))]) } })
    }

    private var tester: String {
        let typed = fleet.testerNames[tile.id] ?? ""
        if !typed.isEmpty { return typed }
        return LabDeviceViewRules.testerLabel(typed: nil, index: fleet.tiles.firstIndex { $0.id == tile.id } ?? 0)
    }

    private var laptop: some View {
        LabLaptopPanel(fleet: fleet, tile: tile, hub: hub, controls: controls, open: LabLaptopPanelActions(
            typeText: { sheet = .typeText }, openApp: { sheet = .openApp }, openURL: { sheet = .openURL },
            website: { sheet = $0 ? .closeWebsite : .openWebsite },
            pickNetwork: { actions.sheet = .switchNetwork(tile.id, ssid: $0) },
            details: { showInspector = true }, wake: { actions.wake(tile.id) }))
    }

    /// Details and permissions: also which laptop this is, the picture, and its agent.
    private var details: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button { showInspector = false } label: { Image(systemName: "chevron.left").labIcon(11, .semibold) }
                    .buttonStyle(.labPill(.quiet, .mini, round: true)).accessibilityLabel("Back to Laptop")
                Text("Details and permissions").font(.lab(.small, .semibold))
                Spacer()
            }
            if tile.id != LabThisMac.id {
                HStack(spacing: 6) {
                    Button("Show which laptop") { fleet.identify(tile) }.buttonStyle(.labPill(.quiet, .mini)).unavailable(because: away)
                    LabMenuButton(name: "Picture", rows: {
                        LabPictureMenu.rows(actualPixels: $actualPixels, quality: $quality, qualityNote: fleet.qualityNote(for: tile),
                                            displays: displays, display: display)
                    }) { LabMenuLabel(title: "Picture") }
                    .buttonStyle(.labPill(.quiet, .mini))
                    Spacer()
                }
                if case .available = hub.updateDisplay(for: tile.id) {
                    Button("Update its Lab agent") { fleet.update(tile) }.buttonStyle(.labPill(.quiet, .mini))
                }
                if !hub.missingPermissions(for: tile.id).isEmpty {
                    Button(LabDeviceRules.showSetupTitle(name: tile.label)) { fleet.showSetup(on: tile) }
                        .buttonStyle(.labPill(.quiet, .mini)).unavailable(because: fleet.showSetupBlockReason(for: tile))
                }
            }
            LabInspector(model: model, fleet: fleet, tile: tile, controls: controls)
                .background(LabColor.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private var crew: some View {
        let writing = fleet.state.isRunning && tile.recorded
        return LabSessionSidePanel(
            notes: writing ? notes : (live.unsaved[tile.id] ?? []) + notes, writing: writing,
            clock: LabConsoleRules.clock(ms: fleet.clockMs),
            tagNames: LabTag.named.map { ($0, tagNames.name($0)) },
            storage: fleet.storageLine.map(\.text),
            mark: { fleet.mark($0, scope: .machine(tile.id)) },
            submit: { text in
                guard writing else {
                    live.unsaved[tile.id, default: []].append(LabSessionNote(id: UUID(), time: "Not saved", tag: nil, tagName: "",
                                                                             text: text.trimmingCharacters(in: .whitespacesAndNewlines)))
                    return true
                }
                fleet.submitNote(text, startedAt: noteStartedAt, device: tile.id)
                return fleet.noteBlockReason == nil
            },
            began: { noteStartedAt = fleet.noteStart() })
    }

    private var notes: [LabSessionNote] {
        fleet.notes(about: tile).map { note in
            let mark = fleet.takeMarks[note.id]
            return LabSessionNote(id: note.id, time: LabConsoleRules.clock(ms: note.atMs), tag: mark?.tag, tagName: mark?.name ?? "", text: note.text)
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
                                            inputHeatmap: tile.heat.readsInput,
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
            cover("moon", LabWords.asleep(tile.label) + ".", "Wake may not work on this network.") {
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
