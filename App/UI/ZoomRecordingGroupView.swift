//
//  ZoomRecordingGroupView.swift
//  Greenroom
//
//  The "Zoom recording" group in Settings, Devices, Recording (spec
//  docs/specs/zoom-recording-settings.md): Record to computer files and Play
//  voice prompt for, the two Zoom account settings. Drawn from a
//  ZoomRecordingSettingsModel and plain callbacks, so it renders off screen
//  without the coordinator.
//
import SwiftUI

struct ZoomRecordingGroupView: View {
    typealias Rules = ZoomRecordingSettingsRules

    let model: ZoomRecordingSettingsModel
    let ownApps: Bool
    var onChange: (Rules.Change) -> Void
    var onTryAgain: () -> Void
    var onPermission: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Rules.groupTitle).font(.subheadline.weight(.semibold))
                    Text(Rules.groupCaption).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                if model.showsSpinner {
                    ProgressView().controlSize(.small)
                        .accessibilityLabel(model.state == .loading ? "Loading" : "Saving")
                }
            }
            if model.showsControls {
                VStack(alignment: .leading, spacing: 2) {
                    Toggle(Rules.localTitle, isOn: Binding(
                        get: { model.shownLocalRecording },
                        set: { onChange(.localRecording($0)) }))
                        .disabled(!model.localEnabled)
                    Text(Rules.localCaption).font(.caption).foregroundStyle(.secondary)
                }
                Picker(Rules.voiceTitle, selection: Binding(
                    get: { model.shownVoicePrompt },
                    set: { onChange(.voicePrompt($0)) })) {
                    ForEach(Rules.VoicePrompt.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .disabled(!model.voiceEnabled)
            }
            if let message = model.message {
                Text(message).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if model.offersTryAgain {
                Button("Try again", action: onTryAgain).controlSize(.small)
            }
            if model.state == .missingPermission || model.state == .notConnected {
                Button(model.state == .notConnected ? Rules.permissionButton(ownApps: false) : Rules.permissionButton(ownApps: ownApps),
                       action: onPermission).controlSize(.small)
            }
        }
        .padding(.top, 4)
    }
}

/// The group wired to the coordinator.
struct ZoomRecordingGroup: View {
    @EnvironmentObject private var coordinator: CoordinatorController
    @ObservedObject var store: ZoomRecordingSettingsStore

    var body: some View {
        ZoomRecordingGroupView(
            model: store.model, ownApps: store.ownApps,
            onChange: { change in Task { await store.set(change) } },
            onTryAgain: { Task { await store.load() } },
            onPermission: {
                if store.model.state == .missingPermission && store.ownApps {
                    coordinator.openZoomSetupGuide(at: .s2sScopes)
                } else {
                    coordinator.openZoomSettings()
                }
            })
            .task { await store.load() }
    }
}
