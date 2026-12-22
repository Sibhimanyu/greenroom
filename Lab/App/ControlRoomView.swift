//
//  ControlRoomView.swift
//
//  The live control room (docs/specs/lab-ux.md, "Control room"; docs/specs/lab.md R24). The window toolbar carries the take
//  (Record, then REC with a mono clock, Pause, Stop), the task strip (Start Task 1 / Next, with a menu) and Talk to all.
//  The content is the grid (1, 2 or 2 x 2, each tile keeps its screen's aspect: `LabGridRules.place`) or, after ⌘1 to ⌘4 or a
//  click, one tester full size with the live feed in an inspector. Under it the notes bar. Keys come from
//  `LabShortcutRules`; M, D, Space and ⌥Space are handled here because they must not steal typing from the notes field.
//  State and actions are `LabControlRoomModel`; every faded button says why (`.unavailable(because:)`).
//
import SwiftUI

struct ControlRoomView: View {
    @ObservedObject var model: LabControlRoomModel
    let session: LabModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var noteFocused: Bool
    @FocusState private var roomFocused: Bool

    private var context: LabCommandContext { model.commandContext }

    var body: some View {
        VStack(spacing: 0) {
            if let notice = model.notice {
                Text(notice).font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.top, 8)
            }
            grid
            notesBar
        }
        .overlay(alignment: .top) { hintView }
        .focusable().focused($roomFocused).focusEffectDisabled()
        .onKeyPress(phases: [.down, .up]) { press in handle(press) }
        .onExitCommand { _ = model.escape() }
        .toolbar { toolbarContent }
        .inspector(isPresented: Binding(get: { model.focused != nil }, set: { if !$0 { model.focused = nil } })) {
            if let id = model.focused, let tile = model.tiles.first(where: { $0.id == id }) {
                LabLiveFeed(tile: tile, model: model).inspectorColumnWidth(min: 240, ideal: 280, max: 360)
            }
        }
        .confirmationDialog(confirmTitle, isPresented: Binding(get: { model.confirmingControl != nil }, set: { if !$0 { model.confirmingControl = nil } }),
                            titleVisibility: .visible) {
            Button("Take Control") { model.confirmControl() }
            Button("Cancel", role: .cancel) { model.confirmingControl = nil }
        } message: {
            Text("Your mouse and keyboard drive its screen until you press Esc. This question is asked once in a session.")
        }
        .navigationSubtitle(model.session.title)
        .onAppear { model.open(); roomFocused = true }
        .onChange(of: model.noteFocusRequest) { _, _ in noteFocused = true }
        .onChange(of: model.hint) { _, new in
            guard new != nil else { return }
            Task { try? await Task.sleep(nanoseconds: 3_000_000_000); if model.hint == new { model.hint = nil } }
        }
    }

    private var confirmTitle: String {
        let label = model.tiles.first { $0.id == model.confirmingControl }?.label ?? "this tester"
        return "Take control of \(label)\u{2019}s computer?"
    }

    // MARK: Keys that are not menu keys

    private func handle(_ press: KeyPress) -> KeyPress.Result {
        let isDown = press.phase == .down
        let mods = press.modifiers.subtracting([.capsLock, .numericPad, .function])
        if press.key == .space, mods == [.option] {
            if isDown { if let why = LabShortcutRules.reason(.talkAll, context) { model.hint = why } else { model.beginTalk(to: LabEventRules.allTarget) } }
            else { model.endTalk() }
            return .handled
        }
        guard mods.isEmpty else { return .ignored }
        if press.key == .space {
            guard let tile = model.focusedIndex.map({ model.tiles[$0] }) else { return .ignored }
            if isDown { if let why = model.reason(.talkFocused, for: tile) { model.hint = why } else { model.beginTalk(to: tile.id) } }
            else { model.endTalk() }
            return .handled
        }
        guard isDown else { return .ignored }
        switch press.characters.lowercased() {
        case "m": model.perform(.listen); return .handled
        case "d": model.perform(.draw); return .handled
        default: return .ignored
        }
    }

    // MARK: Grid

    private var grid: some View {
        GeometryReader { geo in
            let tiles = shown
            let area = CGSize(width: max(0, geo.size.width - 32), height: max(0, geo.size.height - 24))
            let placements = LabGridRules.place(aspects: tiles.map { $0.screenAspect }, in: area)
            ZStack(alignment: .topLeading) {
                ForEach(Array(tiles.enumerated()), id: \.element.id) { i, tile in
                    if placements.indices.contains(i) {
                        let p = placements[i]
                        LabTileView(tile: tile, model: model, placement: p, focused: model.focused != nil)
                            .offset(x: p.column.minX, y: p.column.minY)
                            .transition(.opacity)
                    }
                }
            }
            .frame(width: area.width, height: area.height, alignment: .topLeading)
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 12)
            .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: model.focused)
        }
    }

    private var shown: [LabTile] {
        if let id = model.focused, let t = model.tiles.first(where: { $0.id == id }) { return [t] }
        return model.tiles
    }

    // MARK: Toolbar

    @ToolbarContentBuilder private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .principal) { takeStatus }
        ToolbarItem(placement: .automatic) { taskStrip }
        ToolbarItem(placement: .automatic) { talkAll }
        ToolbarItem(placement: .automatic) {
            Button("End Session") { session.endSession() }
                .unavailable(because: LabShortcutRules.reason(.endSession, context))
                .help(LabShortcutRules.reason(.endSession, context) ?? "Close this session's control room and open it to watch")
        }
    }

    private var takeStatus: some View {
        HStack(spacing: 10) {
            if model.state == .idle {
                let why = LabShortcutRules.reason(.record, context)
                Button { model.perform(.record) } label: { Label("Record", systemImage: "circle.fill").foregroundStyle(Color.red) }
                    .unavailable(because: why, shortcut: LabCommand.record.keyboardShortcut)
                    .help(why ?? "Start a take on every connected laptop (\u{2318}R)")
                if let n = model.takeName { Text("After \(n)").font(.system(size: 11)).foregroundStyle(.secondary) }
            } else {
                HStack(spacing: 6) {
                    Circle().fill(model.state == .paused ? Color.secondary : Color.red).frame(width: 8, height: 8)
                    Text(model.state == .paused ? "PAUSED" : "REC").font(.system(size: 11, weight: .bold, design: .monospaced)).tracking(0.6)
                    Text(LabConsoleRules.clock(ms: model.clockMs)).font(.system(size: 13, weight: .semibold, design: .monospaced)).monospacedDigit()
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(model.state == .paused ? "Paused" : "Recording")
                .accessibilityValue(LabConsoleRules.clock(ms: model.clockMs))
                Button { model.perform(.pause) } label: { Label(model.state == .paused ? "Resume" : "Pause", systemImage: model.state == .paused ? "play.fill" : "pause.fill") }
                    .unavailable(because: LabShortcutRules.reason(.pause, context), shortcut: LabCommand.pause.keyboardShortcut)
                    .help((model.state == .paused ? "Resume" : "Pause") + " the take (\u{2318}P)")
                Button { model.perform(.stop) } label: { Label("Stop", systemImage: "stop.fill") }
                    .unavailable(because: LabShortcutRules.reason(.stop, context), shortcut: LabCommand.stop.keyboardShortcut)
                    .help("Stop the take (\u{2318}.)")
            }
        }
    }

    private var taskStrip: some View {
        let strip = model.strip
        let hasTasks = strip.menuHasTasks
        let menuWhy = LabTaskStripRules.menuReason(takeRunning: model.state.isRunning, hasTasks: hasTasks)
        return HStack(spacing: 8) {
            Text(strip.label).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail).frame(maxWidth: 250, alignment: .trailing)
            Button(strip.actionTitle) { model.perform(.nextTask) }
                .unavailable(because: strip.actionReason, shortcut: LabCommand.nextTask.keyboardShortcut)
                .help(strip.actionReason ?? "\(strip.actionTitle) (\u{2318}\u{2192})")
            Menu {
                ForEach(Array(model.file.tasks.enumerated()), id: \.element.id) { i, task in
                    Button(LabTaskStripRules.jumpTitle(index: i, task: task, running: model.taskProgress.runningIndex)) { model.startTask(at: i) }
                        .disabled(menuWhy != nil).help(menuWhy ?? "")
                }
                Divider()
                let noneRunning = model.taskProgress.runningIndex == nil ? "No task is running." : nil
                Button("Mark Task Failed") { model.endTask(outcome: .failed) }.disabled((menuWhy ?? noneRunning) != nil).help(menuWhy ?? noneRunning ?? "")
                Button("Mark Task Skipped") { model.endTask(outcome: .skipped) }.disabled((menuWhy ?? noneRunning) != nil).help(menuWhy ?? noneRunning ?? "")
            } label: { Image(systemName: "list.bullet") }
                .menuIndicator(.hidden)
                .unavailable(because: hasTasks ? nil : LabTaskStripRules.noTasksWords)
                .help("Jump to a task, or mark the current one Failed or Skipped")
                .accessibilityLabel("Tasks")
        }
        .accessibilityElement(children: .contain)
    }

    private var talkAll: some View {
        let why = LabShortcutRules.reason(.talkAll, context)
        let on = model.talkTarget == LabEventRules.allTarget
        return Label("Talk to all", systemImage: "mic.fill")
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 10).padding(.vertical, 4)
            .foregroundStyle(on ? Color.white : Color.primary)
            .background(Capsule().fill(on ? Brand.buttonFill : Color.primary.opacity(0.08)))
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in if why == nil { model.beginTalk(to: LabEventRules.allTarget) } }
                .onEnded { _ in model.endTalk() })
            .unavailable(because: why)
            .help(why ?? "Hold to talk to every connected laptop (hold \u{2325}Space)")
            .accessibilityLabel("Talk to all")
            .accessibilityHint("Press and hold to speak to every connected tester")
            .accessibilityAddTraits(.isButton)
    }

    // MARK: Hint

    @ViewBuilder private var hintView: some View {
        if let hint = model.hint {
            Text(hint).font(.system(size: 12.5)).padding(.horizontal, 14).padding(.vertical, 8)
                .greenroomGlass(in: Capsule()).padding(.top, 10).transition(.opacity)
                .accessibilityAddTraits(.updatesFrequently)
        }
    }

    // MARK: Notes

    private var notesBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                if let tag = model.draftTag {
                    Text(tag).font(.system(size: 11, weight: .semibold)).foregroundStyle(Brand.text)
                        .padding(.horizontal, 7).padding(.vertical, 3).background(Capsule().fill(Brand.green.opacity(0.14)))
                        .accessibilityLabel("Tagged to \(tag)")
                }
                TextField(LabNoteTagRules.placeholder(focusedLabel: model.focusedIndex.map { model.tiles[$0].label }), text: $model.draft)
                    .textFieldStyle(.greenroom).focused($noteFocused)
                    .onSubmit { model.submitNote() }
                    .unavailable(because: model.noteBlockReason, shortcut: LabCommand.note.keyboardShortcut)
                    .accessibilityLabel("Note")
                    .accessibilityHint("Stamped on the take clock at the first key you press. Start with @2 to tag tester 2.")
                if let line = model.storageLine {
                    Text(line.text).font(.system(size: 11)).foregroundStyle(line.warning ? Color.primary : Color.secondary).help(line.help).lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }
}

/// The focused tile's live feed, in the inspector: its tasks and times, what the observer noted about it, and where it just clicked.
struct LabLiveFeed: View {
    @ObservedObject var tile: LabTile
    @ObservedObject var model: LabControlRoomModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                section("Tasks") {
                    if model.taskLog.isEmpty { quiet("Nothing yet. Tasks appear here as you start them.") }
                    ForEach(model.taskLog) { t in
                        HStack(spacing: 8) {
                            Image(systemName: icon(t)).foregroundStyle(t.outcome == .failed ? Color.labAmber : Color.secondary).frame(width: 16)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(t.title).font(.system(size: 12.5)).lineLimit(2)
                                Text(LabConsoleRules.clock(ms: t.startMs) + (t.endMs.map { " \u{2013} " + LabConsoleRules.clock(ms: $0) } ?? " \u{2013} now"))
                                    .font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                section("Notes about \(tile.label)") {
                    let notes = model.notes(about: tile)
                    if notes.isEmpty { quiet("Start a note with @\((model.focusedIndex ?? 0) + 1) or press \u{2318}L while this tester is focused.") }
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
            }
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityLabel("Live feed for \(tile.label)")
    }

    private func icon(_ t: LabTaskRecord) -> String {
        switch t.outcome {
        case .some(.failed): return "xmark.circle"
        case .some(.skipped): return "forward.circle"
        case .some(.done): return "checkmark.circle"
        case .none: return "circle.dotted"
        }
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
