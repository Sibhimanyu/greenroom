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
        let on = coordinator.recordingStartsWithMeeting
        let sections = RecordPanelRules.sections(isLive: isLive)
        let choices = StartingScene.choices(library: coordinator.shotLibrary)
        // R110, R115.2: what the recording really starts on (the saved scene, Share + camera while my screen is on or Scenes are
        // off), so the selected tile, the header and the line never disagree with the preview.
        let start = coordinator.recordingStart
        let current = start.id
        let currentName = start.name
        HomeTilePanel(
            title: RecordLiteRules.tileLabel,
            summary: RecordLiteRules.summary(autoRecord: on, scene: currentName, scenesOn: coordinator.studioOn),   // R41.2, R115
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
                            HomeTileChoice(id: $0.design.id, title: $0.design.name, symbol: $0.symbol ?? "rectangle",
                                           selected: $0.design.id == current)
                        },
                        tileWidth: HomeTileMetrics.scrollingTileWidth, labelLines: 2, autofocus: true, scrolls: true,
                        picture: { tile in
                            guard let choice = choices.first(where: { $0.design.id == tile.id }), choice.symbol == nil else { return nil }
                            return AnyView(SceneSchematic(design: choice.design)
                                .environment(\.recordingCameraShape, coordinator.recordingCameraShape))
                        },
                        pick: { coordinator.startRecordingsHere(choices[$0].design.id) })
                }
            }
            if sections.contains(.switches) {
                VStack(alignment: .leading, spacing: 8) {
                    HomeTileToggleRow(
                        title: "Start recording with the meeting",
                        isOn: Binding(get: { coordinator.autoRecordOnStart }, set: { coordinator.autoRecordOnStart = $0 }),
                        help: "Off: press Record or \(ShortcutStore.phrase(.toggleRecording)). It is off again every time Greenroom opens.")
                    HomeTileToggleRow(
                        title: StudioPageWords.chatTitle,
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

