//
//  MicrophoneSection.swift
//  Greenroom
//
//  Settings -> Webcam -> Microphone: which microphone the class hears and
//  the recording takes.
//
//  A device menu. "System default" follows whatever macOS has as its
//  input, which is what Greenroom always did; any other selection pins one
//  device, for the built-in meeting client (live, mid-class too) and for
//  the recording (applied at once, mid-meeting too, R116).
//
import SwiftUI

struct MicrophoneSection: View {
    @EnvironmentObject private var coordinator: CoordinatorController
    @State private var microphones: [LocalDeviceResolver.Microphone] = []

    var body: some View {
        MicrophoneContent(
            microphones: microphones,
            selection: coordinator.micDeviceUID,
            systemDefaultUID: MicrophoneTap.systemDefaultUID,
            extras: coordinator.extraMicUIDs,
            setExtra: { uid, on in
                coordinator.extraMicUIDs = ExtraMicRules.toggled(coordinator.extraMicUIDs, uid: uid, on: on)
            },
            choose: { uid in
                // A device made Main leaves the extras; the old Main becomes one (it keeps recording, on its own track).
                coordinator.extraMicUIDs = ExtraMicRules.makingMain(uid, oldMain: coordinator.micDeviceUID,
                                                                    systemDefaultUID: MicrophoneTap.systemDefaultUID,
                                                                    enabled: coordinator.extraMicUIDs)
                coordinator.micDeviceUID = uid
                coordinator.previewCamerasChanged()
            },
            refresh: { microphones = LocalDeviceResolver.availableMicrophones() })
            .onAppear { microphones = LocalDeviceResolver.availableMicrophones() }
    }
}

struct MicrophoneContent: View {
    let microphones: [LocalDeviceResolver.Microphone]
    /// Empty: the system's input.
    let selection: String
    /// The system's input uid, to tell which row is Main while "System default" is chosen.
    var systemDefaultUID: String? = nil
    /// docs/specs/multiple-mics.md: the microphones turned on besides Main.
    var extras: [String] = []
    var setExtra: (String, Bool) -> Void = { _, _ in }
    let choose: (String) -> Void
    let refresh: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            mainRow
            if microphones.count > 1 { alsoRecord }
        }
    }

    /// The other inputs, each one a switch. Quiet: a caption and plain switches, no card.
    private var alsoRecord: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Also record on their own tracks")
                .font(.caption).foregroundStyle(.secondary)
            ForEach(microphones.filter { !ExtraMicRules.isMain($0.id, main: selection, systemDefaultUID: systemDefaultUID) }) { mic in
                Toggle(isOn: Binding(get: { ExtraMicRules.isOn(mic.id, enabled: extras) },
                                     set: { setExtra(mic.id, $0) })) {
                    Label(mic.name, systemImage: Self.symbol(for: mic))
                }
                .toggleStyle(.switch)
                .controlSize(.small)
            }
            Text("The Main microphone goes into the recording and the meeting. The others are saved as separate tracks, and in the editor you can switch which one is Main. Takes pick up changes when they start.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var mainRow: some View {
        HStack(spacing: 8) {
            Picker(microphones.count > 1 ? "Main" : "Input", selection: Binding(get: { selection }, set: choose)) {
                Label("System default", systemImage: "gearshape").tag("")
                ForEach(microphones) { mic in
                    Label(mic.name, systemImage: Self.symbol(for: mic)).tag(mic.id)
                }
                // A disconnected saved device remains selected. The recording
                // continues to use the system input until it is reconnected.
                if !selection.isEmpty, !microphones.contains(where: { $0.id == selection }) {
                    Label("Saved microphone (not connected)", systemImage: "mic.slash").tag(selection)
                }
            }
            .pickerStyle(.menu)
            .frame(maxWidth: .infinity)
            .help(selection.isEmpty
                  ? "Follows the input in System Settings → Sound."
                  : "Used by the meeting and by recordings, straight away, mid-meeting too. If disconnected, recording uses the system input until it returns.")
            Button(action: refresh) { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless)
                .help("Look for microphones again")
                .accessibilityLabel("Refresh the microphone list")
        }
    }

    static func symbol(for mic: LocalDeviceResolver.Microphone) -> String {
        let name = mic.name.lowercased()
        if mic.isBuiltIn { return "laptopcomputer" }
        if name.contains("airpods") { return "airpods" }
        if name.contains("iphone") { return "iphone" }
        if name.contains("headphone") || name.contains("headset") || name.contains("buds") { return "headphones" }
        return "mic"
    }
}
