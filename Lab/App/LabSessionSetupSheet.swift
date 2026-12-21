//
//  LabSessionSetupSheet.swift
//
//  Session setup: name, up to four devices, a task list and the network each device starts on.
//  Create makes the session folder (LabSessionStore) and opens its control room.
//
import SwiftUI

struct LabSessionSetupSheet: View {
    @ObservedObject var model: LabModel
    @ObservedObject var hub: LabDeviceHub
    let done: () -> Void

    @State private var draft = LabSessionDraft()
    @State private var failure: String?

    private var blockReason: String? {
        LabSessionRules.createBlockReason(draft, knownDeviceIDs: Set(hub.paired.map(\.id)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("New session").font(.system(size: 20, weight: .heavy)).tracking(-0.3)

            VStack(alignment: .leading, spacing: 6) {
                label("Name")
                TextField("What is being tested", text: $draft.name).textFieldStyle(.greenroom)
            }

            VStack(alignment: .leading, spacing: 6) {
                label("Devices \u{00B7} up to \(LabDeviceRules.maxDevicesPerSession)")
                if hub.rows.isEmpty {
                    Text("Pair a device first (Devices, Pair a device).").font(.callout).foregroundStyle(.secondary)
                } else {
                    LabListBox {
                        ForEach(Array(hub.rows.enumerated()), id: \.element.id) { index, row in
                            if index > 0 { Divider() }
                            deviceRow(row)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                label("Tasks")
                ForEach(draft.taskLines.indices, id: \.self) { i in
                    HStack(spacing: 6) {
                        TextField("Task \(i + 1)", text: $draft.taskLines[i]).textFieldStyle(.greenroom)
                        if draft.taskLines.count > 1 {
                            Button { draft.taskLines.remove(at: i) } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.plain).foregroundStyle(.secondary).help("Remove this task")
                        }
                    }
                }
                Button("Add a task") { draft.taskLines.append("") }
                    .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(Brand.link)
            }

            if let failure { Text(failure).font(.callout).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel", action: done).keyboardShortcut(.cancelAction)
                Button("Create") { create() }
                    .buttonStyle(.borderedProminent).tint(Brand.buttonFill)
                    .keyboardShortcut(.defaultAction)
                    .unavailable(because: blockReason)
            }
        }
        .padding(24).frame(width: 520)
    }

    private func label(_ text: String) -> some View {
        Text(text.uppercased()).font(.system(size: 10, weight: .semibold, design: .monospaced)).tracking(0.8)
            .foregroundStyle(.secondary)
    }

    private func deviceRow(_ row: LabDeviceRow) -> some View {
        let ticked = draft.deviceIDs.contains(row.id)
        let why = LabDeviceRules.selectBlockReason(id: row.id, selected: draft.deviceIDs)
        return HStack(spacing: 10) {
            Toggle(isOn: Binding(get: { ticked },
                                 set: { _ in draft.deviceIDs = LabDeviceRules.selecting(row.id, in: draft.deviceIDs) })) {
                Text(row.name).font(.system(size: 13, weight: .semibold))
            }
            .toggleStyle(.checkbox)
            .opacity(why == nil ? 1 : 0.45)
            .help(why ?? "")
            LabLinkChip(link: row.link)
            Spacer(minLength: 8)
            if ticked {
                Picker("Starting network", selection: Binding(get: { draft.profile(for: row.id) },
                                                              set: { draft.profiles[row.id] = $0 })) {
                    ForEach(LabNetworkPreset.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden().fixedSize()
                .help(draft.profile(for: row.id).summary)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
    }

    private func create() {
        if let why = model.createSession(draft) { failure = why } else { done() }
    }
}
