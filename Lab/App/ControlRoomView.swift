//
//  ControlRoomView.swift
//
//  The live control room (docs/specs/lab.md R24): across the top Record, Pause, Stop, the take clock, task start and end,
//  and talk-to-everyone; under it a grid of device tiles (`LabTileView`) or one tile full size; at the bottom the notes
//  field, which stamps each note on the take clock. State and actions are `LabControlRoomModel`; every dimmed button
//  says why (`.unavailable(because:)`).
//
import SwiftUI

struct ControlRoomView: View {
    @ObservedObject var model: LabControlRoomModel
    let back: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            topBar
            if let notice = model.notice {
                Text(notice).font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 24).padding(.bottom, 8)
            }
            tiles
            notesBar
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button { back() } label: { Label("Sessions", systemImage: "chevron.left") }
                    .disabled(model.state != .idle)
                    .help(model.state == .idle ? "Back to the session" : "Stop the take first")
            }
        }
        .navigationSubtitle(model.session.title)
        .onAppear { model.open() }
    }

    // MARK: Top bar

    private var topBar: some View {
        let controls = model.controls
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("CONTROL ROOM").font(.system(size: 11, weight: .semibold, design: .monospaced)).tracking(0.88).foregroundStyle(Brand.text)
                Text(model.session.title).font(.system(size: 20, weight: .heavy)).tracking(-0.3).lineLimit(1)
            }
            Spacer(minLength: 12)

            Button { model.record() } label: {
                Label("Record", systemImage: "circle.fill").foregroundStyle(model.state == .idle ? Color.red : Color.secondary)
            }
            .unavailable(because: controls.recordReason)
            .help(model.recordingNote ?? "Start a take on every connected device")
            Button { model.pauseOrResume() } label: {
                Label(controls.pauseWord, systemImage: model.state == .paused ? "play.fill" : "pause.fill")
            }
            .unavailable(because: controls.canPause ? nil : "There is no take to pause. Press Record first.")
            Button { model.stop() } label: { Label("Stop", systemImage: "stop.fill") }
                .unavailable(because: controls.canStop ? nil : "There is no take to stop.")

            Toggle(isOn: $model.autoCalibrateGaze) {
                HStack(spacing: 5) { Text("Calibrate gaze at start"); ExperimentalTag() }
            }
            .toggleStyle(.checkbox).font(.system(size: 12))
            .help("Experimental. Shows nine dots on each device's screen as a take starts, so the tester's webcam can later be turned into a gaze heatmap. Needs a camera and decent light on the face.")
            clock
            taskMenu
            talkAll
        }
        .padding(.horizontal, 24).padding(.vertical, 12)
    }

    private var clock: some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(LabConsoleRules.clock(ms: model.clockMs))
                .font(.system(size: 20, weight: .semibold, design: .monospaced))
                .foregroundStyle(model.state == .recording ? Color.primary : Color.secondary)
            Text(label(for: model.state)).font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(0.6).foregroundStyle(.secondary)
        }
        .frame(minWidth: 84, alignment: .trailing)
        .accessibilityElement(children: .combine)
    }

    private func label(for state: LabTakeState) -> String {
        switch state {
        case .idle: return model.takeName.map { "AFTER \($0.uppercased())" } ?? "READY"
        case .recording: return (model.takeName ?? "TAKE").uppercased()
        case .paused: return "PAUSED"
        case .saving: return "SAVING"
        }
    }

    private var taskMenu: some View {
        Menu {
            if model.file.tasks.isEmpty { Text("This session has no tasks") }
            ForEach(model.file.tasks) { task in
                Button { model.startTask(task) } label: {
                    if model.runningTask?.id == task.id { Label(task.title, systemImage: "checkmark") } else { Text(task.title) }
                }
            }
            if model.runningTask != nil {
                Divider()
                Button("End task") { model.endTask() }
            }
        } label: {
            Label(model.runningTask.map { "Task: \($0.title)" } ?? "Tasks", systemImage: "checklist").lineLimit(1)
        }
        .menuStyle(.borderlessButton).fixedSize()
        .unavailable(because: model.taskBlockReason ?? (model.file.tasks.isEmpty ? "This session has no tasks. Add some when you set it up." : nil))
    }

    private var talkAll: some View {
        let reason: String? = model.readyCount == 0 ? "No device is connected." : nil
        let on = model.talkTarget == LabEventRules.allTarget
        return Label("Talk to all", systemImage: "mic.fill")
            .font(.system(size: 12, weight: .semibold))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .foregroundStyle(on ? Color.white : Color.primary)
            .background(Capsule().fill(on ? Brand.buttonFill : Color.primary.opacity(0.08)))
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in if reason == nil { model.beginTalk(to: LabEventRules.allTarget) } }
                .onEnded { _ in model.endTalk() })
            .opacity(reason == nil ? 1 : 0.45)
            .help(reason ?? "Hold to talk to every connected device")
            .accessibilityLabel("Hold to talk to every connected device")
            .accessibilityAddTraits(.isButton)
    }

    // MARK: Tiles

    @ViewBuilder private var tiles: some View {
        if let id = model.focused, let tile = model.tiles.first(where: { $0.id == id }) {
            LabTileView(tile: tile, model: model, focused: true)
                .padding(.horizontal, 24).padding(.bottom, 12)
        } else {
            let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: LabGeometryRules.columns(count: model.tiles.count))
            ScrollView {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(model.tiles) { LabTileView(tile: $0, model: model, focused: false) }
                }
                .padding(.horizontal, 24).padding(.bottom, 12)
            }
        }
    }

    // MARK: Notes

    private var notesBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !model.takeNotes.isEmpty {
                ForEach(model.takeNotes.suffix(2)) { note in
                    HStack(spacing: 8) {
                        Text(note.offsetLabel).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                        Text(note.text).font(.callout).lineLimit(1)
                    }
                }
            }
            HStack(spacing: 8) {
                TextField("Note, stamped on the take clock\u{2026}", text: $model.draft)
                    .textFieldStyle(.greenroom)
                    .onSubmit { model.submitNote() }
                    .unavailable(because: model.noteBlockReason)
                Button("Add note") { model.submitNote() }
                    .unavailable(because: model.noteBlockReason ?? (model.draft.trimmingCharacters(in: .whitespaces).isEmpty ? "Type the note first." : nil))
                if let line = model.storageLine {
                    Text(line.text).font(.system(size: 11)).foregroundStyle(line.warning ? Color.primary : Color.secondary)
                        .help(line.help).lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 24).padding(.vertical, 12)
    }
}
