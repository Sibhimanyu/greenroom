//
//  HomeRecordPanel.swift
//
//  The Recording tile's pop-out (R24.7), the LITE version of Settings > Studio: the starting shot (tiles), two
//  switches (start with the meeting, chat and reactions on the recording), where recordings are saved, and a
//  link to the rest. The same saved settings as Settings > Studio and the
//  Studio panel (startingShot, autoRecordOnStart, overlaySettings). The clip buffer lives in
//  Settings > Devices > Recording. The tile is disabled while live, so this is only ever opened when it is not.
//  Sections by RecordPanelRules; words by RecordLiteRules. Shell: HomeTilePanels.swift.
//
import AppKit
import SwiftUI

struct HomeRecordPanel: View {
    @ObservedObject var coordinator: CoordinatorController
    let isLive: Bool
    /// R36.3: Record mode: the starting shots that fit a take with nobody else, no meeting switches.
    var recordMode = false
    let more: () -> Void

    var body: some View {
        let on = coordinator.autoRecordOnStart
        let sections = RecordPanelRules.sections(isLive: isLive, recordMode: recordMode)
        let shots = recordMode ? RecordModeRules.startingShots : StartingShot.allCases
        let current = RecordModeRules.startingShot(coordinator.startingShot, recordMode: recordMode)
        HomeTilePanel(
            title: RecordLiteRules.tileLabel,
            summary: !coordinator.studioOn ? StudioSwitchRules.offCaption   // R41.2
                : recordMode ? RecordModeRules.startingShotCaption : RecordLiteRules.summary(autoRecord: on, shot: coordinator.startingShot),
            value: RecordLiteRules.headerValue(shot: current),
            art: DockHintVisual.record(withMeeting: on),
            moreTitle: "More scene settings\u{2026}", onMore: more
        ) {
            if sections.isEmpty {
                Text("Recording choices wait until the meeting ends.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            if sections.contains(.shot), coordinator.studioOn {
                HomeTileSection(title: "Starting scene") {
                    HomeTileChoiceRow(
                        choices: shots.map {
                            HomeTileChoice(id: $0.rawValue, title: $0.title, symbol: $0.symbol, selected: $0 == current)
                        },
                        tileWidth: HomeTileMetrics.tileWidth(count: shots.count), labelLines: 2, autofocus: true,
                        pick: { coordinator.startingShot = shots[$0] })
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
                        help: "Hearts, claps and the like show as small rows on the recording, with or without the chat.")
                }
            }
            // R18.10: the camera's look lives in Settings > Studio; one compact link, only with share on.
            if RecordLiteRules.showsCameraLookLink(sharing: SharePopoutRules.isSharing(coordinator.shareTarget)) {
                Button(action: more) {
                    HStack(spacing: 8) {
                        Image(systemName: "person.crop.rectangle").font(.system(size: 13)).foregroundStyle(.secondary)
                        Text(StudioSettingsRules.cameraLookTitle).font(.system(size: 12))
                        Spacer(minLength: 8)
                        Text(coordinator.webcamShape.label).font(.system(size: 11)).foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Shape, background and mirror, in Settings > Scenes")
            }
            if sections.contains(.folder) {
                HomeTileSection(title: "Saved in") {
                    HStack(spacing: 8) {
                        Image(systemName: "folder").font(.system(size: 13)).foregroundStyle(.secondary)
                        Text("Documents/Greenroom").font(.system(size: 12)).lineLimit(1)
                        Spacer(minLength: 8)
                        Button("Show in Finder", action: showFolder)
                            .buttonStyle(.plain)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(Brand.link)
                            .help("Open the recordings folder")
                    }
                }
            }
        }
    }

    private func showFolder() {
        let url = SessionFolders.recordingsDirectory
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }
}
