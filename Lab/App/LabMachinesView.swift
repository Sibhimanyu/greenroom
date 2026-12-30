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
        .background(LabColor.surface)
        .overlay(alignment: .bottom) { floating }
        .overlay { quickLookLayer }
        .sheet(item: $pairing) { device in LabPairSheet(hub: hub, device: device) { pairing = nil } }
        .sheet(item: $renaming) { tile in
            LabRenameSheet(current: tile.label, others: hub.machines.filter { $0.id != tile.id }.map(\.name)) { name in
                hub.rename(id: tile.id, to: name)
            } done: { renaming = nil }
        }
        .sheet(item: $tagging) { tile in LabRoomSheet(model: model, tile: tile) { tagging = nil } }
        .sheet(item: $actions.sheet) { actionSheet($0) }
        .background(Color.clear.sheet(item: $actions.confirm) { ask in
            LabConfirmSheet(ask: ask, cancel: { actions.confirm = nil }, confirm: { actions.confirmed(ask) })
        })
        .background(Color.clear.sheet(item: $removing) { tile in
            LabAskDialog(title: WifiDeviceRules.removeConfirmTitle(name: tile.label),
                         message: "It is forgotten here and must be paired again with a new code.",
                         confirm: WifiDeviceRules.removeConfirmButton, destructive: true,
                         cancel: { removing = nil }, action: { hub.remove(id: tile.id); removing = nil })
        })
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

    /// Why Newbie cannot be set up on this machine now.
    @MainActor static func newbieWhy(_ tile: LabTile, hub: LabDeviceHub) -> String? {
        let facts = LabMachineInfoRules.facts(tile.facts, info: hub.info(for: tile.id), holder: hub.holder(for: tile.id))
        return LabNewbie.shared.openBlockReason(on: tile.id, name: tile.label, connected: tile.isConnected, controlledBy: facts.controlledBy)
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
        case .newbie(let id):
            if let tile = fleet.tile(id) {
                LabNewbieSheetContainer(machineID: id, machine: tile.label, machineWhy: LabMachinesView.newbieWhy(tile, hub: hub),
                                         done: done, started: { openWindow.machine(id, model: model) })
            }
        case .typeText(let id):
            LabCardTypeSheet(machine: actions.name(id), commit: { actions.send(.typeText($0), on: [id]) }, done: done)
        }
    }

    private var empty: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if let device = offered { pairBanner(device) }
                addFirst
            }
            .frame(maxWidth: 520, alignment: .leading)
            .padding(32).frame(maxWidth: .infinity)
        }
    }

    private var addFirst: some View {
            VStack(alignment: .leading, spacing: 24) {
                HStack(alignment: .top, spacing: 16) {
                    Image(systemName: "laptopcomputer")
                        .labIcon(24, .light).foregroundStyle(LabColor.act)
                        .frame(width: 56, height: 56)
                        .labCard(corner: LabRadius.field)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Add your first lab laptop").labHeading(.sheet)
                            .accessibilityAddTraits(.isHeader)
                        Text("Watch, control and record a tester\u{2019}s Mac or Windows PC from here. Set up each laptop once.")
                            .foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
                        Button { model.showingAddMachine = true } label: { LabIconLabel(title: "Add machine", symbol: "plus") }
                            .buttonStyle(.labPill(.main)).padding(.top, 6)
                    }
                }
                Rectangle().fill(LabColor.line).frame(height: 1)
                LabSetupGuide(showsTitle: false)
            }
    }

    /// The machines that are not this one.
    private var laptops: [LabTile] { fleet.tiles.filter { $0.id != LabThisMac.id } }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            Text("Machines").labHeading(.page).accessibilityAddTraits(.isHeader)
            let recording = fleet.recordedTiles.count
            Text(([laptops.isEmpty ? nil : "\(laptops.count) paired", recording > 0 ? "\(recording) recording" : nil] as [String?])
                .compactMap { $0 }.joined(separator: ", "))
                .foregroundStyle(LabColor.muted).lineLimit(1).padding(.leading, 2).padding(.top, 6)
            Spacer()
            headerMenu("Group: \(model.arrangement.groupByRoom ? "Room" : "None")", name: "Group") {
                [false, true].map { room in
                    .choice(room ? "Room" : "None", chosen: model.arrangement.groupByRoom == room) { model.arrangement.groupByRoom = room }
                }
            }
            headerMenu("Sort: \(model.arrangement.sort.title)", name: "Sort") {
                LabSort.allCases.map { sort in
                    .choice(sort.title, chosen: model.arrangement.sort == sort) { model.arrangement.sort = sort }
                }
            }
            LabSegmented("Card size", selection: $model.arrangement.size, options: LabCardSize.allCases, size: .mini) { Text($0.letter) }
                .fixedSize()
        }
        .padding(.horizontal, LabSpace.page).padding(.top, 8)
    }

    /// Neutral words with a chevron: the system's borderless menu takes the accent and reads as a link.
    private func headerMenu(_ title: String, name: String, rows: @escaping () -> [LabMenuRow]) -> some View {
        LabMenuButton(name: name, rows: { LabMenuRules.groups([(heading: name, rows: rows())]) }) { LabMenuLabel(title: title) }
            .buttonStyle(.labPill(.quiet, .small)).fixedSize()
    }

    /// Strips between the header and the grid, on the grid's own margins: a message, a machine to pair, nobody reachable.
    @ViewBuilder private var notices: some View {
        let message = fleet.notice ?? model.notice
        let away = allAway
        if message != nil || away {
            VStack(spacing: 8) {
                if let message {
                    LabGridStrip {
                        Text(message).font(.lab(.small)).foregroundStyle(LabColor.ink2)
                        Spacer(minLength: 8)
                        Button { fleet.notice = nil; model.notice = nil } label: { Image(systemName: "xmark").labIcon(11, .semibold) }
                            .buttonStyle(.labPill(.plain, .mini, round: true)).accessibilityLabel("Dismiss")
                    }
                }
                if away { awayStrip }
            }
            .padding(.horizontal, LabSpace.page).padding(.top, 10)
        }
    }

    /// Every paired machine is off the network.
    private var allAway: Bool {
        awaySettled && !laptops.isEmpty && laptops.allSatisfy {
            switch model.state(of: $0) {
            case .offline, .asleep, .waking: return true
            default: return false
            }
        }
    }

    /// The commands for what is paired here: the Mac one unless every machine is a PC, and the Windows one when there is a PC.
    private var awaySystems: [LabInstallSystem] {
        let windows = laptops.map { model.hub.family(for: $0.id) == .windows }
        return LabInstallSystem.allCases.filter { $0 == .windows ? windows.contains(true) : windows.contains(false) }
    }

    private var awayStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "wifi.slash").labIcon(14).foregroundStyle(LabColor.muted).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("No machine is reachable").font(.lab(.heading, .semibold))
                    Text("Check that they are on and on this network. To add or reinstall one, run this on it.")
                        .font(.lab(.small)).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button { model.showingAddMachine = true } label: { LabIconLabel(title: "Add machine", symbol: "plus") }
                    .buttonStyle(.labPill(.main, .small))
            }
            ForEach(awaySystems) { system in
                LabMonoField(text: system.command, copyHelp: "Copy the install command")
            }
        }
        .padding(16)
        .labCard()
        .accessibilityElement(children: .contain)
    }

    private func pairBanner(_ device: LabFoundDevice) -> some View {
        HStack(spacing: 12) {
            Text("\(device.name) is ready to pair").font(.lab(.heading, .semibold)).lineLimit(1)
            Text(device.settingUp ? "Setting up permissions\u{2026}" : "On this network").font(.lab(.small)).lineLimit(1)
            Button("Not now") { model.dismissedPairing.insert(device.id) }.buttonStyle(.labPill(.white, .small))
            Button("Pair") { pairing = device }.buttonStyle(.labPill(.main, .small))
        }
        .padding(.leading, 22).padding(.trailing, 8).padding(.vertical, 8)
        .background(LabColor.honey, in: Capsule())
        .shadow(color: LabColor.shadow, radius: 16, y: 8)
        .accessibilityElement(children: .contain)
    }

    // MARK: Grid

    private var grid: some View {
        let sections = model.sections()
        let shown = sections.flatMap { $0.tiles.map(\.id) }
        let size = model.arrangement.size
        let columns = [GridItem(.adaptive(minimum: size.minWidth, maximum: size.minWidth * 1.4), spacing: LabSpace.gap, alignment: .top)]
        return GeometryReader { viewport in ScrollViewReader { scroller in ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if laptops.isEmpty, model.search.isEmpty, !shown.isEmpty {
                    firstUse(cardWidth: size.minWidth * 1.3, page: viewport.size.width) { cards(sections, columns: columns, shown: shown) }
                } else {
                    cards(sections, columns: columns, shown: shown)
                }
                if shown.isEmpty { Text("No machine matches \u{201C}\(model.search)\u{201D}.").foregroundStyle(LabColor.muted) }
            }
            .padding(.horizontal, LabSpace.page).padding(.vertical, 16)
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
        // This Mac is picked by name, not by "all".
        .onCommand(#selector(NSResponder.selectAll(_:))) { model.selection = Set(LabThisMac.forAll(shown)) }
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

    private func cards(_ sections: [(title: String?, tiles: [LabTile])], columns: [GridItem], shown: [String]) -> some View {
        ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
            VStack(alignment: .leading, spacing: 10) {
                if let title = section.title {
                    Text(title).labHeading(.section).accessibilityAddTraits(.isHeader)
                }
                LazyVGrid(columns: columns, alignment: .leading, spacing: LabSpace.gap) {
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
    }

    /// Only This Mac so far: how to add a laptop stands beside its card, tops in line, or under it on the same left edge
    /// when the page is too narrow for both.
    @ViewBuilder private func firstUse(cardWidth: CGFloat, page: CGFloat, @ViewBuilder card: () -> some View) -> some View {
        let gap: CGFloat = 40
        if page >= cardWidth + gap + 400 + 2 * LabSpace.page {
            HStack(alignment: .top, spacing: gap) {
                card().frame(width: cardWidth)
                addFirst.frame(maxWidth: 520, alignment: .leading)
            }
        } else {
            VStack(alignment: .leading, spacing: 32) {
                card()
                addFirst.frame(maxWidth: 520, alignment: .leading)
            }
        }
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
            Rectangle().fill(LabColor.act.opacity(0.10))
                .overlay(Rectangle().strokeBorder(LabColor.act.opacity(0.7), lineWidth: 1))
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

    private var floatingClearance: CGFloat { model.selection.isEmpty ? (offered == nil ? 0 : 72) : 84 }

    private var floating: some View {
        VStack(spacing: 8) {
            if let toast = actions.toast {
                LabToastView(toast: toast, ask: { actions.send(.askPermission($0.permission), on: [$0.machineID]) }).frame(maxWidth: 620).onTapGesture { actions.dismissToast() }.help("Click to dismiss")
            }
            LabMarkPill(fleet: fleet)
            if !model.selection.isEmpty { LabSelectionBar(model: model, fleet: fleet, actions: actions) }
            if !fleet.tiles.isEmpty, let device = offered { pairBanner(device) }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, fleet.state.isRunning || fleet.state == .saving ? 80 : 16)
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
    @State private var menuUp = false
    @State private var hovering = false
    @State private var thumbnail: CGImage?

    private var selected: Bool { model.selection.contains(tile.id) }

    var body: some View {
        let state = model.state(of: tile)
        Button(action: click) {
            VStack(alignment: .leading, spacing: 10) {
                // The picture's place; what is on it is drawn over the card (a button cannot sit inside a button).
                Color.clear.aspectRatio(16.0 / 10, contentMode: .fit)
                meta(state)
            }
            .padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 14)
            .contentShape(Rectangle())
        }
        // The ring and the badge are drawn here, over the picture.
        .labCardButton()
        .overlay(alignment: .top) {
            preview(state)
                .aspectRatio(16.0 / 10, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: LabRadius.thumb, style: .continuous))
                .padding(10)
        }
        .overlay(RoundedRectangle(cornerRadius: LabRadius.card, style: .continuous)
            .strokeBorder(ring(state).0, lineWidth: ring(state).1).allowsHitTesting(false))
        .onHover { hovering = $0; if $0 { actions.refreshLists(tile.id) } }
        .labContextMenu(name: "More for \(tile.label)", rows: menuRows)
        .task(id: tile.id) { thumbnail = LabThumbnailStore.shared.image(for: tile.id) }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityLabel("\(tile.label), \(state.word)")
        .accessibilityHint("Double-click or press Return to open its window. Space shows it large. Command-click to select.")
        .accessibilityAction(named: "Open") { openWindow.machine(tile.id, model: model) }
    }

    /// Chosen: deep green. Being recorded: red. In use: lime.
    private func ring(_ state: LabMachineState) -> (Color, CGFloat) {
        if selected { return (LabColor.act, 2.5) }
        switch state {
        case .recording, .starting: return (LabColor.red, 2.5)
        case .inUse: return (LabColor.live, 2)
        default: return (.clear, 0)
        }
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
            if showsBackdrop(state) { LabColor.black.allowsHitTesting(false) }
            else { LabColor.quietDeep.allowsHitTesting(false) }
            switch state {
            case .notStarted:
                calm("laptopcomputer") {
                    calmLine(LabThisMac.tryTitle)
                    Button { fleet.startThisMac() } label: { LabCardButtonLabel(title: "Start", prominent: true) }
                        .buttonStyle(.plain)
                    calmNote(LabThisMac.askLine)
                }
            case .turningOn:
                calm(nil) {
                    ProgressView().controlSize(.small).allowsHitTesting(false)
                    calmLine("Starting This Mac\u{2026}")
                    Button { fleet.stopThisMac() } label: { LabCardButtonLabel(title: "Stop") }.buttonStyle(.plain)
                }
            case .notIncluded:
                calm("shippingbox") { calmLine(LabThisMac.notIncluded) }
            case .problem(let why) where tile.id == LabThisMac.id && !tile.isConnected:
                calm("exclamationmark.triangle", tint: LabColor.amber) {
                    calmLine(why)
                    Button { fleet.startThisMac() } label: { LabCardButtonLabel(title: "Try again", prominent: true) }
                        .buttonStyle(.plain)
                }
            case .offline:
                calm("wifi.slash") { calmLine("Not on this network") }
            case .asleep:
                calm("moon") {
                    let why = actions.wakeBlockReason(tile.id)
                    // A plain secondary button, never faded: when it cannot work, pressing it says why.
                    Button {
                        if let why { actions.show(LabToast(text: why, failed: true)) } else { actions.wake(tile.id) }
                    } label: { LabCardButtonLabel(title: "Wake", prominent: why == nil) }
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
                            Image(systemName: "wifi.exclamationmark").labIcon(22, .regular).foregroundStyle(LabColor.honey)
                            Text(LabLivenessRules.label(seconds: s, linked: tile.isConnected)).font(.lab(.small, .semibold)).foregroundStyle(LabColor.onAct)
                        }
                        .multilineTextAlignment(.center).padding(.horizontal, 8).allowsHitTesting(false)
                    } else {
                        calm("wifi.exclamationmark", tint: LabColor.amber) { calmLine(LabLivenessRules.label(seconds: s, linked: tile.isConnected)) }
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
            // Kept while its own menu is up, so the card does not lose the button under it.
            if hovering || menuUp {
                LabMenuButton(name: "More for \(tile.label)", opened: { menuUp = $0 }, rows: menuRows) {
                    Image(systemName: "ellipsis").labIcon(13, .bold)
                }
                .buttonStyle(.labPill(.white, .mini, round: true)).fixedSize()
                .shadow(color: LabColor.shadow, radius: 6, y: 3)
                .padding(6)
                .help("More for \(tile.label)")
                .accessibilityLabel("More for \(tile.label)")
            }
        }
        // Only over a live picture: a veil's own words and button stay clear (⋯ has Open there).
        .overlay(alignment: .bottom) { if hovering, showsPicture(state) { quickActions.padding(6) } }
    }

    /// The ⋯ menu's rows, read each time the menu draws them.
    private var menuRows: () -> [LabMenuRow] {
        let model = model, fleet = fleet, actions = actions, tile = tile, openWindow = openWindow
        let rename = rename, remove = remove, tagRoom = tagRoom
        return {
            let id = tile.id, hub = model.hub
            actions.refreshLists(id)
            let info = hub.info(for: id)
            let target = actions.target(id)
            var facts = LabMachineMenuFacts(name: tile.label, target: target, update: hub.updateDisplay(for: id),
                                            setupTitle: LabDeviceRules.showSetupTitle(name: tile.label))
            if id == LabThisMac.id, let state = hub.thisMac?.state {
                facts.thisMac = LabThisMacMenuState(state: state, previewing: fleet.thisMacPreviewing)
            }
            facts.away = tile.isConnected ? nil : hub.blockReason(.lock, on: id) ?? "\(tile.label) is not connected."
            facts.recorded = tile.recorded
            facts.recordWhy = fleet.recordBlockReason([id])
            facts.gazeWhy = fleet.gazeBlockReason(for: tile)
            facts.gazeReady = tile.gaze.isReady
            facts.gazeActive = tile.gaze.isActive
            facts.newbieWhy = LabMachinesView.newbieWhy(tile, hub: hub)
            facts.levels = tile.levels
            facts.levelsWhy = LabLevelRules.blockReason(name: tile.label, connected: tile.isConnected, levels: tile.levels)
            facts.outputs = actions.outputs[id] ?? []
            facts.inputVolume = info?.inputVolume
            facts.bluetooth = fleet.bluetooth(of: tile)
            facts.focusSupported = hub.capabilities(for: id).has(.focusDND)
            facts.nightShift = info?.nightShift == true
            facts.nightName = LabPlatformCopy.nightShiftTitle(hub.family(for: id))
            facts.dark = info?.appearance == "dark"
            facts.keepAwake = info?.keepAwake == true
            facts.wifi = hub.network(for: id)
            facts.wakeWhy = actions.wakeBlockReason(id)
            facts.websiteWhy = fleet.web.openBlockReason([id])
            facts.websiteClosable = fleet.web.closeBlockReason([id]) == nil
            facts.websiteLine = fleet.web.line(id)
            facts.apps = actions.apps[id] ?? []
            facts.agentVersion = hub.paired.first { $0.id == id }?.agentVersion
            facts.setupWhy = fleet.showSetupBlockReason(for: tile)
            facts.prepareWhy = actions.blockReason(.prepare(LabPreset()), on: [id])
            facts.afterWhy = actions.blockReason(.finish(LabAfterTest()), on: [id])
            return LabMachineMenu.rows(facts) { choice in
                switch choice {
                case .open: openWindow.machine(id, model: model)
                case .control: openWindow.machine(id, control: true, model: model)
                case .record: model.record([id])
                case .stopRecording: fleet.stop()
                case .calibrateGaze: fleet.calibrateGaze(on: tile)
                case .gazeOff: fleet.stopGaze(on: tile)
                case .newbie: actions.sheet = .newbie(id)
                case let .volume(v, commit): fleet.setVolume(v, muted: false, on: tile, commit: commit)
                case .mute(let muted): fleet.setVolume(tile.levels?.volume ?? 0, muted: muted, on: tile, commit: true)
                case let .brightness(v, commit): fleet.setBrightness(v, on: tile, commit: commit)
                case .bluetooth(let on): fleet.setBluetooth(on, on: tile)
                case .network(let request): hub.requestNetwork(request, on: id)
                case .switchNetwork(let ssid): actions.sheet = .switchNetwork(id, ssid: ssid)
                case .wake: actions.wake(id)
                case .website(let closing): actions.sheet = .website([id], close: closing)
                case .openApp: actions.sheet = .openApp(id)
                case .openURL: actions.sheet = .openURL(id)
                case .refreshApps: actions.reloadLists(id)
                case .typeText: actions.sheet = .typeText(id)
                case .sendClipboard:
                    let text = NSPasteboard.general.string(forType: .string)
                    if let why = LabSendRules.clipboardBlockReason(text) { actions.show(LabToast(text: why, failed: true)) }
                    else { actions.send(.setClipboard(text ?? ""), on: [id]) }
                case .identify: fleet.identify(tile)
                case .rename: rename(tile)
                case .room: tagRoom(tile)
                case .update: fleet.update(tile)
                case .checkForUpdates: hub.checkForUpdates(force: true)
                case .showSetup: fleet.showSetup(on: tile)
                case .remove: remove(tile)
                case .prepare: actions.openPrepare([id])
                case .finishTest: actions.finishTest(id)
                case .startThisMac: fleet.startThisMac()
                case .stopThisMac: fleet.stopThisMac()
                }
            }
        }
    }

    private func showsPicture(_ state: LabMachineState) -> Bool {
        switch state {
        case .offline, .asleep, .waking, .heldByOther, .locked, .settingUp, .notResponding, .reconnecting,
             .notStarted, .turningOn, .notIncluded: return false
        default: return tile.silentSeconds == nil
        }
    }

    private var hasPicture: Bool { tile.stillImage != nil || tile.hasScreen || thumbnail != nil }

    private func showsBackdrop(_ state: LabMachineState) -> Bool {
        switch state {
        case .offline, .asleep, .waking, .heldByOther, .locked, .settingUp, .notStarted, .turningOn, .notIncluded: return false
        case .problem where tile.id == LabThisMac.id && !tile.isConnected: return false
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
        calm("exclamationmark.triangle", tint: LabColor.amber) {
            calmLine(missing.isEmpty ? notice : LabPlatformCopy.needs(missing, model.hub.family(for: tile.id)))
            if canAsk {
                HStack(spacing: 4) {
                    LabAskMenu(machine: tile.label, missing: missing) { actions.send(.askPermission($0), on: [tile.id]) }
                    LabMenuButton(name: "Set up", rows: {
                        [LabMenuRow(setupTitle, unavailable: fleet.showSetupBlockReason(for: tile)) { fleet.showSetup(on: tile) }]
                    }) { LabCardButtonLabel(symbol: "ellipsis") }
                        .buttonStyle(.plain).fixedSize()
                        .accessibilityLabel("More ways to set up \(tile.label)")
                }
            } else {
                Button { fleet.showSetup(on: tile) } label: { LabCardButtonLabel(title: setupTitle, prominent: why == nil) }
                    .buttonStyle(.plain).unavailable(because: why).help(why ?? "Opens the set-up window on \(tile.label)")
            }
        }
    }

    /// A state with no picture: a small icon, a line, and whatever can be done about it.
    private func calm<C: View>(_ symbol: String?, tint: Color = LabColor.muted, @ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: 8) {
            // A small card has no room for both the icon and a button.
            if let symbol, self.model.arrangement.size != .small {
                Image(systemName: symbol).labIcon(24, .regular).foregroundStyle(tint).allowsHitTesting(false).accessibilityHidden(true)
            }
            content()
        }
        .padding(.horizontal, 12)
    }

    private func calmLine(_ text: String) -> some View {
        Text(text).font(.lab(.small, .semibold)).foregroundStyle(LabColor.ink)
            .multilineTextAlignment(.center).lineLimit(2).allowsHitTesting(false)
    }

    private func calmNote(_ text: String) -> some View {
        Text(text).font(.lab(.caption)).foregroundStyle(LabColor.muted)
            .multilineTextAlignment(.center).lineLimit(3).allowsHitTesting(false)
    }

    /// What is on for this machine, as a small mark by its name.
    private func mark(_ word: String, _ symbol: String) -> some View {
        Image(systemName: symbol).labIcon(11, .semibold).foregroundStyle(LabColor.liveText)
            .help(word).accessibilityLabel(word)
    }

    /// "Recalibrate" (which does it) once the camera or face has gone.
    private func gazeChip(_ word: String) -> some View {
        Button { fleet.calibrateGaze(on: tile) } label: {
            Label(word, systemImage: "eye").font(.lab(.caption, .semibold)).foregroundStyle(LabColor.onAct)
                .padding(.horizontal, 9).padding(.vertical, 4).background(Capsule().fill(LabColor.tagScrim))
        }
        .buttonStyle(LabUndimmedButtonStyle())
        .disabled(fleet.gazeBlockReason(for: tile) != nil)
        .help("Gaze (Experimental). Click to calibrate again.")
    }

    private var quickActions: some View {
        let away = tile.isConnected ? nil : "\(tile.label) is not connected."
        return HStack(spacing: 2) {
            quick("Open", "macwindow", reason: nil) { openWindow.machine(tile.id, model: model) }
            if hub.offers(.control, on: tile.id) {
                quick("Control", "cursorarrow", reason: away) { openWindow.machine(tile.id, control: true, model: model) }
            }
            if hub.offers(.talk, on: tile.id) {
                LabTalkButton(fleet: fleet, ids: [tile.id], reason: away) { talking in
                    quickLabel(talking ? "Talking" : "Talk", talking ? "mic.fill" : "mic").padding(.horizontal, 4)
                }
            }
            if hub.offers(.listen, on: tile.id) {
                // Filled while this Mac plays the tester.
                quick(tile.muted ? "Listen" : "Listening", tile.muted ? "speaker.wave.2" : "speaker.wave.2.fill", reason: away) {
                    fleet.setMuted(!tile.muted, on: tile)
                }
                .foregroundStyle(tile.muted ? LabColor.ink : LabColor.liveText)
                .background { if !tile.muted { Capsule().fill(LabColor.liveSoft) } }
            }
        }
        // One button alone does not stretch across the card.
        .frame(maxWidth: hub.offers(.control, on: tile.id) ? .infinity : 96)
        .padding(4)
        .labFloating(corner: 26)
    }

    private func quick(_ title: String, _ symbol: String, reason: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) { quickLabel(title, symbol) }.buttonStyle(.plain).unavailable(because: reason).help(reason ?? title)
    }

    /// Icon over word, so four fit side by side; on small cards the icon alone (the tooltip has the word).
    private func quickLabel(_ title: String, _ symbol: String) -> some View {
        VStack(spacing: 2) {
            Image(systemName: symbol).labIcon(14).frame(height: 17)
            if model.arrangement.size != .small { Text(title).font(.lab(.tiny, .semibold)).lineLimit(1) }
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
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                LabStateDot(dot: dot)
                Text(tile.label).font(.lab(.heading, .semibold)).lineLimit(1).layoutPriority(1)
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
                    // A long name shortens; the state is always read in full.
                    LabStatusWord(dot: dot, word: word).fixedSize()
                }
            }
            // The facts start under the name, not under the dot.
            VStack(alignment: .leading, spacing: 4) {
            modelRow(device, room: self.model.arrangement.rooms[tile.id], update: update)
            if tile.id == LabThisMac.id {
                // The one line saying why there is no Control or Talk here.
                Text(LabThisMac.why).font(.lab(.caption)).foregroundStyle(LabColor.muted).lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true).help(LabThisMac.why)
            } else {
                Text(line.isEmpty ? " " : line.capitalizedFirst).font(.lab(.small)).monospacedDigit().foregroundStyle(LabColor.muted).lineLimit(1).help(line)
            }
            if case .updating = hub.updateDisplay(for: tile.id) {
                LabUpdateRow(display: hub.updateDisplay(for: tile.id), deviceName: tile.label, compact: true)
            } else if case .failed = hub.updateDisplay(for: tile.id) {
                LabUpdateRow(display: hub.updateDisplay(for: tile.id), deviceName: tile.label, compact: true) { fleet.update(tile) }
            }
            }
            .padding(.leading, 14)
        }
        .padding(.horizontal, 6)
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
        .font(.lab(.small)).foregroundStyle(LabColor.muted)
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
            Circle().fill(selected ? LabColor.act : LabColor.night.opacity(0.4))
            Circle().strokeBorder(LabColor.onAct, lineWidth: 1.5)
            if selected { Image(systemName: "checkmark").labIcon(10, .heavy).foregroundStyle(LabColor.onAct) }
        }
        .frame(width: 22, height: 22)
        .shadow(color: LabColor.shadow, radius: 3, y: 1)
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
        if plain { content } else { content.background(LabColor.surface, in: Capsule()) }
    }

    private var content: some View {
        HStack(spacing: 7) {
            if starting {
                ProgressView().controlSize(.mini)
                Text("Starting recording\u{2026}").font(.lab(.small, .semibold))
            } else {
                Circle().fill(paused ? LabColor.muted : LabColor.timeDot).frame(width: 9, height: 9)
                Text("\(paused ? "PAUSED" : "REC") \(LabConsoleRules.clock(ms: ms))").font(.lab(.body, .semibold)).monospacedDigit()
                    .foregroundStyle(paused ? LabColor.muted : LabColor.red)
            }
        }
        .lineLimit(1).fixedSize()
        .padding(.horizontal, 6).padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(starting ? "Starting recording" : paused ? "Paused" : "Recording")
        .accessibilityValue(starting ? "" : LabConsoleRules.clock(ms: ms))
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
                .background(configuration.isPressed ? LabColor.quietDeep : hovering ? LabColor.quiet : Color.clear,
                            in: RoundedRectangle(cornerRadius: LabRadius.field, style: .continuous))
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
        // An action none of the selected machines has is not there.
        let offered = { (feature: LabMachineFeature) in ids.contains { model.hub.offers(feature, on: $0) } }
        let talkNone = connected.contains { model.hub.offers(.talk, on: $0.id) } ? nil : "None of the selected machines is connected."
        HStack(spacing: 4) {
            HStack(spacing: 8) {
                Button { model.selection = [] } label: {
                    Image(systemName: "xmark").labIcon(11, .bold)
                }
                .buttonStyle(.labPill(.quiet, .mini, round: true)).help("Clear the selection (Esc)").accessibilityLabel("Clear the selection")
                Text("\(ids.count) selected").font(.lab(.small, .semibold)).monospacedDigit().fixedSize()
            }
            .padding(.leading, 10)
            Rectangle().fill(LabColor.line).frame(width: 1, height: 28).padding(.horizontal, 8)
            item("Record", "record.circle", reason: fleet.recordBlockReason(ids)) { model.record(ids) }
            if offered(.talk) {
                LabTalkButton(fleet: fleet, ids: ids, reason: talkNone) { talking in
                    label(talking ? "Talking" : "Talk", talking ? "mic.fill" : "mic")
                }
            }
            item("Gaze", "eye", help: "Calibrate gaze (Experimental) on each selected machine",
                 reason: connected.contains { fleet.gazeBlockReason(for: $0) == nil } ? nil : none ?? "The selected machines are calibrating now.") {
                fleet.calibrateGaze(on: ids)
            }
            if offered(.sound) {
                item("Volume", "speaker.wave.2", reason: connected.contains { $0.levels?.volume != nil } ? nil : LabLevelRules.noVolume) { showing = .volume }
                    .labCardPopover(isPresented: Binding(get: { showing == .volume }, set: { if !$0 { showing = nil } }), name: "Volume", above: true) { slider(.volume) }
            }
            if offered(.display) {
                item("Brightness", "sun.max", reason: connected.contains { $0.levels?.brightness != nil } ? nil : LabLevelRules.noBrightness) { showing = .brightness }
                    .labCardPopover(isPresented: Binding(get: { showing == .brightness }, set: { if !$0 { showing = nil } }), name: "Brightness", above: true) { slider(.brightness) }
            }
            if !switchable.isEmpty {
                item("Bluetooth", "dot.radiowaves.left.and.right", reason: nil) { showing = .bluetooth }
                    .labCardPopover(isPresented: Binding(get: { showing == .bluetooth }, set: { if !$0 { showing = nil } }), name: "Bluetooth", above: true) {
                        LabManyBluetooth(fleet: fleet, tiles: switchable)
                    }
            }
            LabMenuButton(name: "Website", above: true, rows: {
                LabMenuItems.website(openWhy: fleet.web.openBlockReason(ids), closable: fleet.web.closeBlockReason(ids) == nil,
                                     line: ids.count == 1 ? fleet.web.line(ids[0]) : nil) { actions.sheet = .website(ids, close: $0) }
            }) { label("Website", "globe") }
                .buttonStyle(LabBarButtonStyle()).fixedSize()
            if offered(.prepare) {
                item("Prepare", "checklist", help: "Prepare for test", reason: actions.blockReason(.prepare(LabPreset()), on: ids)) { actions.openPrepare(ids) }
            }
            if offered(.power) {
                item("Lock", "lock", reason: actions.blockReason(.lock, on: ids)) { actions.send(.lock, on: ids) }
                item("Restart", "arrow.clockwise", reason: actions.blockReason(.restart, on: ids)) {
                    actions.send(.restart, on: ids)
                }
            }
        }
        .padding(8)
        .labFloating(corner: LabRadius.panel)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Actions for \(ids.count) selected machines")
    }

    /// Every action has the same cell, so the bar reads as one row.
    private func label(_ title: String, _ symbol: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: symbol).labIcon(15).frame(height: 18)
            Text(title).font(.lab(.caption, .semibold)).lineLimit(1)
        }
        .frame(width: 72, height: 46).contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }

    private func item(_ title: String, _ symbol: String, help: String? = nil, reason: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) { label(title, symbol) }.buttonStyle(LabBarButtonStyle()).unavailable(because: reason).help(reason ?? help ?? title)
    }

    /// The selected machines that offer the Bluetooth switch.
    private var switchable: [LabTile] { tiles.filter { $0.isConnected && fleet.bluetooth(of: $0) != nil } }

    private func slider(_ level: Level) -> some View {
        let count = tiles.filter { model.hub.offers(level == .volume ? .sound : .display, on: $0.id) }.count
        return LabManySlider(title: level == .volume ? "Volume of \(count) machines" : "Brightness of \(count) machines",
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
                Text("Bluetooth on \(tiles.count) \(tiles.count == 1 ? "machine" : "machines")").font(.lab(.small, .semibold))
                Spacer()
                Text(LabBluetoothRules.summary(states)).font(.lab(.caption)).foregroundStyle(LabColor.muted)
            }
            HStack(spacing: 8) {
                button("Turn on", on: true, unavailable: !states.contains(false))
                button("Turn off", on: false, unavailable: !states.contains(true))
            }
            Text(LabBluetoothRules.caution).font(.lab(.caption)).foregroundStyle(LabColor.muted).fixedSize(horizontal: false, vertical: true)
        }
        .padding(16).frame(width: 300).labPopover()
    }

    private func button(_ title: String, on: Bool, unavailable: Bool) -> some View {
        Button(title) { for t in tiles { fleet.setBluetooth(on, on: t) } }
            .buttonStyle(.labPill(.quiet, .small, fullWidth: true))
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
                Text(title).font(.lab(.small, .semibold))
                Spacer()
                Text(LabLevelRules.percent(value)).font(.lab(.caption)).monospacedDigit().foregroundStyle(LabColor.muted)
            }
            Slider(value: Binding(get: { value }, set: { v in
                value = v
                if Date().timeIntervalSince(lastSent) >= LabLevelRules.sendInterval { lastSent = Date(); changed(v, false) }
            }), in: 0...1) { editing in if !editing { changed(value, true) } }
            .accessibilityLabel(title)
        }
        .padding(16).frame(width: 300).labPopover()
    }
}

// MARK: Room tag

struct LabRoomSheet: View {
    @ObservedObject var model: LabModel
    let tile: LabTile
    let done: () -> Void
    @State private var room = ""

    var body: some View {
        LabDialog(title: "Room of \(tile.label)", message: "Optional. Group the grid by room to keep the machines of one room together.") {
            TextField("Room A", text: $room).textFieldStyle(.lab(height: 44)).onSubmit(save).accessibilityLabel("Room")
        } buttons: {
            Spacer()
            Button("Cancel", action: done).buttonStyle(.labPill()).keyboardShortcut(.cancelAction)
            Button("Save", action: save).buttonStyle(.labPill(.main)).keyboardShortcut(.defaultAction)
        }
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
        HStack(spacing: 10) {
            Circle().fill(fleet.state == .paused ? LabColor.muted : LabColor.timeDot).frame(width: 9, height: 9).accessibilityHidden(true)
            LabNoteField(fleet: fleet, device: nil,
                         prompt: "Add a note to the recording (\(fleet.recordedTiles.map(\.label).joined(separator: ", ")))\u{2026}",
                         selection: selection, fill: .clear)
            if let line = fleet.storageLine {
                Text(line.text).font(.lab(.caption)).foregroundStyle(line.warning ? LabColor.ink : LabColor.muted).help(line.help).lineLimit(1)
            }
        }
        .padding(.leading, 18).padding(.trailing, 10).frame(minHeight: 48)
        .labCard(corner: LabRadius.field)
        .padding(.horizontal, LabSpace.page).padding(.top, 8).padding(.bottom, 20)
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
    /// The field's fill: none where it sits inside a sand bar.
    var fill: Color = LabColor.surface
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
                .textFieldStyle(.lab(fill: fill))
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
            HStack(spacing: 5) {
                Image(systemName: "tag").labIcon(11, .semibold)
                Text("Tag")
                Image(systemName: "chevron.up.chevron.down").labIcon(9, .semibold).opacity(0.6)
            }
        }
        .buttonStyle(.labPill(fill == .clear ? .white : .quiet, .small))
        .fixedSize()
        .unavailable(because: why)
        .help(why ?? "Mark this moment (1 to 4, or 0)")
        .accessibilityLabel("Tag this moment")
        .labCardPopover(isPresented: $choosing, name: "Tag", above: true) { LabTagList(who: who ?? "", choose: choose) }
    }

    private func choose(_ tag: LabTag) {
        choosing = false
        let words = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let receipt = fleet.mark(tag, scope: scope, text: words, startedAt: words.isEmpty ? nil : startedAt)
        guard receipt != nil else { return }
        if words.isEmpty {
            wordsFor = receipt
            // After the card has closed, or the field cannot take the cursor.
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
            LabColor.sheetScrim.contentShape(Rectangle()).onTapGesture(perform: close)
            VStack(spacing: 12) {
                HStack(spacing: 8) {
                    LabStateDot(dot: state.dot)
                    Text(tile.label).font(.lab(.heading, .semibold)).lineLimit(1)
                    LabStatusWord(dot: state.dot, word: state.word)
                    Spacer(minLength: 16)
                    Text("Space to close").font(.lab(.caption)).foregroundStyle(LabColor.muted)
                    Button("Open", action: open).buttonStyle(.labPill(.main, .small))
                }
                ZStack {
                    if live {
                        LabColor.black
                        LabMachinePicture(tile: tile, thumbnail: nil)
                    } else {
                        Rectangle().fill(LabColor.quiet)
                        Text("No live picture").font(.lab(.small)).foregroundStyle(LabColor.muted)
                    }
                }
                .aspectRatio(tile.stillImage.map { CGFloat($0.width) / CGFloat($0.height) } ?? tile.screenAspect, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .padding(14)
            .labFloating(corner: LabRadius.card)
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
        .font(.lab(.caption, .semibold)).lineLimit(1)
        .foregroundStyle(prominent ? LabColor.onAct : LabColor.ink)
        .padding(.horizontal, 14).frame(height: 30)
        .background(prominent ? LabColor.act : LabColor.surface, in: Capsule())
        .contentShape(Capsule())
    }
}

/// A strip above the grid: one row, on the grid's margins.
struct LabGridStrip<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(spacing: 8) { content() }
            .padding(.leading, 18).padding(.trailing, 10).frame(minHeight: 48)
            .labCard(corner: LabRadius.field)
            .accessibilityElement(children: .contain)
    }
}
