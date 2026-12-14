//
//  CameraPictureSettings.swift
//  Greenroom
//
//  Settings > Devices > Camera, under the cameras list (docs/specs/studio-recording.md, R49.3): your camera is ONE picture
//  and this builds it. The mode (One camera, Two cameras, Auto-switch), the pickers, how two sit together, Auto's own
//  controls, then Background (None / Blur / Image) and Mirror. What Zoom gets and what every scene's "My camera"
//  box shows. Drawn from plain values and closures so the off-screen render compiles it as it is; the adapter is
//  `DevicesCameraSection`. Pure rules: CameraModeRules, CameraPictureRules.
//

import SwiftUI

struct CameraPictureContent<Auto: View>: View {
    var modes: [CameraMode]
    var mode: CameraMode
    var arrangement: CameraArrangement?
    var first: CameraModeRules.Picker
    var second: CameraModeRules.Picker
    /// R49.1: why Two is drawn as one camera (the second one is not available); nil when nothing to say.
    var fallback: String?
    var setMode: (CameraMode) -> Void = { _ in }
    var pickFirst: (String) -> Void = { _ in }
    var pickSecond: (String) -> Void = { _ in }
    var setArrangement: (CameraArrangement) -> Void = { _ in }
    /// R59.3: "Follow me" for the first and second camera (ids come from the pickers).
    var followFirst = false
    var followSecond = false
    var setFollowFirst: (Bool) -> Void = { _ in }
    var setFollowSecond: (Bool) -> Void = { _ in }
    var look: CameraLookModel
    /// R67.4: quiet lines under the look while a camera's green screen is found (`GreenScreenRules.noteLines`).
    var greenScreenNotes: [String] = []
    @ViewBuilder var auto: () -> Auto

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Camera picture").font(.callout.weight(.semibold))
            if CameraModeRules.showsModeRow(available: modes) {
                GreenroomSegmented("Camera picture", selection: Binding(get: { mode }, set: { setMode($0) }), options: modes) { m in
                    Label(m.title, systemImage: m.symbol)
                }
            }
            Text(CameraPictureRules.caption(mode: mode, arrangement: arrangement, session: .meeting))
                .font(.caption).foregroundStyle(.secondary)
            if let fallback, mode == .two {
                Text(fallback).font(.caption).foregroundStyle(Brand.netText).fixedSize(horizontal: false, vertical: true)
            }
            if mode != .one {
                VStack(alignment: .leading, spacing: 6) {
                    CameraPickerRow(label: CameraModeRules.pickerLabels.first, picker: first, pick: pickFirst)
                    FollowMeRow(isOn: followFirst, disabled: first.selectedID.isEmpty, set: setFollowFirst)
                    CameraPickerRow(label: CameraModeRules.pickerLabels.second, picker: second, pick: pickSecond)
                    FollowMeRow(isOn: followSecond, disabled: second.selectedID.isEmpty, set: setFollowSecond)
                }
            } else {
                FollowMeRow(isOn: followFirst, disabled: first.selectedID.isEmpty, set: setFollowFirst)
            }
            if mode == .two {
                GreenroomSegmented("Arrangement", selection: Binding(get: { arrangement ?? .sideBySide }, set: { setArrangement($0) }),
                                   options: CameraArrangement.allCases) { a in
                    Label(a.title, systemImage: a.symbol)
                }
            }
            if mode == .auto { auto() }
            Divider().padding(.vertical, 2)
            Text("Background").font(.callout.weight(.semibold))
            CameraBackgroundControl(mode: look.background.animatedCollapse(), image: look.backgroundImage, choose: look.chooseImage)
            Toggle(CameraLookRules.mirrorTitle, isOn: look.mirror).help(CameraLookRules.mirrorHelp)
            ForEach(greenScreenNotes, id: \.self) { note in
                Text(note).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// R59.3: the "Follow me" switch under a camera picker.
struct FollowMeRow: View {
    var isOn: Bool
    var disabled = false
    var set: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Toggle("Follow me", isOn: Binding(get: { isOn }, set: { set($0) })).disabled(disabled)
            Text("Keeps you in frame as you move. Best with a wide camera.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.leading, 52)
    }
}
