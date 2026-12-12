//
//  HomeMicPanel.swift
//
//  The Mic tile's popover: every microphone as a row (System default first, a
//  saved one that is unplugged stays listed), the Mac's-sound switch, and a
//  footer into Settings -> Webcam. Built only from settings that exist
//  (micDeviceUID, recordSystemAudio); what shows is decided by MicPanelRules.
//  Shell: HomeTilePanels.swift.
//
//  No live input meter here: MicLevelMonitor opens the microphone (the orange
//  dot, and a permission prompt on a first run), and Home only ever starts it
//  while a meeting already has the mic open (see HomeView.micMeterLevel). The
//  tile keeps showing that meter while live; the panel does not open the mic.
//
import SwiftUI

struct HomeMicPanel: View {
    @ObservedObject var coordinator: CoordinatorController
    let microphones: [LocalDeviceResolver.Microphone]
    /// The device name when "System default" is chosen.
    let systemName: String?
    let more: () -> Void

    private struct Row: Identifiable {
        var id: String      // the device UID; "" is the system default
        var name: String
        var symbol: String
    }

    private var selection: String { coordinator.micDeviceUID }
    private var savedMissing: Bool {
        MicPanelRules.showsSavedMissing(selection: selection, available: microphones.map(\.id))
    }

    private var rows: [Row] {
        var out = [Row(id: "", name: systemName.map { "System default (\($0))" } ?? "System default",
                       symbol: "gearshape")]
        out += microphones.map { Row(id: $0.id, name: $0.name, symbol: MicrophoneContent.symbol(for: $0)) }
        if savedMissing { out.append(Row(id: selection, name: "Saved microphone (not connected)", symbol: "mic.slash")) }
        return out
    }

    var body: some View {
        HomeTilePanel(
            title: "Microphone",
            summary: "Which microphone everyone hears, and the recording takes.",
            value: MicPanelRules.headerValue(
                name: MicPanelRules.deviceName(picked: microphones.first { $0.id == selection }?.name, system: systemName,
                                               anyMicrophone: !microphones.isEmpty),
                savedMissing: savedMissing),
            art: DockHintVisual.microphone,
            moreTitle: "More sound settings\u{2026}", onMore: more
        ) {
            HomeTileSection(title: "Microphones") {
                HomeTileList(rows: rows, selected: { $0.id == selection }, autofocus: true, pick: pickRow) { row, keyed in
                    HomeTileListRow(symbol: row.symbol, title: row.name, selected: row.id == selection,
                                    keyFocused: keyed) { pickRow(rows.firstIndex { $0.id == row.id } ?? 0) }
                }
                if selection.isEmpty {
                    Text("Follows the input in System Settings \u{2192} Sound.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                } else if savedMissing {
                    Text("Recording uses the system input until it is plugged back in.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }

            // R30.13: meeting-only rows are not there in a Record session; during a take they apply from the next one.
            let recordingSection = MicPanelRules.recordingSection(isRecordMode: coordinator.phase.isRecordMode,
                                                                   takeRunning: coordinator.isRecording)
            if recordingSection.shows { HomeTileSection(title: "Recording") {
                if let caption = recordingSection.caption {
                    Text(caption).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                }
                HomeTileToggleRow(
                    title: "Include the meeting\u{2019}s audio",
                    isOn: Binding(get: { coordinator.includeMeetingAudio }, set: { v in Collapse.animate { coordinator.includeMeetingAudio = v } }),
                    help: "Only a recording made in a meeting has it, and Zoom allows it only for the host with Record to computer files turned on.")
                Text("Adds everyone else\u{2019}s voices from Zoom. Zoom tells the meeting it is being recorded.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                // Spec: recording-voices-and-chat R1.4 (folds away when the meeting's audio is off).
                HomeTileDependents(hidden: !VoiceRules.showsVoiceToggle(includeMeetingAudio: coordinator.includeMeetingAudio)) {
                    HomeTileToggleRow(
                        title: "Save each person\u{2019}s voice separately",
                        isOn: Binding(get: { coordinator.saveEachVoice }, set: { coordinator.saveEachVoice = $0 }),
                        help: "Saved next to the recording, in a folder named after it. Only people who spoke get a file.")
                    Text("One audio file for each person, lined up with the recording.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                HomeTileToggleRow(
                    title: "Save the chat",
                    isOn: Binding(get: { coordinator.saveChatWithRecording }, set: { coordinator.saveChatWithRecording = $0 }),
                    help: "A readable chat file next to the recording.")
                Text("A readable chat file next to the recording, and the chat beside the video in Recordings.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            } }

            #if DEBUG
            if Shelved.macSound {
                HomeTileToggleRow(
                    title: "Record the Mac\u{2019}s sound",
                    isOn: Binding(get: { coordinator.recordSystemAudio }, set: { coordinator.recordSystemAudio = $0 }),
                    help: "\(Shelved.macSoundCaption) Adds what is playing from the screen or app you share (a video, a call) to the recording, mixed with your microphone. Needs something shared under Behind you.")
                HomeTileDependents(hidden: !MicPanelRules.showsNeedsShareHint(
                    recordSystemAudio: coordinator.recordsMacSound,
                    shareIsNothing: coordinator.shareTarget.sharesNothing)) {
                    Text("Share a screen or app to give it sound to record.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            #endif
        }
    }

    private func pickRow(_ index: Int) {
        guard rows.indices.contains(index) else { return }
        coordinator.micDeviceUID = rows[index].id
        coordinator.previewCamerasChanged()
    }
}
