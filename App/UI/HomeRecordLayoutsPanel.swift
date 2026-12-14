//
//  HomeRecordLayoutsPanel.swift
//
//  Record mode's Recording tile pop-out (studio-recording R77): the LAYOUT of the recording. The Camera and Screen
//  pop-outs only choose which sources are in it; from how many there are (`RecordCombo`) this offers recommended layouts
//  as small cards drawn like the scene cards (`SceneSchematic`, the one picture look), the current one marked like any
//  selected card. Dragging a box on the preview makes it a Custom card; Reset arrangement returns to the default layout.
//  Below: the camera's shape (only with a screen shared) and the recordings folder. Meeting mode's Recording pop-out is
//  `HomeRecordPanel`. Pure rules: `RecordLayoutRules`.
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
        let sections = RecordLayoutRules.sections(combo: combo, cameraOff: noCamera, arrangement: arrangement)
        HomeTilePanel(
            title: RecordTileRules.label,
            summary: "How your camera and screen sit in the recording.",
            value: RecordLayoutRules.tileValue(arrangement, combo, cameraOff: noCamera),
            moreTitle: RecordTileRules.moreTitle, onMore: more
        ) {
            if let note = RecordLayoutRules.emptyNote(cameraOff: noCamera, sharing: combo.screen) {
                Text(note).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if sections.contains(.layouts) { layouts(arrangement) }
            if sections.contains(.layouts), RecordTileRules.showsReset(edited: coordinator.recordArrangementIsEdited) {
                resetRow
            }
            Collapsible(hidden: !sections.contains(.shape)) {
                HomeCameraShapeSection(shape: coordinator.recordingCameraShape) { coordinator.recordingCameraShape = $0 }
            }
            HomeSavedInSection(show: showFolder)
        }
    }

    // MARK: The layout cards

    private struct Card: Identifiable {
        var id: String
        var title: String
        var design: ShotDesign
        var selected: Bool
        var preset: RecordLayoutRules.Preset?
    }

    private func cards(_ arrangement: RecordArrangement) -> [Card] {
        let current = RecordLayoutRules.current(arrangement, combo)
        var out = RecordLayoutRules.presets(combo).map {
            Card(id: $0.id, title: $0.title, design: RecordLayoutRules.design($0, combo), selected: $0.id == current?.id, preset: $0)
        }
        if current == nil {
            out.append(Card(id: "custom", title: RecordLayoutRules.customTitle,
                            design: RecordLayoutRules.customDesign(arrangement, combo), selected: true, preset: nil))
        }
        return out
    }

    private func layouts(_ arrangement: RecordArrangement) -> some View {
        let cards = cards(arrangement)
        let perRow = 3
        let width = HomeTileMetrics.tileWidth(count: perRow)
        let pick: (Int) -> Void = { offset in
            // The Custom card is the state itself: picking it changes nothing.
            if let preset = cards[offset].preset { coordinator.chooseRecordLayout(preset) }
        }
        return HomeTileSection(title: "Layout") {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(width), spacing: HomeTileMetrics.tileGap), count: perRow),
                      alignment: .leading, spacing: HomeTileMetrics.tileGap) {
                ForEach(Array(cards.enumerated()), id: \.element.id) { offset, card in
                    Button { pick(offset) } label: {
                        VStack(spacing: 5) {
                            SceneSchematic(design: card.design)
                                .environment(\.recordingCameraShape, coordinator.recordingCameraShape)
                            Text(card.title)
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
            Text("Suggested for \(RecordLayoutRules.sourcesTitle(combo).lowercased()). Drag a box on the preview to place it yourself.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var resetRow: some View {
        Button { coordinator.resetRecordArrangement() } label: {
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
