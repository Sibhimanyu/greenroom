//
//  DevicesSettingsTab.swift
//  Greenroom
//
//  Settings -> Devices: the hardware Greenroom uses and how it records.
//  Camera (one list of cameras with Main / In use / Use, "Add a phone", the facing switch; R42.1), the microphone, the
//  Recording rows (the meeting's audio, each person's voice, the countdown; studio-recording R37 took the rest
//  out) and "Other apps' recordings". Moved here from the
//  Webcam tab unchanged: same controls, same defaults keys.
//
import SwiftUI

struct DevicesSettingsTab: View {
    @EnvironmentObject private var coordinator: CoordinatorController

    var body: some View {
        Form {
            Section("Camera") { DevicesCameraSection() }   // R42.1: the one camera list, and "Add a phone"
            Section("Microphone") { MicrophoneSection() }
            Section("Recording") {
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
