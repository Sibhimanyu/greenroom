//
//  DevicesSettingsTab.swift
//  Greenroom
//
//  Settings -> Devices: the hardware Greenroom uses and how it records.
//  Cameras (cards, the second-camera cut and its aim), the microphone, the
//  four Recording toggles and "Other apps' recordings". Moved here from the
//  Webcam tab unchanged: same controls, same defaults keys.
//
import SwiftUI

struct DevicesSettingsTab: View {
    @EnvironmentObject private var coordinator: CoordinatorController

    var body: some View {
        Form {
            Section("Camera") { CameraSwitchSection() }
            Section("Microphone") { MicrophoneSection() }
            Section("Recording") {
                Toggle("Keep the last 5 minutes clippable", isOn: $coordinator.clipBufferEnabled)
                    .help("The clip shortcuts (Settings \u{2192} Shortcuts) save the last minutes as a clip, recording or not. About 300 MB of memory, nothing on disk until you press.")
                VStack(alignment: .leading, spacing: 2) {
                    Toggle("Include the meeting\u{2019}s audio", isOn: $coordinator.includeMeetingAudio.animatedCollapse())
                    Text("Adds everyone else\u{2019}s voices from Zoom. Zoom tells the meeting it is being recorded.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .help("Only a recording made in a meeting has it, and Zoom allows it only for the host with Record to computer files turned on.")
                // Spec: recording-voices-and-chat R1.4 (folds away when the meeting's audio is off).
                Collapsible(hidden: !VoiceRules.showsVoiceToggle(includeMeetingAudio: coordinator.includeMeetingAudio)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Toggle("Save each person\u{2019}s voice separately", isOn: $coordinator.saveEachVoice)
                        Text("One audio file for each person, lined up with the recording.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .help("Saved next to the recording, in a folder named after it. Only people who spoke get a file.")
                }
                VStack(alignment: .leading, spacing: 2) {
                    Toggle("Save the chat", isOn: $coordinator.saveChatWithRecording)
                    Text("A readable chat file next to the recording, and the chat beside the video in Recordings.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                // Spec: recording-layers R1.2
                VStack(alignment: .leading, spacing: 2) {
                    Toggle("Save layers for editing", isOn: $coordinator.saveLayersForEditing)
                    Text("A screen file, a camera file and the layout, for editing later. About 3 GB more an hour.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .help("Saved next to the recording, in a folder named after it. Read when a recording starts. Only me and Off never put your camera in it.")
                // Spec: studio-recording R19.1. Nothing depends on it, so nothing folds.
                VStack(alignment: .leading, spacing: 2) {
                    Toggle("Send my camera and screen separately", isOn: $coordinator.sendCameraAndScreenSeparately)
                    Text(RecordingPanelRules.separateCaption)
                        .font(.caption).foregroundStyle(.secondary)
                }
                .help("Zoom gets your camera as your video and your screen as a normal screen share. It can change during a meeting. If Zoom does not allow the share, everyone gets the single picture again.")
                ZoomRecordingGroup(store: coordinator.zoomRecordingSettings)
                Toggle("Record automatically with the meeting", isOn: $coordinator.autoRecordOnStart)
                    .help("Off: press Record or \(ShortcutStore.phrase(.toggleRecording)). Files land in Documents/Greenroom.")
                Picker("Countdown before recording", selection: $coordinator.recordingCountdownSeconds) {
                    Text("Off").tag(0)
                    Text("3 seconds").tag(3)
                    Text("5 seconds").tag(5)
                    Text("10 seconds").tag(10)
                }
                .help("A big number counts down on screen before a recording you start begins. Esc or Cancel stops it. A recording that starts by itself with the meeting has no countdown.")
                #if DEBUG
                if Shelved.macSound {
                    Toggle("Record the Mac\u{2019}s sound \(Shelved.macSoundCaption)", isOn: $coordinator.recordSystemAudio)
                        .help("\(Shelved.macSoundCaption) Adds what is playing from the screen or app you share (a video, a call) to the recording, mixed with your microphone. Greenroom\u{2019}s own sound is left out, so the meeting is not doubled. Needs something shared under Behind you.")
                }
                #endif
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}
