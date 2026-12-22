//
//  LabMachinesView.swift
//
//  The Machines grid (docs/specs/lab-machines.md, "The Machines grid"; mockup `.context/artifacts/lab-machines-mockup`):
//  one card per paired machine with a small live picture, its name, a one-word state and a mono status line; hover actions
//  and the ⋯ menu; group by room, sort, card size and drag to reorder; drag a box on the background to select (LabDragSelectRules); several selected act together from the bar at the
//  bottom; the ready-to-pair banner; the recording's note field.
//
import AppKit
import SwiftUI

struct LabMachinesView: View {
    @ObservedObject var model: LabModel
    @ObservedObject var fleet: LabControlRoomModel
    @ObservedObject var hub: LabDeviceHub
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var gridFocused: Bool
    @State private var pairing: LabFoundDevice?
    @State private var renaming: LabTile?
    @State private var removing: LabTile?
    @State private var tagging: LabTile?
    /// Where each card is drawn, in the grid's content coordinates. Cards scrolled out of a lazy grid keep their last place.
    @State private var cardFrames: [String: CGRect] = [:]
    @State private var drag: LabGridDrag?
    @GestureState private var dragBox: CGRect?

    private static let gridSpace = "labMachinesGrid"

    var body: some View {
        VStack(spacing: 0) {
            if fleet.tiles.isEmpty { empty } else {
                header
                notices
                grid
                if fleet.state.isRunning || fleet.state == .saving { LabFleetNoteBar(fleet: fleet) }
            }
        }
        .overlay(alignment: .bottom) { floating }
        .sheet(item: $pairing) { device in LabPairSheet(hub: hub, device: device) { pairing = nil } }
        .sheet(item: $renaming) { tile in
            LabRenameSheet(current: tile.label, others: hub.paired.filter { $0.id != tile.id }.map(\.name)) { name in
                hub.rename(id: tile.id, to: name)
            } done: { renaming = nil }
        }
        .sheet(item: $tagging) { tile in LabRoomSheet(model: model, tile: tile) { tagging = nil } }
        .confirmationDialog(removing.map { WifiDeviceRules.removeConfirmTitle(name: $0.label) } ?? "",
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            Button(WifiDeviceRules.removeConfirmButton, role: .destructive) { if let r = removing { hub.remove(id: r.id) }; removing = nil }
            Button("Cancel", role: .cancel) { removing = nil }
        } message: { Text("It is forgotten here and must be paired again with a new code.") }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 4_000_000_000)
                hub.recheckPermissions()
            }
        }
    }

    private var empty: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                LabSetupGuide()
                Button { model.showingAddMachine = true } label: { Label("Add machine", systemImage: "plus") }
                    .buttonStyle(.borderedProminent).tint(Brand.buttonFill)
            }
            .frame(maxWidth: 520, alignment: .leading)
            .padding(32).frame(maxWidth: .infinity)
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 14) {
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
        .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 4)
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

    @ViewBuilder private var notices: some View {
        if let notice = fleet.notice ?? model.notice {
            HStack(spacing: 8) {
                Text(notice).font(.callout).foregroundStyle(.secondary)
                Button { fleet.notice = nil; model.notice = nil } label: { Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)) }
                    .buttonStyle(.plain).foregroundStyle(.secondary).accessibilityLabel("Dismiss")
                Spacer()
            }
            .padding(.horizontal, 20).padding(.top, 4)
        }
    }

    // MARK: Grid

    private var grid: some View {
        let sections = model.sections()
        let shown = sections.flatMap { $0.tiles.map(\.id) }
        let size = model.arrangement.size
        let columns = [GridItem(.adaptive(minimum: size.minWidth, maximum: size.minWidth * 1.4), spacing: 16, alignment: .top)]
        return GeometryReader { viewport in ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
                    VStack(alignment: .leading, spacing: 10) {
                        if let title = section.title {
                            Text(title).font(.system(size: 13, weight: .bold)).accessibilityAddTraits(.isHeader)
                        }
                        LazyVGrid(columns: columns, alignment: .leading, spacing: 16) {
                            ForEach(section.tiles) { tile in
                                LabMachineCard(model: model, fleet: fleet, tile: tile,
                                               rename: { renaming = $0 }, remove: { removing = $0 }, tagRoom: { tagging = $0 })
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
            .onPreferenceChange(LabCardFrames.self) { cardFrames.merge($0) { _, new in new } }
        } }
        .focusable().focused($gridFocused).focusEffectDisabled()
        .onCommand(#selector(NSResponder.selectAll(_:))) { model.selection = Set(shown) }
        .onExitCommand { model.selection = []; drag?.cancelled = true }
        .onAppear { gridFocused = true }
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

    private var floatingClearance: CGFloat {
        if !model.selection.isEmpty { return 84 }
        return offered == nil ? 0 : 60
    }

    private var floating: some View {
        VStack(spacing: 10) {
            if let device = offered {
                HStack(spacing: 10) {
                    LabStateDot(dot: .running)
                    Text("\(device.name) is ready to pair").font(.system(size: 13, weight: .semibold))
                    Text(device.settingUp ? "Setting up permissions\u{2026}" : "On this network").font(.system(size: 12)).foregroundStyle(.secondary)
                    Button("Pair") { pairing = device }.buttonStyle(.borderedProminent).tint(Brand.buttonFill).controlSize(.small)
                    Button("Not now") { model.dismissedPairing.insert(device.id) }.controlSize(.small)
                }
                .padding(.horizontal, 14).padding(.vertical, 9)
                .greenroomGlass(in: Capsule())
                .accessibilityElement(children: .contain)
            }
            if !model.selection.isEmpty { LabSelectionBar(model: model, fleet: fleet) }
        }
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
    @ObservedObject var tile: LabTile
    var rename: (LabTile) -> Void
    var remove: (LabTile) -> Void
    var tagRoom: (LabTile) -> Void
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
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
                .padding(8)
        }
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(Brand.green, lineWidth: selected ? 2 : state == .inUse ? 1.5 : 0).allowsHitTesting(false))
        .onHover { hovering = $0 }
        .contextMenu { LabMachineMenu(model: model, fleet: fleet, tile: tile, rename: rename, remove: remove, tagRoom: tagRoom) }
        .task(id: tile.id) { thumbnail = LabThumbnailStore.shared.image(for: tile.id) }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityLabel("\(tile.label), \(state.word)")
        .accessibilityHint("Double-click to open its window. Command-click to select.")
        .accessibilityAction(named: "Open") { openWindow.machine(tile.id, model: model) }
    }

    private func click() {
        let event = NSApp.currentEvent
        if (event?.clickCount ?? 1) >= 2 {
            model.selection = []
            openWindow.machine(tile.id, model: model)
        } else {
            model.selection = LabSelectionRules.click(tile.id, command: event?.modifierFlags.contains(.command) == true, in: model.selection)
        }
    }

    // MARK: Picture

    @ViewBuilder private func preview(_ state: LabMachineState) -> some View {
        ZStack {
            Color.black
            switch state {
            case .offline:
                veil("display.trianglebadge.exclamationmark") {
                    Text(model.lastSeenWords(tile).capitalizedFirst).font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.6))
                }
            case .asleep:
                veil("moon") {
                    Button {} label: {
                        Text("Wake").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 12).padding(.vertical, 4)
                            .background(Brand.buttonFill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(LabUndimmedButtonStyle()).unavailable(because: LabAgentNeeds.reason)
                    Text("Wake may not work on this network").font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.6))
                }
            case .locked:
                veil("lock") {
                    Text("Screen is locked").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                    Text("Control resumes on unlock").font(.system(size: 10.5)).foregroundStyle(.white.opacity(0.6))
                }
            case .settingUp(let notice):
                veil("exclamationmark.triangle", tint: .labAmber) {
                    Text(notice).font(.system(size: 11)).foregroundStyle(.white.opacity(0.85)).multilineTextAlignment(.center)
                    let why = fleet.showSetupBlockReason(for: tile)
                    Button(LabDeviceRules.showSetupTitle(name: tile.label)) { fleet.showSetup(on: tile) }
                        .controlSize(.small).unavailable(because: why)
                }
            default:
                picture
            }
        }
        .overlay(alignment: .topLeading) {
            HStack(spacing: 6) {
                if !model.selection.isEmpty { LabSelectionBadge(selected: selected) }
                if case .recording(let ms) = state { LabRecPill(ms: ms, paused: fleet.state == .paused) }
            }
            .padding(8)
        }
        .overlay(alignment: .topTrailing) {
            if hovering {
                Menu { LabMachineMenu(model: model, fleet: fleet, tile: tile, rename: rename, remove: remove, tagRoom: tagRoom) } label: {
                    Image(systemName: "ellipsis").font(.system(size: 12, weight: .bold)).frame(width: 28, height: 22)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .greenroomGlass(in: Capsule(), interactive: true)
                .padding(6)
                .accessibilityLabel("More for \(tile.label)")
            }
        }
        .overlay(alignment: .bottom) { if hovering { quickActions.padding(6) } }
    }

    @ViewBuilder private var picture: some View {
        if let image = tile.stillImage {
            Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit)
        } else if tile.hasScreen {
            LabPictureView(port: tile.screenPort)
        } else if let thumbnail {
            Image(decorative: thumbnail, scale: 1).resizable().aspectRatio(contentMode: .fit).saturation(0.2).opacity(0.55)
        } else {
            VStack(spacing: 6) {
                Image(systemName: "display").font(.system(size: 22, weight: .light))
                Text(tile.isConnected ? "Waiting for the screen\u{2026}" : "Connecting\u{2026}").font(.system(size: 11))
            }
            .foregroundStyle(.white.opacity(0.45))
        }
    }

    private func veil<C: View>(_ symbol: String, tint: Color = .white.opacity(0.6), @ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: 20, weight: .light)).foregroundStyle(tint)
            content()
        }
        .padding(.horizontal, 10)
    }

    private var quickActions: some View {
        let away = tile.isConnected ? nil : "\(tile.label) is not connected."
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        return HStack(spacing: 2) {
            quick("Open", "macwindow", reason: nil) { openWindow.machine(tile.id, model: model) }
            quick("Control", "cursorarrow", reason: away) { openWindow.machine(tile.id, control: true, model: model) }
            LabHoldToTalk(fleet: fleet, ids: [tile.id], reason: away) { quickLabel("Talk", "mic") }
            quick(tile.muted ? "Listen" : "Mute", tile.muted ? "speaker.wave.2" : "speaker.slash", reason: away) {
                fleet.setMuted(!tile.muted, on: tile)
            }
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
        let status = hub.statuses[tile.id]
        var model = LabMachineText.modelLine(model: tile.facts.model, system: status?.system ?? "", room: self.model.arrangement.rooms[tile.id])
        if state != .updateAvailable, case .available = hub.updateDisplay(for: tile.id) { model += model.isEmpty ? "Update available" : " \u{00B7} Update available" }
        let line = LabMachineText.statusLine(facts: tile.facts, roundTripMs: tile.roundTripMs,
                                             offlineWords: state == .offline ? self.model.lastSeenWords(tile) : nil)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                LabStateDot(dot: state.dot)
                Text(tile.label).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                LabSpeakingBars(speaking: tile.speaking, reduceMotion: reduceMotion)
                Spacer(minLength: 4)
                Text(state.word).font(.system(size: 11, weight: .medium)).lineLimit(1)
                    .foregroundStyle(state.dot == .warning ? AnyShapeStyle(Color.labAmberText) : state.dot == .recording ? AnyShapeStyle(Color.red) : AnyShapeStyle(.secondary))
            }
            Text(model.isEmpty ? " " : model).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            Text(line.isEmpty ? " " : line).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).lineLimit(1)
            if case .updating = hub.updateDisplay(for: tile.id) {
                LabUpdateRow(display: hub.updateDisplay(for: tile.id), deviceName: tile.label, compact: true)
            } else if case .failed = hub.updateDisplay(for: tile.id) {
                LabUpdateRow(display: hub.updateDisplay(for: tile.id), deviceName: tile.label, compact: true) { fleet.update(tile) }
            }
        }
        .padding(.horizontal, 4).padding(.bottom, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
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

/// "● REC 04:12" over a recorded picture.
struct LabRecPill: View {
    let ms: Int
    var paused = false

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(paused ? Color.secondary : Color.red).frame(width: 8, height: 8)
            Text("\(paused ? "PAUSED" : "REC") \(LabConsoleRules.clock(ms: ms))").font(.system(size: 11, weight: .semibold, design: .monospaced)).monospacedDigit()
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .greenroomGlass(in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(paused ? "Paused" : "Recording")
        .accessibilityValue(LabConsoleRules.clock(ms: ms))
    }
}

// MARK: The ⋯ menu

struct LabMachineMenu: View {
    @ObservedObject var model: LabModel
    let fleet: LabControlRoomModel
    let tile: LabTile
    var rename: (LabTile) -> Void
    var remove: (LabTile) -> Void
    var tagRoom: (LabTile) -> Void
    @Environment(\.openWindow) private var openWindow

    private static let steps = [0.0, 0.25, 0.5, 0.75, 1]

    var body: some View {
        let hub = model.hub
        let levels = tile.levels
        let away = tile.isConnected ? nil : "\(tile.label) is not connected."
        Button("Open") { openWindow.machine(tile.id, model: model) }
        Button("Control") { openWindow.machine(tile.id, control: true, model: model) }.disabled(away != nil)
        if tile.recorded {
            Button("Stop Recording") { fleet.stop() }
        } else {
            let why = fleet.recordBlockReason([tile.id])
            Button("Record") { model.record([tile.id]) }.disabled(why != nil).help(why ?? "Record this machine")
        }
        Divider()
        Menu("Sound") {
            let why = LabLevelRules.blockReason(name: tile.label, connected: tile.isConnected, levels: levels)
            Menu("Output volume") {
                ForEach(Self.steps, id: \.self) { v in
                    Button(LabLevelRules.percent(v)) { fleet.setVolume(v, muted: false, on: tile, commit: true) }
                }
            }
            .disabled(levels?.volume == nil).help(why ?? "")
            Button(levels?.muted == true ? "Unmute" : "Mute") { fleet.setVolume(levels?.volume ?? 0, muted: levels?.muted != true, on: tile, commit: true) }
                .disabled(levels?.volume == nil)
            LabFadedItem(title: "Output device")
            LabFadedItem(title: "Input volume")
            Text(LabAgentNeeds.reason)
        }
        Menu("Display") {
            Menu("Brightness") {
                ForEach(Self.steps.dropFirst(), id: \.self) { v in
                    Button(LabLevelRules.percent(v)) { fleet.setBrightness(v, on: tile, commit: true) }
                }
            }
            .disabled(levels?.brightness == nil)
            LabFadedItem(title: "Night Shift")
            LabFadedItem(title: "True Tone")
            LabFadedItem(title: "Dark appearance")
            Text(LabAgentNeeds.reason)
        }
        Menu("Focus") {
            LabFadedItem(title: "Do Not Disturb")
            Text(LabAgentNeeds.reason)
        }
        Menu("Power") {
            ForEach(["Lock screen", "Sleep display", "Sleep", "Restart\u{2026}", "Log out\u{2026}", "Shut down\u{2026}", "Keep awake during session"], id: \.self) {
                LabFadedItem(title: $0)
            }
            Text(LabAgentNeeds.reason)
        }
        Menu("Wake") {
            LabFadedItem(title: "Wake")
            Text(LabAgentNeeds.reason)
        }
        Menu("Apps") {
            ForEach(["Open app\u{2026}", "Open URL\u{2026}", "Quit app\u{2026}", "Force quit\u{2026}", "Hide others"], id: \.self) { LabFadedItem(title: $0) }
            Text(LabAgentNeeds.reason)
        }
        Menu("Input") {
            Button("Control") { openWindow.machine(tile.id, control: true, model: model) }.disabled(away != nil)
            Text("Send keys and Type text are in its window")
            LabFadedItem(title: "Send clipboard")
            LabFadedItem(title: "Get clipboard")
            Text(LabAgentNeeds.reason)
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
            default: Text("Agent \(hub.paired.first { $0.id == tile.id }?.agentVersion ?? "version unknown")")
            }
            let setup = fleet.showSetupBlockReason(for: tile)
            Button(LabDeviceRules.showSetupTitle(name: tile.label)) { fleet.showSetup(on: tile) }.disabled(setup != nil).help(setup ?? "")
            LabFadedItem(title: "Restart agent")
            Divider()
            Button("Remove\u{2026}", role: .destructive) { remove(tile) }.disabled(tile.recorded)
        }
        Divider()
        LabFadedItem(title: "Prepare for test")
    }
}

// MARK: Several selected

struct LabSelectionBar: View {
    @ObservedObject var model: LabModel
    @ObservedObject var fleet: LabControlRoomModel
    @State private var showing: Level?

    private enum Level: String, Identifiable { case volume, brightness; var id: String { rawValue } }

    private var tiles: [LabTile] { fleet.tiles.filter { model.selection.contains($0.id) } }

    var body: some View {
        let ids = tiles.map(\.id)
        let connected = tiles.filter(\.isConnected)
        let none = connected.isEmpty ? "None of the selected machines is connected." : nil
        HStack(spacing: 4) {
            Text("\(ids.count) selected").font(.system(size: 12.5, weight: .bold)).padding(.leading, 8).padding(.trailing, 12)
            item("Record", "record.circle", reason: fleet.recordBlockReason(ids)) { model.record(ids) }
            LabHoldToTalk(fleet: fleet, ids: ids, reason: none) { label("Talk to all", "mic") }
            item("Volume", "speaker.wave.2", reason: connected.contains { $0.levels?.volume != nil } ? nil : LabLevelRules.noVolume) { showing = .volume }
                .popover(isPresented: Binding(get: { showing == .volume }, set: { if !$0 { showing = nil } })) { slider(.volume) }
            item("Brightness", "sun.max", reason: connected.contains { $0.levels?.brightness != nil } ? nil : LabLevelRules.noBrightness) { showing = .brightness }
                .popover(isPresented: Binding(get: { showing == .brightness }, set: { if !$0 { showing = nil } })) { slider(.brightness) }
            item("Prepare for test", "checklist", reason: LabAgentNeeds.reason) {}
            item("Lock", "lock", reason: LabAgentNeeds.reason) {}
            item("Restart", "arrow.clockwise", reason: LabAgentNeeds.reason) {}
        }
        .padding(8)
        .greenroomGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Actions for \(ids.count) selected machines")
    }

    private func label(_ title: String, _ symbol: String) -> some View {
        VStack(spacing: 3) {
            Image(systemName: symbol).font(.system(size: 15)).frame(height: 18)
            Text(title).font(.system(size: 11, weight: .medium)).lineLimit(1)
        }
        .frame(minWidth: 44)
        .padding(.horizontal, 8).padding(.vertical, 4).contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }

    private func item(_ title: String, _ symbol: String, reason: String?, action: @escaping () -> Void) -> some View {
        Button(action: action) { label(title, symbol) }.buttonStyle(.plain).unavailable(because: reason).help(reason ?? title)
    }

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

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(fleet.state == .paused ? Color.secondary : Color.red).frame(width: 8, height: 8).accessibilityHidden(true)
            LabNoteField(fleet: fleet, device: nil,
                         prompt: "Add a note to the recording (\(fleet.recordedTiles.map(\.label).joined(separator: ", ")))\u{2026}")
            if let line = fleet.storageLine {
                Text(line.text).font(.system(size: 11)).foregroundStyle(line.warning ? Color.primary : Color.secondary).help(line.help).lineLimit(1)
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
    }
}

/// A note stamped at the first key pressed (R26). `device` nil: about the recording ("@2" names a recorded machine).
struct LabNoteField: View {
    @ObservedObject var fleet: LabControlRoomModel
    let device: String?
    let prompt: String
    @State private var draft = ""
    @State private var startedAt: Int?

    var body: some View {
        TextField(prompt, text: $draft)
            .textFieldStyle(.greenroom)
            .onChange(of: draft) { old, new in
                if old.isEmpty, !new.isEmpty { startedAt = fleet.noteStart() }
                if new.isEmpty { startedAt = nil }
            }
            .onSubmit {
                fleet.submitNote(draft, startedAt: startedAt, device: device)
                if fleet.noteBlockReason == nil { draft = "" }
            }
            .unavailable(because: fleet.noteBlockReason)
            .accessibilityLabel("Note")
    }
}
