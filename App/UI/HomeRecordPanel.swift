//
//  HomeRecordPanel.swift
//
//  The Recording tile's pop-out in Meeting mode (R24.7; Record mode has the merged tile, R58), the LITE version of Settings > Studio: the starting shot (tiles), two
//  switches (start with the meeting, chat and reactions on the recording), where recordings are saved, and a
//  link to the rest. The same saved settings as Settings > Studio and the
//  Studio panel (startingSceneID, autoRecordOnStart, overlaySettings). The clip buffer lives in
//  Settings > Devices > Recording. The tile is disabled while live, so this is only ever opened when it is not.
//  Sections by RecordPanelRules; words by RecordLiteRules. Shell: HomeTilePanels.swift.
//
import AppKit
import SwiftUI

struct HomeRecordPanel: View {
    @ObservedObject var coordinator: CoordinatorController
    let isLive: Bool
    let more: () -> Void

    var body: some View {
        let on = coordinator.autoRecordOnStart
        let sections = RecordPanelRules.sections(isLive: isLive)
        let choices = StartingScene.quickChoices
        // R110: what the recording really starts on (the saved scene, or Share + camera while my screen is on), so the
        // selected tile and the line never disagree with the preview. A custom scene selects none of the four tiles.
        let current = coordinator.recordingStartsOn
        let currentName = StartingScene.name(current, library: coordinator.shotLibrary)
        HomeTilePanel(
            title: RecordLiteRules.tileLabel,
            summary: !coordinator.studioOn ? StudioSwitchRules.offCaption   // R41.2
                : RecordLiteRules.summary(autoRecord: on, scene: currentName),
            value: RecordLiteRules.headerValue(scene: currentName),
            art: DockHintVisual.record(withMeeting: on),
            moreTitle: "More recording settings\u{2026}", onMore: more
        ) {
            if sections.isEmpty {
                Text("Recording choices wait until the meeting ends.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            if sections.contains(.shot), coordinator.studioOn {
                HomeTileSection(title: "Starting scene") {
                    HomeTileChoiceRow(
                        choices: choices.map {
                            HomeTileChoice(id: $0.shot.rawValue, title: $0.shot.title, symbol: $0.shot.symbol, selected: $0.id == current)
                        },
                        tileWidth: HomeTileMetrics.tileWidth(count: choices.count), labelLines: 2, autofocus: true,
                        pick: { coordinator.startRecordingsHere(choices[$0].id) })
                }
            }
            if sections.contains(.switches) {
                VStack(alignment: .leading, spacing: 8) {
                    HomeTileToggleRow(
                        title: "Start recording with the meeting",
                        isOn: Binding(get: { coordinator.autoRecordOnStart }, set: { coordinator.autoRecordOnStart = $0 }),
                        help: "Off: press Record or \(ShortcutStore.phrase(.toggleRecording)). It is off again every time Greenroom opens.")
                    HomeTileToggleRow(
                        title: "Chat on the recording",
                        isOn: Binding(get: { RecordLiteRules.chatOn(coordinator.overlaySettings) },
                                      set: { coordinator.overlaySettings = RecordLiteRules.settingChat($0, from: coordinator.overlaySettings) }),
                        help: StudioPageWords.chatDetail + " " + RecordingPanelRules.overlayCaption)
                    HomeTileToggleRow(
                        title: "Reactions on the recording",
                        isOn: Binding(get: { coordinator.overlaySettings.reactionsOn },
                                      set: { coordinator.overlaySettings = RecordLiteRules.settingReactions($0, from: coordinator.overlaySettings) }),
                        help: "Hearts, claps and the like float up the side of the recording, with or without the chat.")
                }
            }
            if sections.contains(.switches) {
                HomeCameraShapeSection(shape: coordinator.recordingCameraShape) { coordinator.recordingCameraShape = $0 }
            }
            if sections.contains(.folder) {
                HomeSavedInSection(show: showFolder)
            }
        }
    }

    private func showFolder() {
        let url = SessionFolders.recordingsDirectory
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }
}

