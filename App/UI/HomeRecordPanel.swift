//
//  HomeRecordPanel.swift
//
//  The Recording tile's pop-out (R24.7), the LITE version of Settings > Studio: the starting shot (tiles), three
//  switches (start with the meeting, chat and reactions on the recording, the recording's picture to the meeting
//  too), where recordings are saved, and a link to the rest. The same saved settings as Settings > Studio and the
//  Shots panel (startingShot, sendProgramAtStart, autoRecordOnStart, overlaySettings). The clip buffer lives in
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
        HomeTilePanel(
            title: "Record",
            summary: RecordLiteRules.summary(autoRecord: on, shot: coordinator.startingShot),
            value: RecordLiteRules.headerValue(shot: coordinator.startingShot),
            art: DockHintVisual.record(withMeeting: on),
            moreTitle: "More studio settings\u{2026}", onMore: more
        ) {
            if sections.isEmpty {
                Text("Recording choices wait until the meeting ends.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            if sections.contains(.shot) {
                HomeTileSection(title: "Starting shot") {
                    HomeTileChoiceRow(
                        choices: StartingShot.allCases.map {
                            HomeTileChoice(id: $0.rawValue, title: $0.title, symbol: $0.symbol, selected: $0 == coordinator.startingShot)
                        },
                        tileWidth: HomeTileMetrics.tileWidth(count: StartingShot.allCases.count), labelLines: 2, autofocus: true,
                        pick: { coordinator.startingShot = StartingShot.allCases[$0] })
                }
            }
            if sections.contains(.switches) {
                VStack(alignment: .leading, spacing: 8) {
                    HomeTileToggleRow(
                        title: "Start recording with the meeting",
                        isOn: Binding(get: { coordinator.autoRecordOnStart }, set: { coordinator.autoRecordOnStart = $0 }),
                        help: "Off: press Record or \(ShortcutStore.phrase(.toggleRecording)). It is off again every time Greenroom opens.")
                    HomeTileToggleRow(
                        title: "Chat and reactions on the recording",
                        isOn: Binding(get: { RecordLiteRules.chatAndReactionsOn(coordinator.overlaySettings) },
                                      set: { coordinator.overlaySettings = RecordLiteRules.settingChatAndReactions($0, from: coordinator.overlaySettings) }),
                        help: RecordingPanelRules.overlayCaption)
                    HomeTileDependents(hidden: !StudioSettingsRules.offersSendToMeeting(separateChannels: coordinator.sendCameraAndScreenSeparately)) {
                        HomeTileToggleRow(
                            title: "Send the recording\u{2019}s picture to the meeting too",
                            isOn: $coordinator.sendProgramAtStart,
                            help: RecordingPanelRules.sendCaption)
                    }
                }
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
