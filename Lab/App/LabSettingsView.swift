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
                    help("Hold \u{2325} to do the other one this time.")
                }
                LabeledContent {
                    Text("\u{2303}\u{2325}").font(.system(size: 13, design: .monospaced)).accessibilityLabel("Control and Option")
                } label: {
                    Text("Give the keyboard back")
                    help("Press and release, or click outside the screen.")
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
                    help("Grid previews stop when the window is hidden.")
                }
            }
            Section("Presets") {
                ForEach(presets.presets) { p in
                    LabeledContent {
                        HStack(spacing: 8) {
                            secondary(Button("Edit") { editing = p }).accessibilityLabel("Edit \(p.name)")
                            Button { presets.delete(p.id) } label: { Image(systemName: "trash") }
                                .buttonStyle(.borderless).foregroundStyle(.primary).unavailable(because: presets.deleteBlockReason)
                                .help(presets.deleteBlockReason ?? "Delete \(p.name)").accessibilityLabel("Delete \(p.name)")
                        }
                    } label: {
                        Text(p.name)
                        help(LabPresetRules.summary(p.preset))
                    }
                }
                secondary(Button("New preset\u{2026}") { editing = LabNamedPreset(name: "", preset: LabNamedPreset.standard.preset) })
            }
            Section("Moment tags") {
                ForEach(LabTag.named, id: \.self) { tag in
                    LabeledContent {
                        TextField(tag.defaultName, text: Binding(get: { tags.stored[tag.rawValue] ?? tag.defaultName }, set: { tags.set($0, for: tag) }))
                            .labelsHidden().textFieldStyle(.greenroom).multilineTextAlignment(.leading).frame(width: 240)
                            .accessibilityLabel("Name of tag \(tag.keyLabel)")
                    } label: {
                        // The symbols differ in width: a fixed slot keeps every "Key" on one edge.
                        Label {
                            Text("Key \(tag.keyLabel)")
                        } icon: {
                            Image(systemName: tag.symbol).foregroundStyle(tag.color).frame(width: 16)
                        }
                    }
                }
                LabeledContent {
                    // Never faded: with the default names already in place a press simply changes nothing.
                    secondary(Button("Use the default names") { tags.reset() })
                } label: {
                    help("0 marks a moment with no tag.")
                }
            }
            Section("Recording") {
                Toggle(isOn: $recordCamera) {
                    Text("Record the camera")
                    help("Keeps each tester's camera with the recording.")
                }
            }
        }
        .formStyle(.grouped)
        .tint(Brand.green)
        .frame(width: 680)
        .fixedSize(horizontal: false, vertical: true)
        .sheet(item: $editing) { p in LabPresetEditor(store: presets, preset: p) { editing = nil } }
    }

    /// The line under a row's name. The system's secondary grey is under 4:1 on a light form box.
    private func help(_ text: String) -> some View {
        Text(text).foregroundStyle(Color.primary.opacity(0.65))
    }

    /// Every plain button here: bordered, untinted, so its words are in the text colour (green words fail on light).
    private func secondary(_ button: some View) -> some View {
        button.buttonStyle(.bordered).tint(nil).foregroundStyle(.primary)
    }
}
