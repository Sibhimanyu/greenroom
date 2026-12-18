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
        let changed: () -> Void = { [weak self] in
            guard let self else { return }
            self.setProgramViewer(.projector, present: self.projectorIsOpen)
            PresentationFeed.shared.setProjectorOpen(self.projectorIsOpen)   // S9.9: the cards follow the room screen
            self.objectWillChange.send()
        }
        RoomScreen.onOpenChange = changed
        HopProjector.shared.onOpenChange = changed
    }

    /// The Projector is showing somewhere: its window on this Mac, or a hop device paired (stage-hop.md).
    var projectorIsOpen: Bool { HopRules.projectorIsOpen(windowOpen: RoomScreen.isOpen, link: HopProjector.shared.link) }

    /// What the console's button says right now.
    var projectorButton: StageConsoleRules.ProjectorButton {
        if HopProjector.shared.place == .hopDevice {
            let link = HopProjector.shared.link
            return StageConsoleRules.ProjectorButton(title: HopRules.buttonTitle(link, compact: false), compactTitle: HopRules.buttonTitle(link, compact: true),
                                                     lit: link == .live, enabled: false, help: HopRules.buttonHelpWhenHop, reason: HopRules.buttonHelpWhenHop)
        }
        return StageConsoleRules.projectorButton(open: RoomScreen.isOpen,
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
