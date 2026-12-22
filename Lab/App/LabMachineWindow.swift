//
//  LabMachineWindow.swift
//
//  One machine in a window of its own (docs/specs/lab-machines.md, "The machine window"): the toolbar (View / Control,
//  Hold to talk, Listen, Draw, Record, Send keys, Volume, Brightness, Power, Full screen, Inspector), the screen filling
//  the window, and the inspector (⌥⌘I). View mode only watches; in Control mode a click on the screen captures the keyboard
//  and pointer and ⌃⌥ gives them back (`LabCaptureRules`, `LabControlViews.swift`). Notices and the Picture menu are
//  `LabMachineNotices.swift`.
//
import AppKit
import SwiftUI

struct LabMachineWindow: View {
    @ObservedObject var model: LabModel
    let deviceID: String?
    /// The tester's screens; empty until the device reports them.
    var displays: [LabDisplayInfo] = []
    var signals = LabMachineSignals()

    var body: some View {
        Group {
            if let deviceID, let tile = model.fleet.tile(deviceID) {
                LabMachineContent(model: model, fleet: model.fleet, tile: tile, displays: displays, signals: signals)
            } else {
                Text("This machine is no longer paired.").font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 900, minHeight: 560)
    }
}

private enum LabMachineMode: String, CaseIterable { case view, control }

private struct LabMachineContent: View {
    @ObservedObject var model: LabModel
    @ObservedObject var fleet: LabControlRoomModel
    @ObservedObject var tile: LabTile
    let displays: [LabDisplayInfo]
    let signals: LabMachineSignals
    @State private var quality = LabStreamQuality.auto
    @State private var display: UInt32?
    @State private var window: NSWindow?
    @State private var showInspector = false
    @State private var showVolume = false
    @State private var showBrightness = false
    @State private var typing = false
    @State private var actualPixels = false
    @FocusState private var focused: Bool

    private var away: String? { tile.isConnected ? nil : "\(tile.label) is not connected." }

    var body: some View {
        let state = model.state(of: tile)
        LabMachineScreen(model: model, fleet: fleet, tile: tile, actualPixels: $actualPixels,
                         quality: $quality, displays: displays, display: $display, signals: signals)
            .focusable().focused($focused).focusEffectDisabled()
            .onKeyPress(phases: [.down, .up]) { press in handle(press) }
            .inspector(isPresented: $showInspector) {
                LabInspector(model: model, fleet: fleet, tile: tile).inspectorColumnWidth(min: 250, ideal: 280, max: 360)
            }
            .navigationTitle(tile.label)
            .navigationSubtitle([state.word, tile.roundTripMs.map { "\($0) ms" }].compactMap { $0 }.joined(separator: " \u{00B7} "))
            .toolbar { toolbar }
            .background(LabWindowReader(window: $window, willClose: { fleet.windowClosed(tile.id) }))
            .sheet(isPresented: $typing) { LabTypeTextSheet(fleet: fleet, tile: tile) { typing = false } }
            .onAppear {
                quality = LabStreamQuality.stored(machine: tile.id)
                fleet.windowOpened(tile.id)
                focused = true
                takeRequest()
            }
            .onDisappear { fleet.windowClosed(tile.id) }
            .onChange(of: fleet.controlRequests[tile.id]) { _, _ in takeRequest() }
            .onChange(of: tile.isConnected) { _, _ in takeRequest() }
            .onChange(of: quality) { _, new in qualityChanged(new) }
            // TODO(protocol): a chosen `display` must switch the stream; nothing carries it yet.
            .onChange(of: tile.inControl) { _, on in
                guard on, tile.wantsFullScreen else { return }
                tile.wantsFullScreen = false
                fleet.toggleFullScreen(tile, on: window?.screen)
            }
    }

    private var controlWhy: String? {
        away ?? LabMachineNoticeRules.controlBlockReason(controlledByOtherHost: tile.facts.controlledBy)
    }

    private func qualityChanged(_ new: LabStreamQuality) {
        new.store(machine: tile.id)
        // TODO(protocol): restart or retune the running session with `new.settings`. The session command carries only
        // name and preview, so the model should read `LabStreamQuality.stored(machine:)` when it starts a full session.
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
            if down { if away == nil { fleet.beginTalk(to: tile.id) } } else { fleet.endTalk() }
            return .handled
        }
        guard down else { return .ignored }
        switch press.characters.lowercased() {
        case "m": fleet.setMuted(!tile.muted, on: tile); return .handled
        case "d": fleet.setDrawing(!tile.drawing, on: tile); return .handled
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

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            GreenroomSegmented("Mode", selection: mode, options: LabMachineMode.allCases, toolbar: true) { m in
                Text(m == .view ? "View" : "Control")
            }
            .segmentsEnabled { $0 == .view || controlWhy == nil }
            .segmentHelp { $0 == .view ? "Watch only" : (controlWhy ?? "Use its keyboard and mouse. Hold \u{2325} for the other of full screen and this window.") }
        }
        ToolbarItemGroup(placement: .primaryAction) {
            LabHoldToTalk(fleet: fleet, ids: [tile.id], reason: away) {
                Label("Hold to talk", systemImage: tile.talking ? "mic.fill" : "mic").padding(.horizontal, 4)
            }
            Button { fleet.setMuted(!tile.muted, on: tile) } label: { Label("Listen", systemImage: tile.muted ? "headphones" : "headphones.circle.fill") }
                .unavailable(because: away).help(away ?? (tile.muted ? "Listen to \(tile.label) (M)" : "Stop listening. It is still recorded. (M)"))
                .accessibilityAddTraits(tile.muted ? [] : .isSelected)
            let drawWhy = tile.hasScreen ? nil : "There is no picture to draw on yet."
            Button { fleet.setDrawing(!tile.drawing, on: tile) } label: { Label("Draw", systemImage: tile.drawing ? "pencil.tip.crop.circle.fill" : "pencil.tip.crop.circle") }
                .unavailable(because: drawWhy).help(drawWhy ?? "Draw on its screen (D)")
            record
            Spacer()
            Menu { LabPictureMenuItems(actualPixels: $actualPixels, quality: $quality, displays: displays, display: $display) }
                label: { Label("Picture", systemImage: "photo") }
                .help("Size, quality and screen of the picture")
            if tile.inControl {
                Menu {
                    ForEach(LabSendKey.allCases) { key in
                        Button("\(key.title)  \(key.symbols)") { fleet.send([key.stroke], to: tile) }
                    }
                    Divider()
                    Button("Type text\u{2026}") { typing = true }
                    LabFadedItem(title: "Send clipboard")
                    LabFadedItem(title: "Get clipboard")
                    Text(LabAgentNeeds.reason)
                } label: { Label("Send keys", systemImage: "keyboard") }
                    .help("Keys macOS keeps for itself, and typing a text")
            }
            let levelsWhy = LabLevelRules.blockReason(name: tile.label, connected: tile.isConnected, levels: tile.levels)
            Button { showVolume = true } label: { Label("Volume", systemImage: "speaker.wave.2") }
                .unavailable(because: levelsWhy).help(levelsWhy ?? "Its sound")
                .popover(isPresented: $showVolume, arrowEdge: .bottom) { LabLevelsView(tile: tile, model: fleet) }
            Button { showBrightness = true } label: { Label("Brightness", systemImage: "sun.max") }
                .unavailable(because: levelsWhy).help(levelsWhy ?? "Its screen")
                .popover(isPresented: $showBrightness, arrowEdge: .bottom) { LabLevelsView(tile: tile, model: fleet) }
            Button {} label: { Label("Power", systemImage: "power") }.unavailable(because: LabAgentNeeds.reason)
            let fullWhy = tile.inControl ? nil : "Switch to Control first: full screen is for using this machine."
            Button { fleet.toggleFullScreen(tile, on: window?.screen) } label: { Label("Full screen", systemImage: "arrow.up.left.and.arrow.down.right") }
                .unavailable(because: fullWhy).help(fullWhy ?? "Full screen (\u{2303}\u{2318}F)")
                .keyboardShortcut("f", modifiers: [.control, .command])
            Button { showInspector.toggle() } label: { Label("Inspector", systemImage: "sidebar.right") }
                .keyboardShortcut("i", modifiers: [.option, .command]).help("Inspector (\u{2325}\u{2318}I)")
        }
    }

    @ViewBuilder private var record: some View {
        if tile.recorded {
            Button { fleet.stop() } label: { Label("Stop", systemImage: "stop.fill") }.help("Stop the recording")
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
    @Binding var actualPixels: Bool
    @Binding var quality: LabStreamQuality
    let displays: [LabDisplayInfo]
    @Binding var display: UInt32?
    let signals: LabMachineSignals
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @State private var dragOffset: CGSize = .zero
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
        .overlay(alignment: .bottomLeading) { pill }
        .overlay(alignment: .topLeading) { if tile.recorded { LabRecPill(ms: fleet.clockMs, paused: fleet.state == .paused).padding(12) } }
        .overlay(alignment: .top) { topNotices }
    }

    private var noticed: LabMachineNoticeRules.Result {
        LabMachineNoticeRules.resolve(.init(machine: tile.label, secureInputActive: signals.secureInputActive,
                                            localInputDuringControl: signals.localInputDuringControl,
                                            screenLocked: tile.facts.locked, controlledByOtherHost: tile.facts.controlledBy,
                                            linkLost: tile.wasConnected && !tile.isConnected))
    }

    private var topNotices: some View {
        VStack(spacing: 6) {
            LabNoticeStrip(notices: noticed.notices,
                           stopControlWhy: tile.inControl || tile.controlPending ? nil : "You are not in control.",
                           stopControl: { fleet.setControl(false, on: tile) })
            if let notice = fleet.notice { floatingText(notice) }
        }
        .padding(.top, 10).padding(.horizontal, 10)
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
                camera(in: rect)
                LabPenLayer(tile: tile, annotation: tile.annotation, reference: reference).frame(width: size.width, height: size.height)
                if tile.inControl { LabControlCapture(tile: tile, model: fleet).frame(width: size.width, height: size.height) }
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
        AnnotationToolbarView(model: tile.annotation,
                              onWhiteboard: { tile.annotation.say("The whiteboard is Greenroom\u{2019}s; in the lab you draw over the tester\u{2019}s own screen.") },
                              onDone: { fleet.closeDrawing(on: tile) })
            .tint(Brand.green)
            .scaleEffect(min(1, width / 580), anchor: .top)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.top, 6)
    }

    // MARK: Edge states

    /// Link lost, a permission gone or a calibration running. Locked and someone else in control are notices.
    @ViewBuilder private var overlays: some View {
        if noticed.reconnecting {
            cover("wifi.exclamationmark", "Reconnecting\u{2026}",
                  "Control and talk come back by themselves." + (tile.recorded ? " The recording marks the gap." : "")) { EmptyView() }
        } else if !tile.facts.locked, let o = LabTileStateRules.overlay(link: tile.link, hasScreen: tile.hasScreen, problem: tile.problem,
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

    private var pill: some View {
        Menu {
            LabPictureMenuItems(actualPixels: $actualPixels, quality: $quality, displays: displays, display: $display)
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

    var body: some View {
        let live = tile.drawing && annotation.tool != .pointer
        LabAnnotationCanvas(tile: tile, reference: reference, active: live).allowsHitTesting(live)
    }
}

// MARK: Type text

struct LabTypeTextSheet: View {
    let fleet: LabControlRoomModel
    let tile: LabTile
    let done: () -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Type text on \(tile.label)").font(.system(size: 17, weight: .bold))
            Text("Sent as key presses of a US keyboard, into whatever has the cursor there. Another layout may change some symbols.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $text).font(.system(size: 12, design: .monospaced)).focused($focused)
                .frame(height: 90).padding(4)
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1))
                .accessibilityLabel("Text to type")
            HStack {
                Spacer()
                Button("Cancel", action: done).keyboardShortcut(.cancelAction)
                let why = tile.inControl ? LabTypeRules.blockReason(text) : "Take control first."
                Button("Type it") { fleet.send(LabTypeRules.strokes(for: text).strokes, to: tile); done() }
                    .buttonStyle(.borderedProminent).tint(Brand.buttonFill).unavailable(because: why)
            }
        }
        .padding(22).frame(width: 440)
        .onAppear { focused = true }
    }
}

// MARK: Inspector

struct LabInspector: View {
    @ObservedObject var model: LabModel
    @ObservedObject var fleet: LabControlRoomModel
    @ObservedObject var tile: LabTile

    var body: some View {
        let status = model.hub.statuses[tile.id]
        let needs = LabAgentNeeds.reason
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                section("System") {
                    row("Model", tile.facts.model ?? needs)
                    row("Chip and memory", needs)
                    row("System", (status?.system.isEmpty == false ? status?.system : nil) ?? "Not reported")
                    row("Disk free", needs)
                }
                section("Power and network") {
                    row("Battery", tile.facts.batteryPercent.map { "\($0)%" } ?? needs)
                    row("Wi-Fi", tile.facts.wifi ?? needs)
                    row("Round trip", tile.roundTripMs.map { "\($0) ms" } ?? "Not measured", mono: true)
                }
                section("Agent") {
                    row("Version", model.hub.paired.first { $0.id == tile.id }?.agentVersion ?? "Not reported", mono: true)
                    LabUpdateRow(display: model.hub.updateDisplay(for: tile.id), deviceName: tile.label) { fleet.update(tile) }
                }
                section("Permissions") {
                    if let p = status?.permissions {
                        ForEach(SetupPermission.allCases, id: \.self) { permission in
                            row(permission.name, permission.allowed(p) ? "Allowed" : "Not allowed")
                        }
                        if !SetupRules.missing(p).isEmpty {
                            let why = fleet.showSetupBlockReason(for: tile)
                            Button(LabDeviceRules.showSetupTitle(name: tile.label)) { fleet.showSetup(on: tile) }
                                .controlSize(.small).unavailable(because: why)
                        }
                    } else { quiet("Not reported yet.") }
                }
                section("Apps running") { quiet(needs) }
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
                if tile.recorded {
                    let why = fleet.gazeBlockReason(for: tile)
                    Button("Calibrate Gaze (Experimental)") { fleet.calibrateGaze(on: tile) }.controlSize(.small).unavailable(because: why)
                    if let c = LabGazeTileRules.caption(tile.gaze, label: tile.label) {
                        Text(c.text).font(.system(size: 11)).foregroundStyle(c.isAmber ? Color.labAmberText : Color.secondary)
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
                .foregroundStyle(value == LabAgentNeeds.reason ? .tertiary : .primary)
        }
        .font(.system(size: 12))
        .accessibilityElement(children: .combine)
    }

    private func quiet(_ text: String) -> some View { Text(text).font(.system(size: 12)).foregroundStyle(.tertiary) }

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
