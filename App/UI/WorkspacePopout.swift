//
//  WorkspacePopout.swift
//
//  The Workspace pop-out's content (R26), shaped like the Share pop-out: an "Arrange my windows" switch at
//  the top; with it on, every workspace as a tile with its own small diagram, plus the two actions that
//  belong to a workspace; with it off, the tiles and actions fold away (animated, never greyed). Leave my
//  windows alone is the model for "off" and is never a tile. It owns no state: the host (HomeLayoutPanel,
//  coordinator-bound) passes what is saved and what each action does, so the render script can draw it with
//  sample data. What shows is decided by WorkspaceSwitchRules. Shell: HomeTilePanels.swift.
//
import SwiftUI

struct WorkspacePopout: View {
    /// Every workspace a person can pick (never Leave my windows alone).
    let workspaces: [LayoutTemplate]
    let activeID: UUID?
    let on: Bool
    /// A meeting runs the workspace it started with (R26.4): the switch and the tiles are off until it ends.
    let locked: Bool
    let value: String
    var note: (symbol: String, text: String)?
    var art: AnyView?
    var showsShowOnScreen = false
    var hasApps = false
    /// R36: what the meeting sees instead of the screen.
    var shareHint: String?
    let look: (LayoutPiece) -> LayoutPieceLook
    let setOn: (Bool) -> Void
    let pick: (UUID) -> Void
    let showOnScreen: () -> Void
    let openApps: () -> Void
    let more: () -> Void

    @State private var index = 0
    @State private var keyed = false

    private var sections: [WorkspaceSwitchRules.Section] {
        WorkspaceSwitchRules.sections(on: on, locked: locked, activePieceCount: showsShowOnScreen ? 1 : 0, hasApps: hasApps)
    }

    var body: some View {
        let shown = sections
        HomeTilePanel(
            title: "Workspace", summary: WorkspaceSwitchRules.summary(on: on), value: value, note: note, art: art,
            moreTitle: "Edit workspaces\u{2026}", onMore: more
        ) {
            HomeTileToggleRow(
                title: WorkspaceSwitchRules.switchTitle,
                isOn: Binding(get: { on }, set: { new in Collapse.animate { setOn(new) } }),
                help: WorkspaceSwitchRules.switchHelp)
                .disabled(!WorkspaceSwitchRules.switchEnabled(locked: locked))
            // The tiles and actions fold away with the switch off; the last workspace comes back with it.
            HomeTileDependents(hidden: !shown.contains(.workspaces)) {
                HomeTileSection(title: "Workspaces") { grid }
            }
            if shown.contains(.locked) {
                Text(LayoutPanelRules.lockedNote)
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HomeTileDependents(hidden: !shown.contains(.actions)) {
                HomeTileSection(title: "Actions") {
                    if showsShowOnScreen {
                        actionRow(VisibilitySymbol.showOnScreen.words, symbol: VisibilitySymbol.showOnScreen.name,
                                  help: "Preview this workspace on your screen", action: showOnScreen)
                    }
                    if hasApps {
                        actionRow("Open this workspace\u{2019}s apps", symbol: "macwindow.on.rectangle",
                                  help: "Opens the workspace\u{2019}s apps in their places now, without starting a meeting.", action: openApps)
                    }
                }
            }
            if on, let shareHint {
                Text(shareHint).font(.system(size: 11)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Tiles

    private func isSelected(_ t: LayoutTemplate) -> Bool { t.id == activeID }

    private var grid: some View {
        let rows = workspaces
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { offset, t in
                Button { choose(offset) } label: { tile(t) }
                    .greenroomTile(role: .choice(selected: isSelected(t)), radius: 10)
                    .overlay { HomeTileKeyRing(show: keyed && index == offset, radius: 10) }
                    .disabled(locked)
                    .help(t.usesSecondDisplay ? "\(t.name). \(LayoutPanelRules.twoDisplayBadgeHelp)" : t.name)
                    .accessibilityLabel(t.name)
                    .accessibilityAddTraits(isSelected(t) ? .isSelected : [])
            }
        }
        .padding(1)
        .opacity(locked ? 0.6 : 1)
        .homeTileKeys(axis: .horizontal, count: rows.count, index: $index, keyed: $keyed,
                      selected: rows.firstIndex(where: isSelected), autofocus: true) { if !locked { choose($0) } }
    }

    private func tile(_ t: LayoutTemplate) -> some View {
        let selected = isSelected(t)
        return VStack(spacing: 5) {
            Group {
                if !t.oneDisplay.isEmpty {
                    LayoutThumbnail(pieces: t.oneDisplay, aspect: 1.6, look: look)
                } else {
                    Image(systemName: VisibilitySymbol.noPieces.name)
                        .font(.system(size: 18)).foregroundStyle(.secondary)
                }
            }
            .frame(height: 40)
            Text(t.name)
                .font(.system(size: 11, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? .primary : .secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 6).padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .topTrailing) {
            if t.usesSecondDisplay {
                Image(systemName: VisibilitySymbol.twoDisplays.name)
                    .font(.system(size: 9)).foregroundStyle(.secondary)
                    .padding(4)
                    .help(LayoutPanelRules.twoDisplayBadgeHelp)
            }
        }
    }

    private func choose(_ offset: Int) {
        guard !locked, workspaces.indices.contains(offset) else { return }
        pick(workspaces[offset].id)
    }

    private func actionRow(_ title: String, symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).font(.system(size: 12))
        }
        .buttonStyle(.plain)
        .foregroundStyle(Brand.link)
        .help(help)
    }
}
