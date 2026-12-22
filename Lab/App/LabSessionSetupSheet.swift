//
//  LabSessionSetupSheet.swift
//
//  New Session (docs/specs/lab-ux.md, "New Session"): a sheet, not a wizard. One scrolling column, four groups, and the
//  primary button pinned at the bottom. Name (prefilled "Session, 22 Dec, 10:30"); Testers (the paired devices as small
//  tiles, up to four, a fifth says why it cannot be picked, each picked one gets a label field, "Tester 1" by default);
//  Tasks (a reorderable list of a title and an optional one-line instruction; drag, or ⌘↑ and ⌘↓ on the focused row;
//  empty is allowed); Options (Record camera, on; Calibrate gaze at the start, off, Experimental).
//  Start Session makes the folder (`LabSessionStore`) and opens the control room. A device that is not connected shows as
//  waiting on its tile; the session can start without it. `LabSessionSetupBody` draws values; `LabSessionSetupSheet` feeds it.
//
import SwiftUI

struct LabTaskRow: Identifiable, Equatable {
    var id = UUID()
    var title = ""
    var instruction = ""
}

struct LabSessionSetupSheet: View {
    @ObservedObject var model: LabModel
    @ObservedObject var hub: LabDeviceHub
    let done: () -> Void
    @State private var failure: String?
    @State private var form = LabSessionForm()

    var body: some View {
        LabSessionSetupBody(form: $form, devices: hub.rows, knownIDs: Set(hub.paired.map(\.id)), failure: failure,
                            cancel: done, start: start)
    }

    private func start() {
        if let why = model.createSession(form.draft) { failure = why } else { done() }
    }
}

/// What the sheet edits. `draft` is what the store is given.
struct LabSessionForm: Equatable {
    var name = LabDeviceViewRules.defaultSessionName(now: Date())
    var picked: [String] = []
    var labels: [String: String] = [:]
    var tasks: [LabTaskRow] = []
    var recordCamera = true
    var calibrateGaze = false

    var draft: LabSessionDraft {
        var d = LabSessionDraft()
        d.name = name
        d.deviceIDs = picked
        d.testerLabels = labels
        d.taskLines = tasks.map(\.title)
        d.taskInstructions = tasks.map(\.instruction)
        d.recordCamera = recordCamera
        d.calibrateGaze = calibrateGaze
        return d
    }
}

struct LabSessionSetupBody: View {
    @Binding var form: LabSessionForm
    let devices: [LabDeviceRow]
    let knownIDs: Set<String>
    var failure: String?
    var cancel: () -> Void = {}
    var start: () -> Void = {}

    @FocusState private var focusedTask: UUID?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var blockReason: String? { LabSessionRules.createBlockReason(form.draft, knownDeviceIDs: knownIDs) }

    var body: some View {
        VStack(spacing: 0) {
            Text("New Session").font(.system(size: 20, weight: .heavy)).tracking(-0.3)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24).padding(.top, 22).padding(.bottom, 10)
                .accessibilityAddTraits(.isHeader)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    nameGroup
                    testersGroup
                    tasksGroup
                    optionsGroup
                }
                .padding(.horizontal, 24).padding(.bottom, 20)
            }
            .scrollContentBackground(.hidden)
            Divider()
            footer
        }
        .frame(width: 580, height: 640)
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: form.picked)
    }

    // MARK: Name

    private var nameGroup: some View {
        group("Name") {
            TextField("What is being tested", text: $form.name).textFieldStyle(.greenroom).accessibilityLabel("Session name")
        }
    }

    // MARK: Testers

    private var testersGroup: some View {
        group("Testers", trailing: "up to \(LabDeviceRules.maxDevicesPerSession)") {
            if devices.isEmpty {
                Text("No devices yet. Pair one first: Devices, then Pair next to a laptop it finds.").font(.callout).foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170, maximum: 260), spacing: 10, alignment: .top)], alignment: .leading, spacing: 10) {
                    ForEach(devices) { row in deviceTile(row) }
                }
                ForEach(Array(form.picked.enumerated()), id: \.element) { index, id in
                    if let row = devices.first(where: { $0.id == id }) {
                        HStack(spacing: 10) {
                            Text(row.name).font(.system(size: 12)).foregroundStyle(.secondary).frame(width: 150, alignment: .trailing).lineLimit(1)
                            TextField(LabDeviceViewRules.defaultTesterLabel(index: index),
                                      text: Binding(get: { form.labels[id] ?? "" }, set: { form.labels[id] = $0 }))
                                .textFieldStyle(.greenroom)
                                .accessibilityLabel("Tester label for \(row.name)")
                        }
                        .transition(.opacity)
                    }
                }
            }
        }
    }

    private func deviceTile(_ row: LabDeviceRow) -> some View {
        let picked = form.picked.contains(row.id)
        let why = LabDeviceViewRules.pickReason(id: row.id, selected: form.picked)
        let chip = LabDeviceViewRules.chip(link: row.link, lastSeen: nil, now: 0)
        return Button { form.picked = LabDeviceRules.selecting(row.id, in: form.picked) } label: {
            HStack(spacing: 9) {
                Image(systemName: "laptopcomputer").font(.system(size: 16)).foregroundStyle(.secondary).frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.name).font(.system(size: 12.5, weight: .semibold)).foregroundStyle(.primary).lineLimit(1)
                    HStack(spacing: 5) {
                        LabStatusDot(kind: LabStatusDot.Kind(chip.dot), size: 6)
                        Text(row.link == .connected ? "Connected" : row.link == .ready ? "Ready" : "Waiting").font(.system(size: 10.5)).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .greenroomTile(role: .choice(selected: picked), radius: 10)
        .unavailable(because: why)
        .accessibilityLabel(row.name)
        .accessibilityValue(picked ? "Picked" : "Not picked")
        .accessibilityHint(why ?? "Adds this laptop to the session")
    }

    // MARK: Tasks

    private var tasksGroup: some View {
        group("Tasks", trailing: form.tasks.isEmpty ? "optional" : nil) {
            if form.tasks.isEmpty {
                Text("Leave it empty for a free session, or add what each tester is asked to do.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(Array(form.tasks.enumerated()), id: \.element.id) { index, row in
                taskRow(index: index, row: row)
            }
            Button { addTask() } label: { Label("Add task", systemImage: "plus") }
                .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(Brand.link)
                .padding(.top, 2)
            // ⌘↑ / ⌘↓ move the focused row; the keys live on these two zero-size buttons.
            HStack {
                Button("Move task up") { moveFocused(-1) }.keyboardShortcut(.upArrow, modifiers: .command)
                Button("Move task down") { moveFocused(1) }.keyboardShortcut(.downArrow, modifiers: .command)
            }
            .frame(width: 0, height: 0).opacity(0).accessibilityHidden(true)
        }
    }

    private func taskRow(index: Int, row: LabTaskRow) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary).frame(width: 18, height: 30)
                .draggable(row.id.uuidString)
                .help("Drag to reorder, or press \u{2318}\u{2191} / \u{2318}\u{2193} with the row selected")
                .accessibilityLabel("Reorder task \(index + 1)")
            VStack(spacing: 5) {
                TextField("Task \(index + 1)", text: binding(row.id, \.title)).textFieldStyle(.greenroom)
                    .focused($focusedTask, equals: row.id)
                    .accessibilityLabel("Task \(index + 1) title")
                TextField("What the tester is asked to do (optional)", text: binding(row.id, \.instruction)).textFieldStyle(.greenroom)
                    .font(.system(size: 12)).focused($focusedTask, equals: row.id)
                    .accessibilityLabel("Task \(index + 1) instruction")
            }
            Button { form.tasks.removeAll { $0.id == row.id } } label: { Image(systemName: "minus.circle") }
                .buttonStyle(.plain).foregroundStyle(.secondary).frame(height: 30).help("Remove this task")
                .accessibilityLabel("Remove task \(index + 1)")
        }
        .dropDestination(for: String.self) { items, _ in
            guard let raw = items.first, let id = UUID(uuidString: raw),
                  let from = form.tasks.firstIndex(where: { $0.id == id }) else { return false }
            form.tasks = LabTaskListRules.moved(form.tasks, from: from, to: index)
            return true
        }
    }

    private func binding(_ id: UUID, _ key: WritableKeyPath<LabTaskRow, String>) -> Binding<String> {
        Binding(get: { form.tasks.first { $0.id == id }?[keyPath: key] ?? "" },
                set: { v in if let i = form.tasks.firstIndex(where: { $0.id == id }) { form.tasks[i][keyPath: key] = v } })
    }

    private func addTask() {
        let row = LabTaskRow()
        form.tasks.append(row)
        DispatchQueue.main.async { focusedTask = row.id }
    }

    private func moveFocused(_ delta: Int) {
        guard let id = focusedTask, let i = form.tasks.firstIndex(where: { $0.id == id }),
              let moved = LabTaskListRules.moved(form.tasks, index: i, by: delta) else { return }
        form.tasks = moved
    }

    // MARK: Options

    private var optionsGroup: some View {
        group("Options") {
            Toggle("Record camera", isOn: $form.recordCamera).toggleStyle(.switch)
            let gazeReason = LabSessionRules.gazeBlockReason(recordCamera: form.recordCamera)
            Toggle(isOn: Binding(get: { form.calibrateGaze && gazeReason == nil }, set: { form.calibrateGaze = $0 })) {
                HStack(spacing: 6) { Text("Calibrate gaze at the start of each take"); ExperimentalTag() }
            }
            .toggleStyle(.switch).disabled(gazeReason != nil).help(gazeReason ?? "Nine dots on each tester's screen as a take starts, so their camera can later become a gaze heatmap.")
            if let gazeReason { Text(gazeReason).font(.system(size: 11)).foregroundStyle(.secondary) }
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 12) {
            if let failure { Text(failure).font(.callout).foregroundStyle(Color.labAmberText).lineLimit(2) }
            else if form.picked.contains(where: { id in devices.first { $0.id == id }?.link != .connected }) {
                Text("A laptop that is not connected waits on its tile. The session can start without it.").font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer()
            Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
            Button("Start Session", action: start)
                .buttonStyle(.borderedProminent).tint(Brand.buttonFill).controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .unavailable(because: blockReason, shortcut: .defaultAction)
        }
        .padding(.horizontal, 24).padding(.vertical, 14)
    }

    private func group<Content: View>(_ title: String, trailing: String? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(title.uppercased()).font(.system(size: 11, weight: .semibold, design: .monospaced)).tracking(0.88).foregroundStyle(Brand.text)
                if let trailing { Text(trailing).font(.system(size: 11)).foregroundStyle(.secondary) }
            }
            .accessibilityAddTraits(.isHeader)
            content()
        }
    }
}
