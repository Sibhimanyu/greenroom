//
//  CoordinatorController+Projector.swift
//  Greenroom
//
//  The Projector button (docs/specs/stage-mode.md S10.8): opens the Projector on the extended display and closes it, and
//  keeps the program's viewer set in step with the window however it opened or closed.
//
import AppKit

extension CoordinatorController {
    /// The Projector window follows `RoomScreen.isOpen` as a program viewer (the picture is only drawn while it is up).
    func installProjectorTracking() {
        RoomScreen.onOpenChange = { [weak self] in
            self?.setProgramViewer(.projector, present: RoomScreen.isOpen)
            PresentationFeed.shared.setProjectorOpen(RoomScreen.isOpen)   // S9.9: the cards follow the room screen
            self?.objectWillChange.send()
        }
    }

    /// What the console's button says right now.
    var projectorButton: StageConsoleRules.ProjectorButton {
        StageConsoleRules.projectorButton(open: RoomScreen.isOpen,
                                          displays: DisplayResolver.connectedScreenCount(),
                                          mirrored: DisplayResolver.hasMirroredDisplay(),
                                          displayName: DisplayResolver.firstSecondaryScreen()?.localizedName)
    }

    /// The button: open it on the first extended display, or close it. Nothing opens without one (the button is disabled).
    func toggleProjector() {
        if !RoomScreen.isOpen, !projectorButton.enabled { return }
        RoomScreen.toggleOnSecondDisplay()
        objectWillChange.send()
    }
}
