//
//  LabSettingsView.swift
//
//  Settings (⌘,): what taking control opens, and what a recording keeps.
//
import SwiftUI

struct LabSettingsView: View {
    @AppStorage(LabControlOpens.key) private var opens = LabControlOpens.fullScreen.rawValue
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
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
    }
}
