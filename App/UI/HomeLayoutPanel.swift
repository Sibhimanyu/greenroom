//
//  HomeLayoutPanel.swift
//
//  The Workspace tile's popover, bound to the coordinator: it reads the workspace library and hands
//  WorkspacePopout what to show and what each tap does (R26, R46). No switch: a tap on a tile selects that
//  workspace, a tap on the selected one turns "Arrange my windows" off (Leave my windows alone becomes the
//  active one). Footer opens Settings -> Workspaces. Shell: HomeTilePanels.swift.
//
//  Not built, would need new code: duplicating or renaming a workspace from here, and a picture of a workspace
//  on a second display (the diagram shows one display, as the hover card did).
//
import SwiftUI

struct HomeLayoutPanel: View {
    @ObservedObject var coordinator: CoordinatorController
    let more: () -> Void
    let close: () -> Void

    private var library: LayoutLibrary { coordinator.layoutLibrary }

    var body: some View {
        let active = library.active
        // A running meeting shows what it started with (R26.4); the tiles stay the library's.
        let on = WorkspaceSwitchRules.isOn(coordinator.layoutChoiceLocked ? coordinator.sessionTemplate : active)
        let look: (LayoutPiece) -> LayoutPieceLook = { LayoutPageContent.look($0, canMoveApps: AppWindowManager.hasAccessibilityPermission) }
        WorkspacePopout(
            workspaces: WorkspaceSwitchRules.pickable(library), activeID: active?.id, on: on,
            locked: coordinator.layoutChoiceLocked,
            value: WorkspaceSwitchRules.dockValue(name: coordinator.layoutChoiceName, on: on),
            note: on ? active.flatMap { template -> String? in
                let connected = LayoutResolver.connectedExtras(template, screens: LayoutScreenPreview.connectedScreens())
                return LayoutPanelRules.displaysNote(used: template.usedDisplayCount,
                                                     usedConnected: template.usedDisplayCount(connectedExtras: connected))
            }.map { (symbol: VisibilitySymbol.twoDisplays.name, text: $0) } : nil,
            art: DockHintVisual.layout(on ? active?.oneDisplay : nil, look: look),
            showsShowOnScreen: on && LayoutPanelRules.showsShowOnScreen(activePieceCount: active?.pieceCount),
            hasApps: on && coordinator.layoutHasApps,
            shareHint: ShareHintRules.hint(kind: coordinator.shareTarget.kind, appName: shareAppName),
            look: look,
            turnOff: turnOff,
            pick: { coordinator.layoutLibrary.select($0) },
            showOnScreen: {
                if let active {
                    LayoutPageContent.showOnScreen(active, canMoveApps: AppWindowManager.hasAccessibilityPermission)
                }
                close()
            },
            openApps: { coordinator.openMainAppWindow(); close() },
            more: more)
    }

    private var shareAppName: String {
        coordinator.shareTarget.appBundleID.isEmpty ? "" : coordinator.shareTarget.displayName
    }

    /// R46.1: the selected tile tapped again. Remembers the workspace (R26.2 / R46.3), then Leave my windows alone
    /// is active. Picking a tile is `layoutLibrary.select`, which remembers it too.
    private func turnOff() {
        guard !coordinator.layoutChoiceLocked else { return }
        coordinator.layoutLibrary = WorkspaceSwitchRules.turnedOff(coordinator.layoutLibrary)
    }
}
