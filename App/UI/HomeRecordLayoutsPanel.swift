//
//  HomeRecordLayoutsPanel.swift
//
//  Record mode's Recording tile pop-out (studio-recording R77): the LAYOUT of the recording. The Camera and Screen
//  pop-outs only choose which sources are in it; from how many there are (`RecordCombo`) this offers recommended layouts
//  as small cards drawn like the scene cards (`SceneSchematic`, the one picture look), the current one marked like any
//  selected card. Dragging a box on the preview makes it a Custom card; Reset arrangement returns to the default layout.
//  Below: the camera's shape (only with a screen shared) and the recordings folder. Meeting mode's Recording pop-out is
//  `HomeRecordPanel`. Pure rules: `RecordLayoutRules`.
//  On Home's Stage tab the same panel opens with Stage's words (`RecordLayoutRules` "Words by session"): the same cards
//  and the same `chooseRecordLayout` as the console's layout row, no Reset, no "Saved in", no recording settings.
//
import AppKit
import SwiftUI

struct HomeRecordLayoutsPanel: View {
    @ObservedObject var coordinator: CoordinatorController
    let more: () -> Void

    @State private var index = 0
    @State private var keyed = false

    private var combo: RecordCombo { coordinator.recordCombo }

    var body: some View {
        let arrangement = coordinator.recordArrangement
        let noCamera = coordinator.cameraIsOff
        let session = coordinator.sessionMode
        let stage = session == .stage
        let sections = stage ? (coordinator.stageLayoutCards.isEmpty ? [] : [RecordLayoutRules.Section.layouts])
            : RecordLayoutRules.sections(combo: combo, cameraOff: noCamera, arrangement: arrangement, session: session)
        HomeTilePanel(
            title: RecordLayoutRules.tileLabel(session: session),
            summary: RecordLayoutRules.panelSummary(session: session),
            value: stage ? StageLayoutRules.tileValue(coordinator.stageLayoutState, cameras: coordinator.stageCameraIDs)
                         : RecordLayoutRules.tileValue(arrangement, combo, cameraOff: noCamera),
            moreTitle: RecordLayoutRules.moreTitle(session: session), onMore: more
        ) {
            if stage, coordinator.stageLayoutCards.isEmpty {
                Text(StageLayoutRules.emptyNote).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else if !stage, let note = RecordLayoutRules.emptyNote(cameraOff: noCamera, sharing: combo.screen, session: session) {
                Text(note).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if sections.contains(.layouts) { layouts(arrangement) }
            if sections.contains(.layouts), stage ? coordinator.stageLayoutIsEdited
                : RecordLayoutRules.showsReset(session: session, edited: coordinator.recordArrangementIsEdited) {
                resetRow
            }
            Collapsible(hidden: !sections.contains(.shape)) {
                HomeCameraShapeSection(shape: coordinator.recordingCameraShape) { coordinator.recordingCameraShape = $0 }
            }
            if sections.contains(.folder) { HomeSavedInSection(show: showFolder) }
        }
    }

    // MARK: The layout cards

    /// One card shape for both sessions: the Stage's cards come from `StageLayoutRules`, Record's from `RecordLayoutRules`.
    private struct PanelCard { var id: String; var title: String; var design: ShotDesign; var selected: Bool; var edited = false }

    private func cards(_ arrangement: RecordArrangement) -> [PanelCard] {
        if coordinator.sessionMode == .stage {
            return coordinator.stageLayoutCards.map { PanelCard(id: $0.id, title: $0.title, design: $0.design, selected: $0.selected, edited: $0.edited) }
        }
        return RecordLayoutRules.cards(arrangement, combo).map { PanelCard(id: $0.id, title: $0.title, design: $0.design, selected: $0.selected) }
    }

    private func layouts(_ arrangement: RecordArrangement) -> some View {
        let cards = cards(arrangement)
        let perRow = 3
        let width = HomeTileMetrics.tileWidth(count: perRow)
        let pick: (Int) -> Void = { offset in
            // The Custom card is the state itself: picking it changes nothing.
            if coordinator.sessionMode == .stage { coordinator.chooseStageLayout(cards[offset].id); return }
            if let preset = RecordLayoutRules.presets(combo).first(where: { $0.id == cards[offset].id }) { coordinator.chooseRecordLayout(preset) }
        }
        let content = VStack(alignment: .leading, spacing: 6) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(width), spacing: HomeTileMetrics.tileGap), count: perRow),
                      alignment: .leading, spacing: HomeTileMetrics.tileGap) {
                ForEach(Array(cards.enumerated()), id: \.element.id) { offset, card in
                    Button { pick(offset) } label: {
                        VStack(spacing: 5) {
                            SceneSchematic(design: card.design)
                                .environment(\.recordingCameraShape, coordinator.recordingCameraShape)
                            Text(card.edited ? card.title + " \u{00B7} " + StageLayoutRules.editedMark : card.title)
                                .font(.system(size: 11, weight: card.selected ? .semibold : .regular))
                                .foregroundStyle(card.selected ? .primary : .secondary)
                                .lineLimit(2, reservesSpace: true)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: width - 8)
                        }
                        .padding(6)
                        .frame(width: width)
                    }
                    .greenroomTile(role: .choice(selected: card.selected), radius: 10)
                    .overlay { HomeTileKeyRing(show: keyed && index == offset, radius: 10) }
                    .help(card.title)
                    .accessibilityLabel(card.title)
                    .accessibilityAddTraits(card.selected ? .isSelected : [])
                }
            }
            .homeTileKeys(axis: .horizontal, count: cards.count, index: $index, keyed: $keyed,
                          selected: cards.firstIndex { $0.selected }, autofocus: true, pick: pick)
            Text(coordinator.sessionMode == .stage ? StageLayoutRules.cardsHint : RecordLayoutRules.cardsHint(session: coordinator.sessionMode, combo: combo))
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        // The Stage panel's header already says LAYOUT, so no second label there.
        return Group {
            if coordinator.sessionMode == .stage { content } else { HomeTileSection(title: "Layout") { content } }
        }
    }

    private var resetRow: some View {
        Button { if coordinator.sessionMode == .stage { coordinator.resetStageLayout() } else { coordinator.resetRecordArrangement() } } label: {
            HStack(spacing: 10) {
                Image(systemName: "arrow.counterclockwise").font(.system(size: 13)).frame(width: 24)
                Text(RecordTileRules.resetTitle).font(.system(size: 12))
                Spacer(minLength: 0)
            }
            .foregroundStyle(Brand.link)
            .padding(.horizontal, 8).padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(RecordTileRules.resetHelp)
    }

    private func showFolder() {
        let url = SessionFolders.recordingsDirectory
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }
}
