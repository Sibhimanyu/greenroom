//
//  StudioSettingsTab.swift
//
//  Settings -> Studio: how each meeting's recording STARTS (docs/specs/studio-recording.md, R24): the starting
//  shot, whether the meeting gets the recording's picture too, camera and screen as two pictures, the chat and
//  reactions on the recording with their position, and the moderation of the chat. All of it can still change
//  during the meeting in the Shots panel; the overlay and channel choices are the same saved settings the panel
//  edits, so the two stay in step. What shows is decided by `StudioSettingsRules`; dependants fold away (animated),
//  never grey.
//
import SwiftUI

struct StudioSettingsTab: View {
    @EnvironmentObject private var coordinator: CoordinatorController

    private var style: ChatOverlayStyle { coordinator.overlaySettings.chatStyle }

    var body: some View {
        Form {
            Section("Recording studio") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Starting shot")
                    GreenroomSegmented("Starting shot", selection: $coordinator.startingShot, options: StartingShot.allCases) {
                        Text($0.title).font(.system(size: 12))
                    }
                    .fullWidth()
                    Text(StudioSettingsRules.startingShotCaption).font(.caption).foregroundStyle(.secondary)
                }
                Collapsible(hidden: !StudioSettingsRules.offersSendToMeeting(separateChannels: coordinator.sendCameraAndScreenSeparately)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Toggle(StudioSettingsRules.sendTitle, isOn: $coordinator.sendProgramAtStart)
                        Text(RecordingPanelRules.sendCaption).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Collapsible(hidden: StudioSettingsRules.offersSendToMeeting(separateChannels: coordinator.sendCameraAndScreenSeparately)) {
                    Text(ChannelRules.sendHiddenSentence).font(.caption).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Toggle("Send my camera and screen separately", isOn: $coordinator.sendCameraAndScreenSeparately.animatedCollapse())
                    Text(RecordingPanelRules.separateCaption).font(.caption).foregroundStyle(.secondary)
                }
                .help("Zoom gets your camera as your video and your screen as a normal screen share. It can change during a meeting. If Zoom does not allow the share, everyone gets the single picture again.")
            }

            Section("Chat and reactions on the recording") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Chat")
                    GreenroomSegmented("Chat on the recording",
                                       selection: Binding(get: { style }, set: { coordinator.overlaySettings.chatStyle = $0 }).animatedCollapse(),
                                       options: ChatOverlayStyle.allCases) { Text($0.title).font(.system(size: 12)) }
                        .fullWidth()
                }
                Collapsible(hidden: !StudioSettingsRules.showsChatPosition(style: style)) {
                    Picker("Chat position", selection: $coordinator.overlaySettings.chatCorner) {
                        ForEach(Corner.allCases, id: \.self) { Text(RecordingPanelRules.cornerName($0)).tag($0) }
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Toggle("Reactions on the recording", isOn: Binding(get: { coordinator.overlaySettings.reactionsOn },
                                                                     set: { coordinator.overlaySettings.reactionsChosen = $0 }))
                    Text(RecordingPanelRules.overlayCaption).font(.caption).foregroundStyle(.secondary)
                }
                Collapsible(hidden: !StudioSettingsRules.showsModeration(style: style)) {
                    VStack(alignment: .leading, spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Toggle("Approve before showing", isOn: $coordinator.overlaySettings.approveFirst)
                            Text(RecordingPanelRules.approveCaption).font(.caption).foregroundStyle(.secondary)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Toggle("Filter words", isOn: $coordinator.overlaySettings.filterOn.animatedCollapse())
                            Text(RecordingPanelRules.filterCaption).font(.caption).foregroundStyle(.secondary)
                        }
                        Collapsible(hidden: !StudioSettingsRules.showsWordList(style: style, filterOn: coordinator.overlaySettings.filterOn)) {
                            FilterWordsEditor(words: coordinator.overlaySettings.ownerWords) {
                                coordinator.overlaySettings.ownerWords = $0
                            }
                        }
                    }
                }
            }

            Section("Shot keys") {
                Text(StudioSettingsRules.keysLine).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Section { EmptyView() } footer: {
                Text(StudioSettingsRules.footer)
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}
