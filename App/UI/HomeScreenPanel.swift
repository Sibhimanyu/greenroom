//
//  HomeScreenPanel.swift
//
//  The Screen tile's popover on Home: the shared SharePopout (SharePopout.swift) in the
//  `.thisMeeting` context, wired to the coordinator's live share. Three choice tiles
//  (whole screen, a window, whiteboard) under a Share switch (off is just me, R18), the displays when
//  there are two or more, the open windows grouped by app, the slide-show
//  switch, and a plain note when the picked window has gone. Built only from
//  what exists (ShareTarget, DisplayResolver, screenCaptureDisplayUUID); what
//  shows is decided by ScreenPanelRules. Shell: HomeTilePanels.swift.
//
//  Not built, would need new code: live window thumbnails (a capture per
//  window, with Screen Recording permission), "share one app" (the picker
//  dropped it on purpose), and a display preview.
//
import AppKit
import SwiftUI

struct HomeScreenPanel: View {
    @ObservedObject var coordinator: CoordinatorController
    let displays: [DisplayInfo]
    let windows: [ShareTarget.Window]
    let gone: Bool
    let permissionMissing: Bool
    let value: String
    /// Cameras present on this Mac (HomeView's list), for the Just me tile.
    var cameraCount = 1
    let more: () -> Void
    let close: () -> Void

    private var share: ShareTarget { coordinator.shareTarget }

    var body: some View {
        SharePopout(
            context: .thisMeeting, share: share, value: value,
            art: DockHintVisual.share(share.kind, shape: coordinator.webcamShape, cameraOff: coordinator.cameraIsOff),
            windows: windows.map {
                SharePopoutWindow(id: "\($0.id)", bundleID: $0.bundleID, appName: $0.appName, title: $0.title,
                                  suffix: $0.placement.menuSuffix)
            },
            displays: displays, captureDisplayID: coordinator.screenCaptureDisplayUUID,
            gone: gone, goneName: share.displayName, permissionMissing: permissionMissing,
            cameraState: CameraTileRules.state(cameraIsOff: coordinator.cameraIsOff, deviceCount: cameraCount),
            moreTitle: "More screen settings\u{2026}", more: more,
            setupLine: coordinator.homeSetupLine(.share),
            pickTile: pickTile,
            setShared: setShared,
            pickWindow: pickWindow,
            pickDisplay: { id in
                coordinator.screenCaptureDisplayUUID = id
                var target = coordinator.shareTarget
                target.kind = .display
                coordinator.shareTarget = target
                // The display is not one of the three settings: the picture is asked for it here.
                coordinator.requestShapeApply(rebuild: true)
            },
            setFollows: { coordinator.shareTarget.followsSlideShow = $0 },
            separateChannels: $coordinator.sendCameraAndScreenSeparately)
    }

    private func pickWindow(_ row: SharePopoutWindow) {
        guard let window = windows.first(where: { "\($0.id)" == row.id }) else { return }
        coordinator.shareTarget = SharePopoutRules.picking(bundleID: window.bundleID, appName: window.appName,
                                                           title: window.title, in: coordinator.shareTarget)
        coordinator.bringSharedWindowForward(window)
        close()
    }

    private func pickTile(_ tile: ScreenPanelRules.Tile) {
        guard let next = SharePopoutRules.applying(tile, to: coordinator.shareTarget) else { return }
        guard next.kind != share.kind else { return }
        coordinator.shareTarget = next
    }

    /// Off needs a camera on screen: from camera-off-by-setting it turns the camera on for this meeting only,
    /// the same live change as the Camera tile. On restores the last choice.
    private func setShared(_ on: Bool) {
        let cameraState = CameraTileRules.state(cameraIsOff: coordinator.cameraIsOff, deviceCount: cameraCount)
        if !on, CameraTileRules.shareOffTurnsCameraOn(cameraState) { coordinator.turnCameraOnFromHome() }
        coordinator.shareTarget = SharePopoutRules.settingShared(on, in: coordinator.shareTarget)
    }
}
