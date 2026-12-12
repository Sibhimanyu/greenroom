//
//  HomeLayoutPanel.swift
//
//  The Workspace tile's popover, bound to the coordinator: it reads the workspace library and hands
//  WorkspacePopout what to show and what each tap does (R26). The switch turns "Arrange my windows" off (Leave
//  my windows alone becomes the active one) or back on (the last workspace, else the first, else Settings opens
//  on the strip so one can be made). Footer opens Settings -> Workspaces. Shell: HomeTilePanels.swift.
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
            note: on ? LayoutPanelRules.twoDisplayNote(
                hasTwoDisplays: active?.usesSecondDisplay ?? false,
                secondConnected: active?.twoDisplays.map { LayoutScreenPreview.secondScreen(uuid: $0.secondUUID) != nil } ?? false
            ).map { (symbol: VisibilitySymbol.twoDisplays.name, text: $0) } : nil,
            art: DockHintVisual.layout(on ? active?.oneDisplay : nil, look: look),
            showsShowOnScreen: on && LayoutPanelRules.showsShowOnScreen(activePieceCount: active?.pieceCount),
            hasApps: on && coordinator.layoutHasApps,
            shareHint: ShareHintRules.hint(kind: coordinator.shareTarget.kind, appName: shareAppName),
            look: look,
            setOn: setOn,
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

    /// R26.1, R26.2, R26.3. Off: Leave my windows alone. On: the remembered workspace; with none saved, Settings
    /// opens so one can be made and the switch stays off.
    private func setOn(_ on: Bool) {
        guard !coordinator.layoutChoiceLocked else { return }
        if !on {
            coordinator.layoutLibrary = WorkspaceSwitchRules.turnedOff(coordinator.layoutLibrary)
        } else if let next = WorkspaceSwitchRules.turnedOn(coordinator.layoutLibrary) {
            coordinator.layoutLibrary = next
        } else {
            more()
        }
    }
}
