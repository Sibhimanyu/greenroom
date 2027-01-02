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
    @State private var deleting: LabNamedPreset?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            section("Control") {
                row("Taking control opens", "Hold \u{2325} to do the other one this time.") {
                    LabSegmented("Taking control opens",
                                 selection: Binding(get: { LabControlOpens(rawValue: opens) ?? .fullScreen }, set: { opens = $0.rawValue }),
                                 options: LabControlOpens.allCases, size: .small, track: LabColor.quietDeep) { Text($0.title) }
                        .fixedSize()
                }
                row("Give the keyboard back", "Press and release, or click outside the screen.") {
                    Text("\u{2303}\u{2325}").font(.system(size: 15, design: .monospaced)).accessibilityLabel("Control and Option")
                }
            }
            section("Picture") {
                row("Preview quality", "Grid previews stop when the window is hidden.") {
                    LabSegmented("Preview quality",
                                 selection: Binding(get: { LabPreviewQuality(rawValue: quality) ?? .auto }, set: { quality = $0.rawValue }),
                                 options: LabPreviewQuality.allCases, size: .small, track: LabColor.quietDeep) { Text($0.title) }
                        .fixedSize()
                }
            }
            section("Presets") {
                ForEach(presets.presets) { p in
                    row(p.name, LabPresetRules.summary(p.preset)) {
                        HStack(spacing: 8) {
                            Button("Edit") { editing = p }.buttonStyle(.labPill(.white, .small)).accessibilityLabel("Edit \(p.name)")
                            Button { deleting = p } label: { Image(systemName: "trash").labIcon(13) }
                                .buttonStyle(.labPill(.plain, .small, round: true)).unavailable(because: presets.deleteBlockReason)
                                .help(presets.deleteBlockReason ?? "Delete \(p.name)").accessibilityLabel("Delete \(p.name)")
                        }
                    }
                }
                Button("New preset\u{2026}") { editing = LabNamedPreset(name: "", preset: LabNamedPreset.standard.preset) }
                    .buttonStyle(.labPill(.white, .small))
            }
            section("Moment tags") {
                ForEach(LabTag.named, id: \.self) { tag in
                    HStack(spacing: 10) {
                        // The symbols differ in width: a fixed slot keeps every "Key" on one edge.
                        Image(systemName: tag.symbol).labIcon(14).foregroundStyle(tag.color).frame(width: 18)
                        Text("Key \(tag.keyLabel)")
                        Spacer(minLength: 12)
                        TextField(tag.defaultName, text: Binding(get: { tags.stored[tag.rawValue] ?? tag.defaultName }, set: { tags.set($0, for: tag) }))
                            .labelsHidden().textFieldStyle(.lab(fill: LabColor.surface, height: 34)).frame(width: 240)
                            .accessibilityLabel("Name of tag \(tag.keyLabel)")
                    }
                }
                HStack {
                    help("0 marks a moment with no tag.")
                    Spacer()
                    // Never faded: with the default names already in place a press simply changes nothing.
                    Button("Use the default names") { tags.reset() }.buttonStyle(.labPill(.white, .small))
                }
            }
            section("Recording") {
                Toggle(isOn: $recordCamera) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Record the camera").font(.lab(.body, .semibold))
                        help("Keeps each tester's camera with the recording.")
                    }
                }
                .toggleStyle(.labSwitch)
            }
        }
        .padding(24)
        .frame(width: 680)
        .fixedSize(horizontal: false, vertical: true)
        .labPopover()
        .sheet(item: $editing) { p in LabPresetEditor(store: presets, preset: p) { editing = nil } }
        .background(Color.clear.sheet(item: $deleting) { p in
            LabPresetDeleteQuestion(name: p.name, cancel: { deleting = nil }) { deleting = nil; presets.delete(p.id) }
        })
    }

    private func section<C: View>(_ title: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).labHeading(.heading).padding(.leading, 4).accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 10) { content() }
                .padding(.horizontal, 16).padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
                .labCard(corner: LabRadius.field)
        }
    }

    private func row<C: View>(_ title: String, _ detail: String, @ViewBuilder control: () -> C) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.lab(.body, .semibold))
                help(detail)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            control()
        }
    }

    /// The line under a row's name.
    private func help(_ text: String) -> some View {
        Text(text).font(.lab(.small)).foregroundStyle(LabColor.muted)
    }
}

/// Asked before a preset goes (M9).
struct LabPresetDeleteQuestion: View {
    let name: String
    let cancel: () -> Void
    let delete: () -> Void

    var body: some View {
        LabAskDialog(title: "Delete \u{201C}\(name)\u{201D}?", message: "The preset is removed from this Mac.", confirm: "Delete preset",
                     destructive: true, cancel: cancel, action: delete)
    }
}
