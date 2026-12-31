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
            // A window that opens while the presenter's laptop is chosen (a layout, the Views menu) means the room screen is on this Mac.
            let next = RoomScreenChoice.placeWhenWindowOpens(place: HopProjector.shared.place, windowOpen: RoomScreen.isOpen)
            if next != HopProjector.shared.place { HopProjector.shared.choose(next) }
            self.setProgramViewer(.projector, present: self.projectorIsOpen)
            PresentationFeed.shared.setProjectorOpen(self.projectorIsOpen)   // S9.9: the cards follow the audience screen
            self.refreshRoomScreen()
            self.objectWillChange.send()
        }
        RoomScreen.onOpenChange = changed
        HopProjector.shared.onOpenChange = changed
        HopProjector.shared.onPlaceChange = { [weak self] in self?.roomScreenPlaceChanged() }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshRoomScreen(); self?.objectWillChange.send() }
        }
        refreshRoomScreen()
    }

    /// The Projector is showing somewhere: its window on this Mac, or a hop device paired (stage-hop.md).
    var projectorIsOpen: Bool { HopRules.projectorIsOpen(windowOpen: RoomScreen.isOpen, link: HopProjector.shared.link) }

    /// The second display as the Room screen choice sees it.
    var roomDisplayState: RoomScreenChoice.DisplayState {
        RoomScreenChoice.DisplayState(displays: DisplayResolver.connectedScreenCount(), mirrored: DisplayResolver.hasMirroredDisplay())
    }

    /// Tells the presenter page (`caps`) the choice and the display, so the flow never changes without the host's say.
    func refreshRoomScreen() {
        PresentationFeed.shared.setRoomScreen(place: HopProjector.shared.place, display: roomDisplayState)
    }

    /// The host chose a place in the Room screen card. This Mac opens the Projector at once when a usable display is there.
    func chooseRoomScreen(_ place: HopRules.Place) {
        HopProjector.shared.choose(place)
    }

    private func roomScreenPlaceChanged() {
        refreshRoomScreen()
        let place = HopProjector.shared.place
        if RoomScreenChoice.opensOnChoosing(place: place, display: roomDisplayState, windowOpen: RoomScreen.isOpen,
                                            roomPlaces: RoomScreen.placedByRoom) {
            RoomScreen.toggleOnSecondDisplay()
        }
        objectWillChange.send()
    }

    /// What the console's bar says about the room screen right now.
    var projectorButton: StageConsoleRules.ProjectorButton {
        RoomScreenChoice.bar(place: HopProjector.shared.place, windowOpen: RoomScreen.isOpen, display: roomDisplayState,
                             link: HopProjector.shared.link, displayName: DisplayResolver.firstSecondaryScreen()?.localizedName)
    }

    /// The button: show or hide the Projector on the first extended display (This Mac only; the other places are status).
    func toggleProjector() {
        guard HopProjector.shared.place == .thisMac, RoomScreen.isOpen || projectorButton.enabled else { return }
        RoomScreen.toggleOnSecondDisplay()
        objectWillChange.send()
    }
}
