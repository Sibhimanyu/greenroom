//
//  SceneBoxViews.swift
//  Greenroom
//
//  The inspector's controls of a selected box (docs/specs/studio-recording.md R148.10, R148.11): who it shows, who is in
//  Everyone, hide it, and what a change covers. The same section sits on the take's own page and on the page of a change,
//  so selecting a box always gives the same controls.
//
import SwiftUI

struct SceneBoxSection: View {
    @EnvironmentObject private var vm: EditorViewModel
    @ObservedObject var compose: EditorTakeCompose
    let box: SceneBox
    /// A line above the controls (how long the picked change lasts).
    var note: String? = nil

    var body: some View {
        InspectorSection(title: vm.boxTitle(box)) {
            if let note { Text(note).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            let choices = vm.showChoices(box)
            // Nothing but "As recorded" is no choice.
            if choices.count > 1 {
                ShowPicker(choices: choices, selection: vm.boxShows(box)) { vm.setBoxShows(box, $0) }
            }
            if box == .everyone, !vm.everyoneRows.isEmpty {
                EveryoneList(rows: vm.everyoneRows) { who, shown in vm.setPerson(who, inEveryone: shown) }
            }
            Toggle(SceneBoxWords.hideTitle, isOn: Binding(get: { vm.boxIsHidden(box) }, set: { vm.setBoxHidden(box, $0) }))
                .toggleStyle(.switch)
                .controlSize(.small)
                .help(SceneBoxWords.hideHelp)
            SceneScopePicker(compose: compose)
        }
    }
}

/// "Show: Priya", a menu of who can be in the box now.
struct ShowPicker: View {
    let choices: [SceneShowChoice]
    let selection: String?
    let choose: (String?) -> Void

    var body: some View {
        HStack(spacing: 8) {
            Text(SceneBoxWords.showTitle).font(.system(size: 12)).foregroundStyle(.secondary)
            Picker(SceneBoxWords.showTitle, selection: Binding(get: { selection ?? "" }, set: { choose($0.isEmpty ? nil : $0) })) {
                ForEach(choices) { Text($0.title).tag($0.id) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .controlSize(.small)
            Spacer(minLength: 0)
        }
        .help(SceneBoxWords.showHelp)
    }
}

/// The people of the Everyone box, ticked while they are in it.
struct EveryoneList: View {
    let rows: [SceneEveryoneRow]
    let set: (String, Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(rows) { row in
                Toggle(row.name, isOn: Binding(get: { row.shown }, set: { set(row.who, $0) }))
                    .toggleStyle(.checkbox)
                    .font(.system(size: 13))
                    .disabled(row.locked)
                    .help(row.locked ? SceneBoxWords.lastStays : SceneBoxWords.everyoneHelp)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// What the next change covers: a stretch from the playhead on, or the whole take.
struct SceneScopePicker: View {
    @ObservedObject var compose: EditorTakeCompose

    private var meeting: Bool { compose.plan?.meeting == true }

    var body: some View {
        HStack(spacing: 8) {
            Text("Applies").font(.system(size: 12)).foregroundStyle(.secondary)
            GreenroomSegmented("Applies", selection: $compose.moveScope,
                               options: [CameraMoveScope.fromHere, .wholeTake]) {
                Text($0 == .fromHere ? "From here on" : "Whole take")
            }
            .controlSize(.small)
        }
        .help("From here on: a change starts at the playhead and stays until the next one on the \(LayerBlocks.cameraLaneTitle(meeting: meeting)) lane. Whole take: it holds all through.")
    }
}
