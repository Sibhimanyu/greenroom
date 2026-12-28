//
//  LabPrepareSheet.swift
//
//  Prepare for test (preset, what it will do, each machine's progress), the grid's Type text sheet and the preset editor
//  Settings uses.
//
import SwiftUI

struct LabPrepareSheet: View {
    @ObservedObject var actions: LabActions
    @ObservedObject var fleet: LabControlRoomModel
    let ids: [String]
    let done: () -> Void
    @ObservedObject private var store = LabPresetStore.shared
    @AppStorage(LabPresetStore.lastKey) private var chosen = LabNamedPreset.standard.id

    private var preset: LabNamedPreset { store.preset(chosen) ?? store.presets[0] }
    private var names: [String] { ids.map(actions.name) }
    private var started: Bool { ids.contains { actions.runs[$0] != nil } }
    private var running: Bool { ids.contains(where: actions.isPreparing) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(ids.count == 1 ? "Prepare \(names[0]) for test" : "Prepare \(ids.count) machines for test")
                    .labHeading(.sheet).accessibilityAddTraits(.isHeader)
                if ids.count > 1 { Text(LabConfirmRules.list(names)).foregroundStyle(LabColor.muted) }
                let recorded = fleet.recordedTiles.filter { ids.contains($0.id) }.map(\.label)
                if !recorded.isEmpty {
                    Label("\(LabConfirmRules.list(recorded)) \(recorded.count == 1 ? "is" : "are") being recorded. Preparing changes what is on screen.",
                          systemImage: "exclamationmark.triangle")
                        .font(.lab(.small)).foregroundStyle(LabColor.amber)
                }
            }
            HStack(alignment: .top, spacing: 20) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text("Preset").accessibilityHidden(true)
                        LabPickButton(title: "Preset", selection: $chosen, options: store.presets.map { ($0.id, $0.name) })
                    }
                    .disabled(running)
                    let machines = ids.map(actions.platform)
                    ForEach(LabPresetRules.checklist(preset.preset).filter { LabPlatformCopy.showsPresetLine($0.id, for: machines) }) { line in
                        HStack(spacing: 8) {
                            Image(systemName: line.on ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(line.on ? LabColor.act : LabColor.controlLine)
                            Text(line.title).foregroundStyle(line.on ? LabColor.ink : LabColor.muted)
                            Spacer(minLength: 6)
                            Text(line.on ? line.detail : line.offWord).foregroundStyle(LabColor.muted).lineLimit(1).truncationMode(.middle)
                        }
                        .font(.lab(.small))
                        .accessibilityElement(children: .combine)
                        .accessibilityValue(line.on ? "included" : line.offWord)
                    }
                }
                .frame(width: 290)
                ScrollView {
                    VStack(spacing: 8) { ForEach(ids, id: \.self) { row($0) } }
                }
                .frame(width: 340, height: 320)
            }
            HStack {
                SettingsLink { Text("Edit presets\u{2026}") }.buttonStyle(.plain).labLink(.small)
                Spacer()
                Button(started && !running ? "Done" : "Close", action: done).buttonStyle(.labPill()).keyboardShortcut(.cancelAction)
                    .help(running ? "The run carries on." : "")
                Button(running ? "Preparing\u{2026}" : "Run on \(ids.count == 1 ? names[0] : "\(ids.count) machines")") {
                    actions.prepare(ids, preset: preset.preset)
                }
                .buttonStyle(.labPill(.main)).keyboardShortcut(.defaultAction)
                .unavailable(because: running ? "A run is going on." : actions.blockReason(.prepare(preset.preset), on: ids))
            }
        }
        .padding(28).frame(width: 706)
        .labPopover()
    }

    private func row(_ id: String) -> some View {
        let run = actions.runs[id]
        let why = fleet.tile(id) == nil ? nil : actions.blockReason(.prepare(preset.preset), on: [id])
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(actions.name(id)).font(.lab(.small, .semibold)).lineLimit(1)
                Spacer()
                if let run {
                    if run.done {
                        Text(run.ok ? "Ready for test" : "Not ready").font(.lab(.caption, .semibold))
                            .foregroundStyle(run.ok ? LabColor.liveText : LabColor.amber)
                    } else { ProgressView().controlSize(.small).scaleEffect(0.7) }
                }
            }
            ProgressView(value: run?.fraction ?? 0).accessibilityLabel("\(actions.name(id)) progress")
            Text(run?.line ?? why ?? "Waiting to run").font(.lab(.caption)).foregroundStyle(LabColor.muted)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(Array((run?.warnings ?? []).enumerated()), id: \.offset) { _, warning in
                Label(warning, systemImage: "exclamationmark.triangle").font(.lab(.caption)).foregroundStyle(LabColor.amber)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .labCard(corner: LabRadius.note)
        .accessibilityElement(children: .contain)
    }
}

/// Type text from a card: one box, and a button that says why it is dimmed.
struct LabCardTypeSheet: View {
    let machine: String
    let commit: (String) -> Void
    let done: () -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        LabDialog(title: "Type text on \(machine)", message: "Typed into whatever has the cursor there. Control is taken for the moment and given back.") {
            TextEditor(text: $text).font(.system(size: 13, design: .monospaced)).focused($focused)
                .scrollContentBackground(.hidden)
                .frame(height: 90).padding(10)
                .labCard(corner: LabRadius.note)
                .accessibilityLabel("Text to type")
        } buttons: {
            Spacer()
            Button("Cancel", action: done).buttonStyle(.labPill()).keyboardShortcut(.cancelAction)
            Button("Type", action: send).buttonStyle(.labPill(.main))
                .keyboardShortcut(.defaultAction).unavailable(because: LabSendRules.typeBlockReason(text))
        }
        .onAppear { focused = true }
    }

    private func send() {
        guard LabSendRules.typeBlockReason(text) == nil else { return }
        commit(text)
        done()
    }
}

struct LabPresetEditor: View {
    @ObservedObject var store: LabPresetStore
    let done: () -> Void
    @State private var draft: LabNamedPreset
    @State private var url: String
    @State private var failure: String?

    init(store: LabPresetStore, preset: LabNamedPreset, done: @escaping () -> Void) {
        self.store = store; self.done = done
        _draft = State(initialValue: preset)
        _url = State(initialValue: preset.preset.openURL ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(store.preset(draft.id) == nil ? "New preset" : "Edit preset").labHeading(.sheet).accessibilityAddTraits(.isHeader)
            TextField("Name", text: $draft.name).textFieldStyle(.lab).accessibilityLabel("Preset name")
            Toggle("Quit all apps (apps with unsaved work are skipped)", isOn: $draft.preset.quitApps)
            level("Set volume", $draft.preset.volume, start: 0.5)
            level("Set brightness", $draft.preset.brightness, start: 0.8)
            HStack {
                Text("Bluetooth")
                Spacer()
                LabSegmented("Bluetooth", selection: $draft.preset.bluetooth, options: [Bool?.none, false, true], size: .small) {
                    Text(LabPresetRules.bluetoothWord($0).capitalized)
                }
                .fixedSize()
            }
            Toggle("Do Not Disturb on", isOn: $draft.preset.dnd)
            Toggle("Hide desktop icons", isOn: $draft.preset.hideDesktopIcons)
            Toggle("Keep awake", isOn: $draft.preset.keepAwake)
            Toggle("Move Downloads into a dated folder", isOn: $draft.preset.emptyDownloads)
            HStack {
                Text("Open app").accessibilityHidden(true)
                Spacer()
                LabPickButton(title: "Open app", selection: $draft.preset.openApp,
                              options: [(String?.none, "None")] + LabKnownApps.all.map { (String?.some($0.bundleID), $0.name) })
            }
            TextField("Open address, like example.com (optional)", text: $url).textFieldStyle(.lab).accessibilityLabel("Address to open")
            if let failure { Text(failure).font(.lab(.small)).foregroundStyle(LabColor.amber) }
            HStack {
                Spacer()
                Button("Cancel", action: done).buttonStyle(.labPill()).keyboardShortcut(.cancelAction)
                Button("Save", action: save).buttonStyle(.labPill(.main)).keyboardShortcut(.defaultAction)
            }
        }
        .toggleStyle(.labCheck)
        .padding(28).frame(width: 460)
        .labPopover()
    }

    private func level(_ title: String, _ value: Binding<Double?>, start: Double) -> some View {
        HStack {
            Toggle(title, isOn: Binding(get: { value.wrappedValue != nil }, set: { value.wrappedValue = $0 ? start : nil }))
            Spacer()
            if let v = value.wrappedValue {
                Slider(value: Binding(get: { v }, set: { value.wrappedValue = $0 }), in: 0...1).frame(width: 140).accessibilityLabel(title)
                Text(LabLevelRules.percent(v)).font(.lab(.caption)).monospacedDigit().frame(width: 42, alignment: .trailing)
            }
        }
    }

    private func save() {
        var next = draft
        next.preset.openURL = url.isEmpty ? nil : url
        if let why = store.save(next) { failure = why } else { done() }
    }
}
