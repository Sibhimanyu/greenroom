//
//  LabMachinesView.swift
//
//  The Machines grid (docs/specs/lab-machines.md, "The Machines grid"; mockup `.context/artifacts/lab-machines-mockup`):
//  one card per paired machine with a small live picture, its name, a one-word state and a mono status line; hover actions
//  and the ⋯ menu; group by room, sort, card size and drag to reorder; drag a box on the background to select (LabDragSelectRules); several selected act together from the bar at the
//  bottom; arrow keys move, Return opens, Space shows the screen large; strips under the header (a machine to pair, nobody
//  reachable); the empty grid; the recording's note field.
//
import AppKit
import SwiftUI

struct LabMachinesView: View {
    @ObservedObject var model: LabModel
    @ObservedObject var fleet: LabControlRoomModel
    @ObservedObject var hub: LabDeviceHub
    @ObservedObject var actions: LabActions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openWindow) private var openWindow
    @FocusState private var gridFocused: Bool
    @State private var pairing: LabFoundDevice?
    @State private var renaming: LabTile?
    @State private var removing: LabTile?
    @State private var tagging: LabTile?
    /// Where each card is drawn, in the grid's content coordinates. Cards scrolled out of a lazy grid keep their last place.
    @State private var cardFrames: [String: CGRect] = [:]
    @State private var drag: LabGridDrag?
    @GestureState private var dragBox: CGRect?
    /// The card the arrow keys move from.
    @State private var cursor: String?
    /// The machine shown large over the grid (Space).
    @State private var quickLook: String?
    /// The first few seconds have passed: before that, nobody has had a chance to answer.
    @State private var awaySettled = false

    private static let gridSpace = "labMachinesGrid"

    var body: some View {
        VStack(spacing: 0) {
            if fleet.tiles.isEmpty { empty } else {
                header
                notices
                grid
                if fleet.state.isRunning || fleet.state == .saving { LabFleetNoteBar(fleet: fleet, selection: model.selection) }
            }
        }
        .overlay(alignment: .bottom) { floating }
        .overlay { quickLookLayer }
        .sheet(item: $pairing) { device in LabPairSheet(hub: hub, device: device) { pairing = nil } }
        .sheet(item: $renaming) { tile in
            LabRenameSheet(current: tile.label, others: hub.paired.filter { $0.id != tile.id }.map(\.name)) { name in
                hub.rename(id: tile.id, to: name)
            } done: { renaming = nil }
        }
        .sheet(item: $tagging) { tile in LabRoomSheet(model: model, tile: tile) { tagging = nil } }
        .sheet(item: $actions.sheet) { actionSheet($0) }
        .background(Color.clear.sheet(item: $actions.confirm) { ask in
            LabConfirmSheet(ask: ask, cancel: { actions.confirm = nil }, confirm: { actions.confirmed(ask) })
        })
        .confirmationDialog(removing.map { WifiDeviceRules.removeConfirmTitle(name: $0.label) } ?? "",
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            Button(WifiDeviceRules.removeConfirmButton, role: .destructive) { if let r = removing { hub.remove(id: r.id) }; removing = nil }
            Button("Cancel", role: .cancel) { removing = nil }
        } message: { Text("It is forgotten here and must be paired again with a new code.") }
        .task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if !Task.isCancelled { awaySettled = true }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                hub.recheckPermissions()
            }
        }
    }

    @ViewBuilder private func actionSheet(_ sheet: LabActions.Sheet) -> some View {
        let done = { actions.sheet = nil }
        switch sheet {
        case .prepare(let ids):
            LabPrepareSheet(actions: actions, fleet: fleet, ids: ids, done: done)
        case .openApp(let id):
            LabOpenAppSheet(machine: actions.name(id), apps: actions.apps[id] ?? [], mac: LabPlatformCopy.isMacLike(actions.platform(id).family),
                            open: { actions.send(.openApp(bundleID: $0), on: [id]) }, done: done)
        case .openURL(let id):
            LabOpenURLSheet(machine: actions.name(id), open: { actions.send(.openURL($0), on: [id]) }, done: done)
        case .switchNetwork(let id, let ssid):
            LabSwitchSheet(machine: actions.name(id), ssid: ssid, cancel: done, confirm: {
                done()
                actions.show(LabToast(text: LabNetworkRules.switching(machine: actions.name(id), ssid: ssid), failed: false))
                hub.requestNetwork(.switchTo(ssid), on: id)
            })
        case let .website(ids, close):
            LabWebSheet(web: fleet.web, fleet: fleet, ids: ids, closing: close, done: done)
        case .typeText(let id):
            LabCardTypeSheet(machine: actions.name(id), commit: { actions.send(.typeText($0), on: [id]) }, done: done)
        }
    }

    private var empty: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if let device = offered { pairBanner(device) }
                HStack(alignment: .top, spacing: 16) {
                    Image(systemName: "laptopcomputer")
                        .font(.system(size: 22, weight: .light)).foregroundStyle(Brand.text)
                        .frame(width: 48, height: 48)
                        .background(.quinary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Add your first lab laptop").font(.system(size: 20, weight: .heavy)).tracking(-0.3)
                            .accessibilityAddTraits(.isHeader)
                        Text("Watch, control and record a tester\u{2019}s Mac or Windows PC from here. Set up each laptop once.")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        Button { model.showingAddMachine = true } label: { Label("Add machine", systemImage: "plus") }
                            .buttonStyle(.borderedProminent).tint(Brand.buttonFill).controlSize(.large).padding(.top, 4)
                    }
                }
                Divider()
                LabSetupGuide(showsTitle: false)
            }
            .frame(maxWidth: 520, alignment: .leading)
            .padding(32).frame(maxWidth: .infinity)
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 12) {
            Text("Machines").font(.system(size: 20, weight: .heavy)).tracking(-0.3).accessibilityAddTraits(.isHeader)
            let recording = fleet.recordedTiles.count
            Text("\(fleet.tiles.count) paired" + (recording > 0 ? " \u{00B7} \(recording) recording" : ""))
                .font(.system(size: 12)).foregroundStyle(.secondary)
            Spacer()
            headerMenu("Group: \(model.arrangement.groupByRoom ? "Room" : "None")") {
                Picker("Group", selection: $model.arrangement.groupByRoom) {
                    Text("None").tag(false)
                    Text("Room").tag(true)
                }
                .pickerStyle(.inline)
            }
            headerMenu("Sort: \(model.arrangement.sort.title)") {
                Picker("Sort", selection: $model.arrangement.sort) {
                    ForEach(LabSort.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
            }
            GreenroomSegmented("Card size", selection: $model.arrangement.size, options: LabCardSize.allCases) { Text($0.letter) }
                .fixedSize()
        }
        .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 4)
    }

    /// Neutral words with a chevron: the system's borderless menu takes the accent and reads as a link.
    private func headerMenu<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        Menu(content: content) {
            HStack(spacing: 4) {
                Text(title)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }

    /// Strips between the header and the grid, on the grid's own margins: a message, a machine to pair, nobody reachable.
    @ViewBuilder private var notices: some View {
        let message = fleet.notice ?? model.notice
        let away = allAway
        let device = offered
        if message != nil || away || device != nil {
            VStack(spacing: 8) {
                if let message {
                    LabGridStrip {
                        Text(message).font(.system(size: 12)).foregroundStyle(.secondary)
                        Spacer(minLength: 8)
                        Button { fleet.notice = nil; model.notice = nil } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).frame(width: 20, height: 20).contentShape(Rectangle()) }
                            .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Dismiss")
                    }
                }
                if away { awayStrip }
                if let device { pairBanner(device) }
            }
            .padding(.horizontal, 20).padding(.top, 8)
        }
    }

    /// Every paired machine is off the network.
    private var allAway: Bool {
        awaySettled && !fleet.tiles.isEmpty && fleet.tiles.allSatisfy {
            switch model.state(of: $0) {
            case .offline, .asleep, .waking: return true
            default: return false
            }
        }
    }

    /// The commands for what is paired here: the Mac one unless every machine is a PC, and the Windows one when there is a PC.
    private var awaySystems: [LabInstallSystem] {
        let windows = fleet.tiles.map { model.hub.family(for: $0.id) == .windows }
        return LabInstallSystem.allCases.filter { $0 == .windows ? windows.contains(true) : windows.contains(false) }
    }

    private var awayStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "wifi.slash").font(.system(size: 12)).foregroundStyle(.secondary).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("No machine is reachable").font(.system(size: 13, weight: .semibold))
                    Text("Check that they are on and on this network. To add or reinstall one, run this on it.")
                        .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button { model.showingAddMachine = true } label: { Label("Add machine", systemImage: "plus") }
                    .buttonStyle(.borderedProminent).tint(Brand.buttonFill)
            }
            ForEach(awaySystems) { system in
                LabMonoField(text: system.command, copyHelp: "Copy the install command")
            }
        }
        .padding(12)
        .background(.quinary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    private func pairBanner(_ device: LabFoundDevice) -> some View {
        LabGridStrip {
            LabStateDot(dot: .running)
            Text("\(device.name) is ready to pair").font(.system(size: 13, weight: .semibold)).lineLimit(1)
            Text(device.settingUp ? "Setting up permissions\u{2026}" : "On this network").font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 8)
            Button("Not now") { model.dismissedPairing.insert(device.id) }.buttonStyle(.plain)
                .font(.system(size: 12)).foregroundStyle(.secondary).padding(.horizontal, 4)
            Button("Pair") { pairing = device }.buttonStyle(.borderedProminent).tint(Brand.buttonFill).controlSize(.small)
        }
    }

    // MARK: Grid

    private var grid: some View {
        let sections = model.sections()
        let shown = sections.flatMap { $0.tiles.map(\.id) }
        let size = model.arrangement.size
        let columns = [GridItem(.adaptive(minimum: size.minWidth, maximum: size.minWidth * 1.4), spacing: 16, alignment: .top)]
        return GeometryReader { viewport in ScrollViewReader { scroller in ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
                    VStack(alignment: .leading, spacing: 10) {
                        if let title = section.title {
                            Text(title).font(.system(size: 13, weight: .bold)).accessibilityAddTraits(.isHeader)
                        }
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                            ForEach(section.tiles) { tile in
                                LabMachineCard(model: model, fleet: fleet, actions: actions, tile: tile,
                                               rename: { renaming = $0 }, remove: { removing = $0 }, tagRoom: { tagging = $0 },
                                               selectedByClick: { cursor = tile.id; gridFocused = true })
                                    .id(tile.id)
                                    .background(GeometryReader { card in
                                        Color.clear.preference(key: LabCardFrames.self, value: [tile.id: card.frame(in: .named(Self.gridSpace))])
                                    })
                                    .draggable(tile.id)
                                    .dropDestination(for: String.self) { ids, _ in
                                        guard let id = ids.first, shown.contains(id) else { return false }
                                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) {
                                            model.arrangement.move(id, onto: tile.id, shown: shown)
                                        }
                                        return true
                                    }
                            }
                        }
                    }
                }
                if shown.isEmpty { Text("No machine matches \u{201C}\(model.search)\u{201D}.").font(.callout).foregroundStyle(.secondary) }
            }
            .padding(20)
            // Room for what floats over the grid, so the last row can scroll clear of it.
            .padding(.bottom, floatingClearance)
            // At least as tall as what is visible, so the space under the last row starts a box too.
            .frame(maxWidth: .infinity, minHeight: viewport.size.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .onTapGesture { model.selection = [] }
            .gesture(boxSelect(shown: shown))
            .overlay(alignment: .topLeading) { selectionBox }
            .coordinateSpace(name: Self.gridSpace)
            // Only the cards laid out now: a frame kept from before a resize or scroll sends the arrows astray. A box being
            // dragged keeps the ones it has passed.
            .onPreferenceChange(LabCardFrames.self) { frames in
                if drag == nil { cardFrames = frames } else { cardFrames.merge(frames) { _, new in new } }
            }
        }
        .onChange(of: cursor) { _, id in if let id { scroller.scrollTo(id) } }
        } }
        .focusable().focused($gridFocused).focusEffectDisabled()
        .onCommand(#selector(NSResponder.selectAll(_:))) { model.selection = Set(shown) }
        .onExitCommand {
            if quickLook != nil { quickLook = nil; return }
            model.selection = []; drag?.cancelled = true
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
            move(press.key, extend: press.modifiers.contains(.shift), shown: shown)
        }
        .onKeyPress(.return) { openSelected(shown: shown) }
        .onKeyPress(.space) { toggleQuickLook(shown: shown) }
        .onAppear { gridFocused = true }
    }

    // MARK: Keyboard

    /// The selected machine the keys act on: the last one moved to or clicked, else the first selected on screen.
    private func current(_ shown: [String]) -> String? {
        if let cursor, model.selection.contains(cursor), shown.contains(cursor) { return cursor }
        return shown.first(where: model.selection.contains)
    }

    private func move(_ key: KeyEquivalent, extend: Bool, shown: [String]) -> KeyPress.Result {
        let direction: LabGridKeyRules.Direction = key == .leftArrow ? .left : key == .rightArrow ? .right : key == .upArrow ? .up : .down
        guard let next = LabGridKeyRules.next(from: current(shown), direction, shown: shown, frames: cardFrames) else { return .ignored }
        cursor = next
        if extend { model.selection.insert(next) } else { model.selection = [next] }
        if quickLook != nil { quickLook = next }
        return .handled
    }

    private func openSelected(shown: [String]) -> KeyPress.Result {
        guard let id = quickLook ?? current(shown) else { return .ignored }
        quickLook = nil
        openWindow.machine(id, model: model)
        return .handled
    }

    private func toggleQuickLook(shown: [String]) -> KeyPress.Result {
        if quickLook != nil { quickLook = nil; return .handled }
        guard let id = current(shown) else { return .ignored }
        quickLook = id
        return .handled
    }

    @ViewBuilder private var quickLookLayer: some View {
        if let tile = quickLook.flatMap(fleet.tile) {
            LabQuickLook(tile: tile, state: model.state(of: tile),
                         open: { quickLook = nil; openWindow.machine(tile.id, model: model) }, close: { quickLook = nil; gridFocused = true })
                .transition(.opacity)
        }
    }

    // MARK: Drag box

    private func boxSelect(shown: [String]) -> some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.gridSpace))
            .updating($dragBox) { value, box, _ in
                guard LabDragSelectRules.canStart(at: value.startLocation, frames: cardFrames, shown: shown) else { return }
                box = LabDragSelectRules.box(from: value.startLocation, to: value.location)
            }
            .onChanged { value in
                guard LabDragSelectRules.canStart(at: value.startLocation, frames: cardFrames, shown: shown) else { return }
                if drag?.start != value.startLocation {
                    let keys = NSEvent.modifierFlags
                    drag = LabGridDrag(start: value.startLocation, base: model.selection,
                                       mode: LabDragSelectRules.mode(shift: keys.contains(.shift), command: keys.contains(.command)))
                    gridFocused = true
                }
                guard let drag, !drag.cancelled else { return }
                let box = LabDragSelectRules.box(from: value.startLocation, to: value.location)
                model.selection = LabDragSelectRules.selection(base: drag.base, hits: LabDragSelectRules.hits(box, frames: cardFrames, shown: shown),
                                                               mode: drag.mode)
            }
            .onEnded { _ in drag = nil }
    }

    @ViewBuilder private var selectionBox: some View {
        if let box = dragBox, drag?.cancelled != true {
            Rectangle().fill(Brand.green.opacity(0.12))
                .overlay(Rectangle().strokeBorder(Brand.green.opacity(0.8), lineWidth: 1))
                .frame(width: box.width, height: box.height)
                .offset(x: box.minX, y: box.minY)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    // MARK: Floating: action bar, banner, undo

    /// The machine offered for pairing. Not while machines are selected: the action bar has the bottom then.
    private var offered: LabFoundDevice? {
        guard model.selection.isEmpty else { return nil }
        return hub.pairable.first { !model.dismissedPairing.contains($0.id) }
    }

    private var floatingClearance: CGFloat { model.selection.isEmpty ? 0 : 84 }

    private var floating: some View {
        VStack(spacing: 8) {
            if let toast = actions.toast {
                LabToastView(toast: toast, ask: { actions.send(.askPermission($0.permission), on: [$0.machineID]) }).frame(maxWidth: 620).onTapGesture { actions.dismissToast() }.help("Click to dismiss")
            }
            LabMarkPill(fleet: fleet)
            if !model.selection.isEmpty { LabSelectionBar(model: model, fleet: fleet, actions: actions) }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, fleet.state.isRunning || fleet.state == .saving ? 62 : 16)
    }
}

/// A box being drawn: where it began, what was selected then and how it combines with that.
private struct LabGridDrag {
    let start: CGPoint
    let base: Set<String>
    let mode: LabDragSelectRules.Mode
    /// Esc was pressed: the selection stays cleared for the rest of this drag.
    var cancelled = false
}

private struct LabCardFrames: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue()) { _, new in new }
    }
}

// MARK: One card

struct LabMachineCard: View {
    @ObservedObject var model: LabModel
    @ObservedObject var fleet: LabControlRoomModel
    @ObservedObject var actions: LabActions
    @ObservedObject var tile: LabTile
    var rename: (LabTile) -> Void
    var remove: (LabTile) -> Void
    var tagRoom: (LabTile) -> Void
    var selectedByClick: () -> Void = {}
    @Environment(\.openWindow) private var openWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    @State private var thumbnail: CGImage?

    private var selected: Bool { model.selection.contains(tile.id) }

    var body: some View {
        let state = model.state(of: tile)
        Button(action: click) {
            VStack(alignment: .leading, spacing: 8) {
                // The picture's place; what is on it is drawn over the card (a button cannot sit inside a button).
                Color.clear.aspectRatio(16.0 / 10, contentMode: .fit)
                meta(state)
            }
            .padding(8)
            .contentShape(Rectangle())
        }
        // The tile style draws its checkmark under the picture, so the ring and the badge are drawn here.
        .greenroomTile(role: .choice(selected: false), radius: 14)
        .overlay(alignment: .top) {
            preview(state)
                .aspectRatio(16.0 / 10, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
                    .allowsHitTesting(false))
                .padding(8)
        }
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(Brand.green, lineWidth: selected ? 2 : state == .inUse ? 1.5 : 0).allowsHitTesting(false))
        .onHover { hovering = $0; if $0 { actions.refreshLists(tile.id) } }
        .contextMenu { menu }
        .task(id: tile.id) { thumbnail = LabThumbnailStore.shared.image(for: tile.id) }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityLabel("\(tile.label), \(state.word)")
        .accessibilityHint("Double-click or press Return to open its window. Space shows it large. Command-click to select.")
        .accessibilityAction(named: "Open") { openWindow.machine(tile.id, model: model) }
    }

    private func click() {
        let event = NSApp.currentEvent
        if (event?.clickCount ?? 1) >= 2 {
            model.selection = []
            openWindow.machine(tile.id, model: model)
        } else {
            model.selection = LabSelectionRules.click(tile.id, command: event?.modifierFlags.contains(.command) == true, in: model.selection)
            selectedByClick()
        }
    }

    // MARK: Picture

    @ViewBuilder private func preview(_ state: LabMachineState) -> some View {
        // The picture lets clicks through to the card under it (select, double-click to open); only the buttons on it take them.
        ZStack {
            // Black only behind a picture; with nothing to show, the card stays a calm, dim surface.
            if showsBackdrop(state) { Color.black.allowsHitTesting(false) }
            else { Color(nsColor: .controlBackgroundColor).allowsHitTesting(false) }
            switch state {
            case .offline:
                calm("wifi.slash") { calmLine("Not on this network") }
            case .asleep:
                calm("moon") {
                    let why = actions.wakeBlockReason(tile.id)
                    // A plain secondary button, never faded: when it cannot work, pressing it says why.
                    Button {
                        if let why { actions.show(LabToast(text: why, failed: true)) } else { actions.wake(tile.id) }
                    } label: { LabCardButtonLabel(title: "Wake") }
                        .buttonStyle(.plain).help(why ?? "Send a wake signal")
                    calmNote("Wake may not work on this network")
                }
            case .waking:
                calm(nil) {
                    ProgressView().controlSize(.small).allowsHitTesting(false)
                    calmLine("Waking\u{2026}")
                }
            case .heldByOther(let who):
                calm("person.crop.circle") {
                    calmLine("Controlled by \(who)")
                    calmNote("Free when they let go")
                }
            case .locked:
                calm("lock") { calmLine("Screen is locked") }.help("Control resumes on unlock")
            case .settingUp(let notice):
                settingUp(notice)
            default:
                if hasPicture {
                    LabMachinePicture(tile: tile, thumbnail: thumbnail).allowsHitTesting(false).opacity(tile.silentSeconds == nil ? 1 : 0.35)
                }
                if let s = tile.silentSeconds {
                    if hasPicture {
                        VStack(spacing: 8) {
                            Image(systemName: "wifi.exclamationmark").font(.system(size: 20, weight: .light)).foregroundStyle(Color.labAmber)
                            Text(LabLivenessRules.label(seconds: s, linked: tile.isConnected)).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                        }
                        .multilineTextAlignment(.center).padding(.horizontal, 8).allowsHitTesting(false)
                    } else {
                        calm("wifi.exclamationmark", tint: .labAmber) { calmLine(LabLivenessRules.label(seconds: s, linked: tile.isConnected)) }
                    }
                } else if !hasPicture {
                    calm("display") { calmNote(tile.isConnected ? "Waiting for the screen\u{2026}" : "Connecting\u{2026}") }
                }
            }
        }
        .overlay(alignment: .topLeading) {
            HStack(spacing: 6) {
                if !model.selection.isEmpty { LabSelectionBadge(selected: selected) }
                // Only what needs a press lies on the picture; the take, talk, listen and ready gaze are in the footer.
                if let chip = LabGazeText.chip(tile.gaze, lost: tile.gazeLost), tile.gazeLost || !tile.gaze.isReady { gazeChip(chip) }
            }
            .padding(8)
            .allowsHitTesting(false)
        }
        .overlay(alignment: .topTrailing) {
            if hovering {
                Menu { menu } label: {
                    Image(systemName: "ellipsis").font(.system(size: 12, weight: .bold)).frame(width: 28, height: 22)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .greenroomGlass(in: Capsule(), interactive: true)
                .padding(6)
                .help("More for \(tile.label)")
                .accessibilityLabel("More for \(tile.label)")
            }
        }
        // Only over a live picture: a veil's own words and button stay clear (⋯ has Open there).
        .overlay(alignment: .bottom) { if hovering, showsPicture(state) { quickActions.padding(6) } }
    }

    private var menu: LabMachineMenu {
        LabMachineMenu(model: model, fleet: fleet, actions: actions, tile: tile, rename: rename, remove: remove, tagRoom: tagRoom)
    }

    private func showsPicture(_ state: LabMachineState) -> Bool {
        switch state {
        case .offline, .asleep, .waking, .heldByOther, .locked, .settingUp, .notResponding, .reconnecting: return false
        default: return tile.silentSeconds == nil
        }
    }

    private var hasPicture: Bool { tile.stillImage != nil || tile.hasScreen || thumbnail != nil }

    private func showsBackdrop(_ state: LabMachineState) -> Bool {
        switch state {
        case .offline, .asleep, .waking, .heldByOther, .locked, .settingUp: return false
        default: return hasPicture
        }
    }

    /// One permission missing or several: ask for it there (when the agent can), with the set-up window behind the ⋯.
    /// An agent that cannot ask gets the set-up window as its one button.
    @ViewBuilder private func settingUp(_ notice: String) -> some View {
        let missing = model.hub.missingPermissions(for: tile.id)
        let canAsk = !missing.isEmpty && actions.blockReason(.askPermission(.screen), on: [tile.id]) == nil
        let why = fleet.showSetupBlockReason(for: tile)
        let setupTitle = LabDeviceRules.showSetupTitle(name: tile.label)
        calm("exclamationmark.triangle", tint: .labAmber) {
            calmLine(missing.isEmpty ? notice : LabPlatformCopy.needs(missing, model.hub.family(for: tile.id)))
            if canAsk {
                HStack(spacing: 4) {
                    LabAskMenu(machine: tile.label, missing: missing) { actions.send(.askPermission($0), on: [tile.id]) }
                    Menu {
                        Button(setupTitle) { fleet.showSetup(on: tile) }.disabled(why != nil)
                        if let why { Text(why) }
                    } label: { LabCardButtonLabel(symbol: "ellipsis") }
                        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                        .accessibilityLabel("More ways to set up \(tile.label)")
                }
            } else {
                Button { fleet.showSetup(on: tile) } label: { LabCardButtonLabel(title: setupTitle, prominent: why == nil) }
                    .buttonStyle(.plain).unavailable(because: why).help(why ?? "Opens the set-up window on \(tile.label)")
            }
        }
    }

    /// A state with no picture: a small icon, a line, and whatever can be done about it.
    private func calm<C: View>(_ symbol: String?, tint: Color = .secondary, @ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: 8) {
            // A small card has no room for both the icon and a button.
            if let symbol, self.model.arrangement.size != .small {
                Image(systemName: symbol).font(.system(size: 18, weight: .light)).foregroundStyle(tint).allowsHitTesting(false).accessibilityHidden(true)
            }
            content()
        }
        .padding(.horizontal, 12)
    }

    private func calmLine(_ text: String) -> some View {
        Text(text).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            .multilineTextAlignment(.center).lineLimit(2).allowsHitTesting(false)
    }

    private func calmNote(_ text: String) -> some View {
        Text(text).font(.system(size: 11)).foregroundStyle(.secondary)
            .multilineTextAlignment(.center).lineLimit(2).allowsHitTesting(false)
    }

    /// What is on for this machine, as a small mark by its name.
    private func mark(_ word: String, _ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 10, weight: .semibold)).foregroundStyle(Brand.text)
            .help(word).accessibilityLabel(word)
    }

    /// "Recalibrate" (which does it) once the camera or face has gone.
    private func gazeChip(_ word: String) -> some View {
        Button { fleet.calibrateGaze(on: tile) } label: {
            Label(word, systemImage: "eye").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 8).padding(.vertical, 4).background(Capsule().fill(Color.black.opacity(0.65)))
        }
        .buttonStyle(LabUndimmedButtonStyle())
        .disabled(fleet.gazeBlockReason(for: tile) != nil)
        .help("Gaze (Experimental). Click to calibrate again.")
    }

    private var quickActions: some View {
        let away = tile.isConnected ? nil : "\(tile.label) is not connected."
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        return HStack(spacing: 2) {
            quick("Open", "macwindow", reason: nil) { openWindow.machine(tile.id, model: model) }
            quick("Control", "cursorarrow", reason: away) { openWindow.machine(tile.id, control: true, model: model) }
            LabTalkButton(fleet: fleet, ids: [tile.id], reason: away) { talking in
                quickLabel(talking ? "Talking" : "Talk", talking ? "mic.fill" : "mic").padding(.horizontal, 4)
            }
            // Filled while this Mac plays the tester.
            quick(tile.muted ? "Listen" : "Listening", tile.muted ? "speaker.wave.2" : "speaker.wave.2.fill", reason: away) {
                fleet.setMuted(!tile.muted, on: tile)
            }
            .foregroundStyle(tile.muted ? AnyShapeStyle(.primary) : AnyShapeStyle(Color.white))
            .background { if !tile.muted { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Brand.buttonFill) } }
        }
        .padding(4)
        .greenroomGlass(in: shape, interactive: true)
    }

    private func quick(_ title: String, _ symbol: String, reason: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) { quickLabel(title, symbol) }.buttonStyle(.plain).unavailable(because: reason).help(reason ?? title)
    }

    /// Icon over word, so four fit side by side; on small cards the icon alone (the tooltip has the word).
    private func quickLabel(_ title: String, _ symbol: String) -> some View {
        VStack(spacing: 2) {
            Image(systemName: symbol).font(.system(size: 13)).frame(height: 16)
            if model.arrangement.size != .small { Text(title).font(.system(size: 10, weight: .medium)).lineLimit(1) }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4).contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }

    // MARK: Words

    private func meta(_ state: LabMachineState) -> some View {
        let device = hub.deviceLabel(for: tile.id, model: tile.facts.model)
        var update = false
        if state != .updateAvailable, case .available = hub.updateDisplay(for: tile.id) { update = true }
        let line = LabMachineText.statusLine(facts: tile.facts, roundTripMs: tile.roundTripMs,
                                             offlineWords: state == .offline ? self.model.lastSeenWords(tile) : nil,
                                             silent: tile.silentSeconds != nil)
        // A recording card keeps the state "Recording"; a silent machine still says so here.
        let silentWord = tile.silentSeconds != nil && state != .offline ? (tile.isConnected ? "Not responding" : "Reconnecting") : nil
        let dot = silentWord == nil ? state.dot : .warning
        // The take's time is part of the word, so no pill has to cover the picture.
        let take: String?
        switch state {
        case .recording(let ms): take = LabOverlayRules.recordingWords(starting: false, paused: fleet.state == .paused, ms: ms)
        case .starting: take = LabOverlayRules.recordingWords(starting: true, paused: false, ms: 0)
        default: take = nil
        }
        let word = silentWord ?? take ?? state.word
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                LabStateDot(dot: dot)
                Text(tile.label).font(.system(size: 13, weight: .semibold)).lineLimit(1).layoutPriority(1)
                LabSpeakingBars(speaking: tile.speaking && tile.isConnected, reduceMotion: reduceMotion)
                if tile.talking { mark("Talking", "mic.fill") }
                if !tile.muted { mark("Listening", "headphones") }
                if tile.gaze.isReady && !tile.gazeLost { mark("Gaze ready (Experimental)", "eye") }
                if fleet.web.holds(tile.id) { mark("Website open", "globe") }
                Spacer(minLength: 4)
                // A small card with marks by the name has room for the time alone; the red dot says it is a take.
                if silentWord == nil, case .recording(let ms) = state, fleet.state != .paused {
                    ViewThatFits(in: .horizontal) {
                        LabStatusWord(dot: dot, word: word).fixedSize()
                        LabStatusWord(dot: dot, word: LabConsoleRules.clock(ms: ms)).fixedSize()
                    }
                } else {
                    LabStatusWord(dot: dot, word: word)
                }
            }
            // The facts start under the name, not under the dot.
            VStack(alignment: .leading, spacing: 4) {
            modelRow(device, room: self.model.arrangement.rooms[tile.id], update: update)
            Text(line.isEmpty ? " " : line.capitalizedFirst).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1).help(line)
            if case .updating = hub.updateDisplay(for: tile.id) {
                LabUpdateRow(display: hub.updateDisplay(for: tile.id), deviceName: tile.label, compact: true)
            } else if case .failed = hub.updateDisplay(for: tile.id) {
                LabUpdateRow(display: hub.updateDisplay(for: tile.id), deviceName: tile.label, compact: true) { fleet.update(tile) }
            }
            }
            .padding(.leading, 14)
        }
        .padding(.horizontal, 4).padding(.bottom, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The OS mark, the model and the room, with a waiting update in words where they fit and as a mark where they do not.
    /// A small card with no room for model and room keeps the room: the OS mark still says what it is.
    private func modelRow(_ device: LabDeviceLabel, room: String?, update: Bool) -> some View {
        let full = [device.short, room].compactMap { $0 }.joined(separator: " \u{00B7} ")
        let words = update ? full + " \u{00B7} Update ready" : full
        let short = model.arrangement.size == .small ? room ?? full : full
        return HStack(spacing: 4) {
            LabOSGlyph(family: device.family)
            ViewThatFits(in: .horizontal) {
                Text(words).lineLimit(1).fixedSize()
                updateMarked(full, update).fixedSize()
                updateMarked(short, update)
            }
        }
        .font(.system(size: 11)).foregroundStyle(.secondary)
        .help(words)
    }

    private func updateMarked(_ text: String, _ update: Bool) -> some View {
        HStack(spacing: 4) {
            Text(text).lineLimit(1)
            if update { Image(systemName: "arrow.down.circle").accessibilityLabel("Update ready") }
        }
    }

    private var hub: LabDeviceHub { model.hub }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// The label as drawn: `.plain` dims a disabled button by itself, which on top of the unavailable dimming left
/// a filled button on black almost invisible.
private struct LabUndimmedButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

/// The tick on a card's picture while machines are selected: filled on the chosen ones, an empty circle on the rest.
private struct LabSelectionBadge: View {
    let selected: Bool

    var body: some View {
        ZStack {
            Circle().fill(selected ? Brand.green : Color.black.opacity(0.4))
            Circle().strokeBorder(Color.white, lineWidth: 1.5)
            if selected { Image(systemName: "checkmark").font(.system(size: 10, weight: .heavy)).foregroundStyle(.white) }
        }
        .frame(width: 20, height: 20)
        .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// "● REC 04:12" in a toolbar or the menu bar.
struct LabRecPill: View {
    let ms: Int
    var paused = false
    /// Record was pressed and the take has not begun.
    var starting = false
    /// Inside a toolbar group, which already has its own capsule.
    var plain = false

    var body: some View {
        if plain { content } else { content.greenroomGlass(in: Capsule()) }
    }

    private var content: some View {
        HStack(spacing: 5) {
            if starting {
                ProgressView().controlSize(.mini)
                Text("Starting recording\u{2026}").font(.system(size: 11, weight: .semibold))
            } else {
                Circle().fill(paused ? Color.secondary : Color.red).frame(width: 8, height: 8)
                Text("\(paused ? "PAUSED" : "REC") \(LabConsoleRules.clock(ms: ms))").font(.system(size: 11, weight: .semibold, design: .monospaced)).monospacedDigit()
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(starting ? "Starting recording" : paused ? "Paused" : "Recording")
        .accessibilityValue(starting ? "" : LabConsoleRules.clock(ms: ms))
    }
}

// MARK: The ⋯ menu

struct LabMachineMenu: View {
    @ObservedObject var model: LabModel
    let fleet: LabControlRoomModel
    let actions: LabActions
    let tile: LabTile
    var rename: (LabTile) -> Void
    var remove: (LabTile) -> Void
    var tagRoom: (LabTile) -> Void
    @Environment(\.openWindow) private var openWindow

    private static let steps = [0.0, 0.25, 0.5, 0.75, 1]
    private var id: String { tile.id }
    private var info: LabDeviceInfo? { model.hub.info(for: tile.id) }

    var body: some View {
        let hub = model.hub
        let away = tile.isConnected ? nil : "\(tile.label) is not connected."
        Button("Open") { openWindow.machine(tile.id, model: model) }
        Button("Control") { openWindow.machine(tile.id, control: true, model: model) }.disabled(away != nil)
        if tile.recorded {
            Button("Stop Recording") { fleet.stop() }
        } else {
            let why = fleet.recordBlockReason([tile.id])
            Button("Record") { model.record([tile.id]) }.disabled(why != nil).help(why ?? "Record this machine")
        }
        let gazeWhy = fleet.gazeBlockReason(for: tile)
        Button(tile.gaze.isReady ? "Recalibrate Gaze (Experimental)" : "Calibrate Gaze (Experimental)") { fleet.calibrateGaze(on: tile) }
            .disabled(gazeWhy != nil).help(gazeWhy ?? "The tester follows nine dots, about 15 seconds")
        if tile.gaze.isActive { Button("Turn Gaze Off") { fleet.stopGaze(on: tile) } }
        Divider()
        Menu("Sound") { sound }
        Menu("Display") { display }
        if let on = fleet.bluetooth(of: tile) {
            Button(on ? "Turn Bluetooth Off" : "Turn Bluetooth On") { fleet.setBluetooth(!on, on: tile) }.help(on ? LabBluetoothRules.caution : "")
        }
        if !actions.target(id).hidden(.doNotDisturb(true)) { Menu("Focus") { focus } }
        if let report = hub.network(for: id) {
            Menu("Wi-Fi") {
                LabWifiMenuItems(report: report, send: { hub.requestNetwork($0, on: id) }, pick: { actions.sheet = .switchNetwork(id, ssid: $0) })
            }
        }
        Menu("Power") { LabPowerMenuItems(target: actions.target(id), keepAwake: info?.keepAwake == true) }
        Menu("Wake") {
            let why = actions.wakeBlockReason(id)
            Button("Wake") { actions.wake(id) }.disabled(why != nil)
            if let why { Text(why) }
        }
        LabWebMenuItems(web: fleet.web, ids: [id]) { actions.sheet = .website([id], close: $0) }
        Menu("Apps") {
            LabAppMenuItems(target: actions.target(id), apps: actions.apps[id] ?? [], openApp: { actions.sheet = .openApp(id) },
                            openURL: { actions.sheet = .openURL(id) }, refresh: { actions.reloadLists(id) })
        }
        Menu("Input") {
            LabInputMenuItems(target: actions.target(id), typeText: { actions.sheet = .typeText(id) }, sendClipboard: {
                let text = NSPasteboard.general.string(forType: .string)
                if let why = LabSendRules.clipboardBlockReason(text) { actions.show(LabToast(text: why, failed: true)) }
                else { actions.send(.setClipboard(text ?? ""), on: [id]) }
            })
            Text("Send keys is in the machine\u{2019}s window")
        }
        Divider()
        Menu("Identity") {
            Button("Identify") { fleet.identify(tile) }.disabled(away != nil)
            Button("Rename\u{2026}") { rename(tile) }
            Button("Room\u{2026}") { tagRoom(tile) }
        }
        Menu("Agent") {
            switch hub.updateDisplay(for: tile.id) {
            case let .available(_, version, why):
                Button(LabUpdateRules.buttonTitle(version: version)) { fleet.update(tile) }.disabled(why != nil).help(why ?? "Installs the new agent on this machine")
            case let .failed(_, why):
                Button("Try the Update Again") { fleet.update(tile) }.disabled(why != nil).help(why ?? "")
            default:
                Text("Agent \(hub.paired.first { $0.id == tile.id }?.agentVersion ?? "version unknown")")
                Button("Check for Updates") { hub.checkForUpdates(force: true) }.help("Asks for the newest agent now")
            }
            let setup = fleet.showSetupBlockReason(for: tile)
            Button(LabDeviceRules.showSetupTitle(name: tile.label)) { fleet.showSetup(on: tile) }.disabled(setup != nil).help(setup ?? "")
            Divider()
            Button("Remove\u{2026}", role: .destructive) { remove(tile) }.disabled(tile.recorded)
        }
        Divider()
        let prepare = actions.blockReason(.prepare(LabPreset()), on: [id])
        Button("Prepare for test\u{2026}") { actions.openPrepare([id]) }.disabled(prepare != nil).help(prepare ?? "")
        let after = actions.blockReason(.finish(LabAfterTest()), on: [id])
        Button("After test: turn things back") { actions.finishTest(id) }.disabled(after != nil).help(after ?? "")
        if let why = prepare ?? after { Text(why) }
    }

    // MARK: Groups

    private func item(_ title: String, _ command: LabCommand) -> some View {
        LabCommandButton(title: title, command: command, target: actions.target(id))
    }

    /// The first reason in a group, under its items (a menu item's tooltip is easy to miss).
    @ViewBuilder private func why(_ commands: [LabCommand]) -> some View {
        if let reason = commands.lazy.filter({ !actions.target(id).hidden($0) }).compactMap({ actions.blockReason($0, on: [id]) }).first {
            Divider()
            Text(reason)
        }
    }

    @ViewBuilder private var sound: some View {
        let levels = tile.levels
        let reason = LabLevelRules.blockReason(name: tile.label, connected: tile.isConnected, levels: levels)
        Menu("Output volume") {
            ForEach(Self.steps, id: \.self) { v in
                Button(LabLevelRules.percent(v)) { fleet.setVolume(v, muted: false, on: tile, commit: true) }
            }
        }
        .disabled(levels?.volume == nil).help(reason ?? "")
        Button(levels?.muted == true ? "Unmute" : "Mute") { fleet.setVolume(levels?.volume ?? 0, muted: levels?.muted != true, on: tile, commit: true) }
            .disabled(levels?.volume == nil)
        let devices = actions.outputs[id] ?? []
        if !actions.target(id).hidden(.listAudioOutputs) {
            Menu("Output device") {
                ForEach(devices, id: \.id) { d in
                    Toggle(d.name, isOn: Binding(get: { d.current }, set: { _ in actions.send(.setAudioOutput(id: d.id), on: [id]) }))
                }
            }
            .disabled(devices.isEmpty)
        }
        if !actions.target(id).hidden(.setInputVolume(0)) {
            Menu("Input volume") {
                ForEach(Self.steps, id: \.self) { v in
                    item(LabLevelRules.percent(v), .setInputVolume(v))
                }
            }
            .disabled(actions.blockReason(.setInputVolume(0), on: [id]) != nil)
        }
        if let reason { Divider(); Text(reason) }
    }

    @ViewBuilder private var display: some View {
        Menu("Brightness") {
            ForEach(Self.steps.dropFirst(), id: \.self) { v in
                Button(LabLevelRules.percent(v)) { fleet.setBrightness(v, on: tile, commit: true) }
            }
        }
        .disabled(tile.levels?.brightness == nil)
        let night = info?.nightShift == true
        let nightName = LabPlatformCopy.nightShiftTitle(model.hub.family(for: id))
        item(night ? "Turn \(nightName) off" : "Turn \(nightName) on", .nightShift(!night))
        let dark = info?.appearance == "dark"
        item(dark ? "Light appearance" : "Dark appearance", .appearance(dark ? .light : .dark))
        why([.nightShift(true), .appearance(.dark)])
    }

    @ViewBuilder private var focus: some View {
        item("Do Not Disturb on", .doNotDisturb(true))
        item("Do Not Disturb off", .doNotDisturb(false))
        if tile.isConnected, !model.hub.capabilities(for: id).has(.focusDND) {
            Divider()
            Text(LabToastRules.focusHelp(name: tile.label))
        } else {
            why([.doNotDisturb(true)])
        }
    }
}

/// A quiet highlight under the pointer.
private struct LabBarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Cell(configuration: configuration) }

    private struct Cell: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovering = false
        var body: some View {
            configuration.label
                .background(Color.primary.opacity(configuration.isPressed ? 0.14 : hovering ? 0.08 : 0),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .onHover { hovering = $0 }
        }
    }
}

// MARK: Several selected

struct LabSelectionBar: View {
    @ObservedObject var model: LabModel
    @ObservedObject var fleet: LabControlRoomModel
    @ObservedObject var actions: LabActions
    @State private var showing: Level?

    private enum Level: String, Identifiable { case volume, brightness, bluetooth; var id: String { rawValue } }

    private var tiles: [LabTile] { fleet.tiles.filter { model.selection.contains($0.id) } }

    var body: some View {
        let ids = tiles.map(\.id)
        let connected = tiles.filter(\.isConnected)
        let none = connected.isEmpty ? "None of the selected machines is connected." : nil
        HStack(spacing: 4) {
            HStack(spacing: 8) {
                Button { model.selection = [] } label: {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                        .frame(width: 24, height: 24).background(Circle().fill(Color.primary.opacity(0.08))).contentShape(Circle())
                }
                .buttonStyle(.plain).help("Clear the selection (Esc)").accessibilityLabel("Clear the selection")
                Text("\(ids.count) selected").font(.system(size: 12, weight: .bold)).monospacedDigit().fixedSize()
            }
            .padding(.leading, 4)
            Divider().frame(height: 28).padding(.horizontal, 8)
            item("Record", "record.circle", reason: fleet.recordBlockReason(ids)) { model.record(ids) }
            LabTalkButton(fleet: fleet, ids: ids, reason: none) { talking in
                label(talking ? "Talking" : "Talk", talking ? "mic.fill" : "mic")
            }
            item("Gaze", "eye", help: "Calibrate gaze (Experimental) on each selected machine",
                 reason: connected.contains { fleet.gazeBlockReason(for: $0) == nil } ? nil : none ?? "The selected machines are calibrating now.") {
                fleet.calibrateGaze(on: ids)
            }
            item("Volume", "speaker.wave.2", reason: connected.contains { $0.levels?.volume != nil } ? nil : LabLevelRules.noVolume) { showing = .volume }
                .popover(isPresented: Binding(get: { showing == .volume }, set: { if !$0 { showing = nil } })) { slider(.volume) }
            item("Brightness", "sun.max", reason: connected.contains { $0.levels?.brightness != nil } ? nil : LabLevelRules.noBrightness) { showing = .brightness }
                .popover(isPresented: Binding(get: { showing == .brightness }, set: { if !$0 { showing = nil } })) { slider(.brightness) }
            if !switchable.isEmpty {
                item("Bluetooth", "dot.radiowaves.left.and.right", reason: nil) { showing = .bluetooth }
                    .popover(isPresented: Binding(get: { showing == .bluetooth }, set: { if !$0 { showing = nil } })) {
                        LabManyBluetooth(fleet: fleet, tiles: switchable)
                    }
            }
            Menu { LabWebMenuItems(web: fleet.web, ids: ids) { actions.sheet = .website(ids, close: $0) } } label: { label("Website", "globe") }
                .menuStyle(.button).buttonStyle(LabBarButtonStyle()).menuIndicator(.hidden).fixedSize()
            item("Prepare", "checklist", help: "Prepare for test", reason: actions.blockReason(.prepare(LabPreset()), on: ids)) { actions.openPrepare(ids) }
            item("Lock", "lock", reason: actions.blockReason(.lock, on: ids)) { actions.send(.lock, on: ids) }
            item("Restart", "arrow.clockwise", reason: actions.blockReason(.restart, on: ids)) {
                actions.send(.restart, on: ids)
            }
        }
        .padding(8)
        .greenroomGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Actions for \(ids.count) selected machines")
    }

    /// Every action has the same cell, so the bar reads as one row.
    private func label(_ title: String, _ symbol: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 15)).frame(height: 18)
            Text(title).font(.system(size: 11, weight: .medium)).lineLimit(1)
        }
        .frame(width: 72, height: 44).contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }

    private func item(_ title: String, _ symbol: String, help: String? = nil, reason: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) { label(title, symbol) }.buttonStyle(LabBarButtonStyle()).unavailable(because: reason).help(reason ?? help ?? title)
    }

    /// The selected machines that offer the Bluetooth switch.
    private var switchable: [LabTile] { tiles.filter { $0.isConnected && fleet.bluetooth(of: $0) != nil } }

    private func slider(_ level: Level) -> some View {
        LabManySlider(title: level == .volume ? "Volume of \(tiles.count) machines" : "Brightness of \(tiles.count) machines",
                      start: (level == .volume ? tiles.compactMap { $0.levels?.volume } : tiles.compactMap { $0.levels?.brightness }).first ?? 0.5) { v, commit in
            for t in tiles {
                if level == .volume { fleet.setVolume(v, muted: false, on: t, commit: commit) }
                else { fleet.setBrightness(v, on: t, commit: commit) }
            }
        }
    }
}

/// Bluetooth for several machines: they can differ, so two buttons instead of a switch.
struct LabManyBluetooth: View {
    @ObservedObject var fleet: LabControlRoomModel
    let tiles: [LabTile]

    var body: some View {
        let states = tiles.compactMap { fleet.bluetooth(of: $0) }
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Bluetooth on \(tiles.count) \(tiles.count == 1 ? "machine" : "machines")").font(.system(size: 12, weight: .semibold))
                Spacer()
                Text(LabBluetoothRules.summary(states)).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            HStack(spacing: 8) {
                button("Turn on", on: true, unavailable: !states.contains(false))
                button("Turn off", on: false, unavailable: !states.contains(true))
            }
            Text(LabBluetoothRules.caution).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(14).frame(width: 260)
    }

    private func button(_ title: String, on: Bool, unavailable: Bool) -> some View {
        Button { for t in tiles { fleet.setBluetooth(on, on: t) } } label: { Text(title).frame(maxWidth: .infinity) }
            .disabled(unavailable)
    }
}

private struct LabManySlider: View {
    let title: String
    let changed: (Double, Bool) -> Void
    @State private var value: Double
    @State private var lastSent = Date.distantPast

    init(title: String, start: Double, changed: @escaping (Double, Bool) -> Void) {
        self.title = title; self.changed = changed
        _value = State(initialValue: start)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title).font(.system(size: 12, weight: .semibold))
                Spacer()
                Text(LabLevelRules.percent(value)).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
            }
            Slider(value: Binding(get: { value }, set: { v in
                value = v
                if Date().timeIntervalSince(lastSent) >= LabLevelRules.sendInterval { lastSent = Date(); changed(v, false) }
            }), in: 0...1) { editing in if !editing { changed(value, true) } }
            .accessibilityLabel(title)
        }
        .tint(Brand.green).padding(14).frame(width: 260)
    }
}

// MARK: Room tag

struct LabRoomSheet: View {
    @ObservedObject var model: LabModel
    let tile: LabTile
    let done: () -> Void
    @State private var room = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Room of \(tile.label)").font(.system(size: 17, weight: .bold))
            Text("Optional. Group the grid by room to keep the machines of one room together.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TextField("Room A", text: $room).textFieldStyle(.greenroom).onSubmit(save).accessibilityLabel("Room")
            HStack {
                Spacer()
                Button("Cancel", action: done).keyboardShortcut(.cancelAction)
                Button("Save", action: save).buttonStyle(.borderedProminent).tint(Brand.buttonFill).keyboardShortcut(.defaultAction)
            }
        }
        .padding(22).frame(width: 380)
        .onAppear { room = model.arrangement.rooms[tile.id] ?? "" }
    }

    private func save() {
        model.arrangement.setRoom(room, for: tile.id)
        done()
    }
}

// MARK: Notes while anything records

struct LabFleetNoteBar: View {
    @ObservedObject var fleet: LabControlRoomModel
    var selection: Set<String> = []

    var body: some View {
        VStack(spacing: 0) {
        Divider()
        HStack(spacing: 8) {
            Circle().fill(fleet.state == .paused ? Color.secondary : Color.red).frame(width: 8, height: 8).accessibilityHidden(true)
            LabNoteField(fleet: fleet, device: nil,
                         prompt: "Add a note to the recording (\(fleet.recordedTiles.map(\.label).joined(separator: ", ")))\u{2026}",
                         selection: selection)
            if let line = fleet.storageLine {
                Text(line.text).font(.system(size: 11)).foregroundStyle(line.warning ? Color.primary : Color.secondary).help(line.help).lineLimit(1)
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
        }
    }
}

/// A note stamped at the first key pressed (R26). `device` nil: about the recording ("@2" names a recorded machine).
/// Beside it, the tag menu (`LabTags.swift`): a tag takes the typed words with it, or marks now and takes words after.
struct LabNoteField: View {
    @ObservedObject var fleet: LabControlRoomModel
    let device: String?
    let prompt: String
    /// The grid's selection, which a tag chosen here is about.
    var selection: Set<String> = []
    @State private var draft = ""
    @State private var startedAt: Int?
    @State private var choosing = false
    /// The mark waiting for words.
    @State private var wordsFor: LabMarkReceipt?
    @FocusState private var focused: Bool

    private var scope: LabMarkScope { device.map(LabMarkScope.machine) ?? .grid(selection) }

    var body: some View {
        HStack(spacing: 8) {
            TextField(wordsFor.map { "Add words to \($0.mark.tag == .moment ? "this moment" : $0.mark.name) (optional), then press Return" } ?? prompt, text: $draft)
                .textFieldStyle(.greenroom)
                .focused($focused)
                .onChange(of: draft) { old, new in
                    if old.isEmpty, !new.isEmpty { startedAt = fleet.noteStart() }
                    if new.isEmpty { startedAt = nil }
                }
                .onSubmit(submit)
                .onChange(of: focused) { _, on in if !on && draft.isEmpty { wordsFor = nil } }
                .onExitCommand { wordsFor = nil; focused = false }
                .unavailable(because: fleet.noteBlockReason)
                .accessibilityLabel("Note")
            tagButton
        }
    }

    private var tagButton: some View {
        let who = fleet.markWho(scope)
        let why = fleet.noteBlockReason ?? (who == nil ? "None of the selected machines is being recorded." : nil)
        return Button { choosing = true } label: {
            HStack(spacing: 4) {
                Image(systemName: "tag").font(.system(size: 11, weight: .semibold))
                Text("Tag").font(.system(size: 12, weight: .medium))
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8, weight: .semibold)).opacity(0.6)
            }
            .padding(.horizontal, 10).frame(height: 28).fixedSize()
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.07)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .unavailable(because: why)
        .help(why ?? "Mark this moment (1 to 4, or 0)")
        .accessibilityLabel("Tag this moment")
        .popover(isPresented: $choosing, arrowEdge: .top) { LabTagList(who: who ?? "", choose: choose) }
    }

    private func choose(_ tag: LabTag) {
        choosing = false
        let words = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let receipt = fleet.mark(tag, scope: scope, text: words, startedAt: words.isEmpty ? nil : startedAt)
        guard receipt != nil else { return }
        if words.isEmpty {
            wordsFor = receipt
            // After the popover has closed, or the field cannot take the cursor.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { focused = true }
        } else { draft = "" }
    }

    private func submit() {
        if let mark = wordsFor {
            wordsFor = nil
            if draft.trimmingCharacters(in: .whitespaces).isEmpty || fleet.addWords(draft, to: mark) { draft = ""; focused = false; return }
        }
        fleet.submitNote(draft, startedAt: startedAt, device: device)
        if fleet.noteBlockReason == nil { draft = "" }
    }
}

/// What a machine's screen shows now: the live picture, or the last one faded.
struct LabMachinePicture: View {
    @ObservedObject var tile: LabTile
    var thumbnail: CGImage?

    var body: some View {
        if let image = tile.stillImage {
            Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit)
        } else if tile.hasScreen {
            LabPictureView(port: tile.screenPort)
        } else if let thumbnail {
            Image(decorative: thumbnail, scale: 1).resizable().aspectRatio(contentMode: .fit).saturation(0.2).opacity(0.55)
        }
    }
}

// MARK: Quick look

/// Space on a selected card: its screen large over the grid. Space or Esc closes, the arrows move, Return opens.
struct LabQuickLook: View {
    @ObservedObject var tile: LabTile
    let state: LabMachineState
    let open: () -> Void
    let close: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.65).contentShape(Rectangle()).onTapGesture(perform: close)
            VStack(spacing: 12) {
                HStack(spacing: 8) {
                    LabStateDot(dot: state.dot)
                    Text(tile.label).font(.system(size: 13, weight: .semibold))
                    LabStatusWord(dot: state.dot, word: state.word)
                    Spacer(minLength: 16)
                    Text("Space to close").font(.system(size: 11)).foregroundStyle(.secondary)
                    Button("Open", action: open).buttonStyle(.borderedProminent).tint(Brand.buttonFill).controlSize(.small)
                }
                ZStack {
                    if live {
                        Color.black
                        LabMachinePicture(tile: tile, thumbnail: nil)
                    } else {
                        Rectangle().fill(.quinary)
                        Text("No live picture").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
                .aspectRatio(tile.stillImage.map { CGFloat($0.width) / CGFloat($0.height) } ?? tile.screenAspect, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .padding(12)
            .greenroomGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(32)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityLabel("Quick look at \(tile.label)")
        .accessibilityAction(.escape, close)
    }

    private var live: Bool {
        switch state {
        case .offline, .asleep, .waking, .heldByOther, .locked, .settingUp: return false
        default: return tile.stillImage != nil || tile.hasScreen
        }
    }
}

/// A button over a card with no picture: small, readable on the dim surface in light and dark.
struct LabCardButtonLabel: View {
    var title: String?
    var symbol: String?
    var prominent = false

    var body: some View {
        Group {
            if let title { Text(title) } else if let symbol { Image(systemName: symbol) }
        }
        .font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
        .foregroundStyle(prominent ? AnyShapeStyle(Color.white) : AnyShapeStyle(.primary))
        .padding(.horizontal, 12).frame(height: 24)
        .background(prominent ? AnyShapeStyle(Brand.buttonFill) : AnyShapeStyle(Color.primary.opacity(0.10)),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .contentShape(Rectangle())
    }
}

/// A strip above the grid: one row, on the grid's margins.
struct LabGridStrip<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(spacing: 8) { content() }
            .padding(.horizontal, 12).frame(minHeight: 40)
            .background(.quinary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .accessibilityElement(children: .contain)
    }
}
