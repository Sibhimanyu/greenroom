//
//  LabSettingsView.swift
//
//  Settings (⌘,): what taking control opens, the preview quality, the presets, and what a recording keeps.
//
import SwiftUI

struct LabSettingsView: View {
    @AppStorage(LabControlOpens.key) private var opens = LabControlOpens.fullScreen.rawValue
    @AppStorage(LabPreviewQuality.key) private var quality = LabPreviewQuality.auto.rawValue
    @AppStorage(LabRecordingPrefs.recordCamera) private var recordCamera = true
    @ObservedObject private var presets = LabPresetStore.shared
    @ObservedObject private var tags = LabTagNames.shared
    @State private var editing: LabNamedPreset?

    var body: some View {
        Form {
            Section("Control") {
                LabeledContent {
                    GreenroomSegmented("Taking control opens",
                                       selection: Binding(get: { LabControlOpens(rawValue: opens) ?? .fullScreen }, set: { opens = $0.rawValue }),
                                       options: LabControlOpens.allCases) { Text($0.title) }
                        .fixedSize()
                } label: {
                    Text("Taking control opens")
                    Text("Hold \u{2325} to do the other one this time.")
                }
                LabeledContent {
                    Text("\u{2303}\u{2325}").font(.system(size: 13, design: .monospaced))
                } label: {
                    Text("Give the keyboard back")
                    Text("Press and release, or click outside the screen.")
                }
            }
            Section("Picture") {
                LabeledContent {
                    GreenroomSegmented("Preview quality",
                                       selection: Binding(get: { LabPreviewQuality(rawValue: quality) ?? .auto }, set: { quality = $0.rawValue }),
                                       options: LabPreviewQuality.allCases) { Text($0.title) }
                        .fixedSize()
                } label: {
                    Text("Preview quality")
                    Text("Grid previews stop when the window is hidden.")
                }
            }
            Section("Presets") {
                ForEach(presets.presets) { p in
                    LabeledContent {
                        HStack(spacing: 8) {
                            Button("Edit") { editing = p }.controlSize(.small).accessibilityLabel("Edit \(p.name)")
                            Button { presets.delete(p.id) } label: { Image(systemName: "trash") }
                                .buttonStyle(.borderless).unavailable(because: presets.deleteBlockReason)
                                .help(presets.deleteBlockReason ?? "Delete \(p.name)").accessibilityLabel("Delete \(p.name)")
                        }
                    } label: {
                        Text(p.name)
                        Text(LabPresetRules.summary(p.preset))
                    }
                }
                Button { editing = LabNamedPreset(name: "", preset: LabNamedPreset.standard.preset) } label: { Label("New preset", systemImage: "plus") }
            }
            Section {
                ForEach(LabTag.named, id: \.self) { tag in
                    LabeledContent {
                        TextField(tag.defaultName, text: Binding(get: { tags.stored[tag.rawValue] ?? tag.defaultName }, set: { tags.set($0, for: tag) }))
                            .labelsHidden().textFieldStyle(.greenroom).frame(width: 200)
                            .accessibilityLabel("Name of tag \(tag.keyLabel)")
                    } label: {
                        Label {
                            Text("Key \(tag.keyLabel)")
                        } icon: {
                            Image(systemName: tag.symbol).foregroundStyle(tag.color)
                        }
                    }
                }
                LabeledContent {
                    Button("Use the default names") { tags.reset() }.controlSize(.small)
                        .unavailable(because: tags.stored.isEmpty ? "The names are the default ones." : nil)
                } label: {
                    Text("\u{2318}M marks a moment with no tag.").foregroundStyle(.secondary)
                }
            } header: {
                Text("Moment tags")
            }
            Section("Recording") {
                Toggle("Record the camera", isOn: $recordCamera)
            }
        }
        .formStyle(.grouped)
        .tint(Brand.green)
        .frame(width: 680)
        .fixedSize(horizontal: false, vertical: true)
        .sheet(item: $editing) { p in LabPresetEditor(store: presets, preset: p) { editing = nil } }
    }
}
