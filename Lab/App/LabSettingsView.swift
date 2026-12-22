//
//  LabSettingsView.swift
//
//  Settings (⌘,): what taking control opens, the preview quality, the presets, and what a recording keeps.
//
import SwiftUI

/// The preview quality choice, kept in UserDefaults.
enum LabPreviewQuality: String, CaseIterable {
    case auto, sharp, smooth
    static let key = "labDefaultQuality"
    var title: String { rawValue.capitalized }
}

struct LabSettingsView: View {
    @AppStorage(LabControlOpens.key) private var opens = LabControlOpens.fullScreen.rawValue
    @AppStorage(LabPreviewQuality.key) private var quality = LabPreviewQuality.auto.rawValue
    @AppStorage(LabRecordingPrefs.recordCamera) private var recordCamera = true
    @AppStorage(LabRecordingPrefs.calibrateGaze) private var calibrateGaze = false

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
                LabeledContent {
                    Button("Add preset\u{2026}") {}.buttonStyle(.plain).foregroundStyle(.primary).unavailable(because: "Comes with Prepare for test")
                } label: {
                    Text("No presets yet")
                }
            }
            Section("Recording") {
                Toggle("Record the camera", isOn: $recordCamera)
                let gazeWhy = LabSessionRules.gazeBlockReason(recordCamera: recordCamera)
                Toggle(isOn: Binding(get: { calibrateGaze && recordCamera }, set: { calibrateGaze = $0 })) {
                    HStack(spacing: 6) { Text("Calibrate gaze when a recording starts"); ExperimentalTag() }
                }
                .disabled(gazeWhy != nil).help(gazeWhy ?? "")
            }
        }
        .formStyle(.grouped)
        .tint(Brand.green)
        .frame(width: 680)
        .fixedSize(horizontal: false, vertical: true)
    }
}
