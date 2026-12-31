//
//  LiveRoomPictureDemand.swift
//  Greenroom Rooms
//
//  Draws the room's live picture only while somebody can see it: the room window, or the sharing bar. The
//  program itself runs on for the recording and the call.
//

import AppKit

@MainActor final class LiveRoomPictureDemand {
    static let shared = LiveRoomPictureDemand()

    private var pictures = RoomFeedDemand()
    private weak var coordinator: CoordinatorController?
    /// How wide each picture is drawn, in pixels, and which feed it takes.
    private var drawn: [UUID: (pixels: CGFloat, mine: Bool)] = [:]

    /// Which of the two feeds `syncProgramPreview` attaches.
    var feeds: (recorded: Bool, mine: Bool) { pictures.feeds }

    func pictureShown(_ picture: UUID, mine: Bool, _ coordinator: CoordinatorController) {
        self.coordinator = coordinator
        pictures.show(picture, mine: mine)
        apply()
    }
    func pictureGone(_ picture: UUID) { drawn[picture] = nil; pictures.gone(picture); apply() }

    /// Each feed is made as wide as its largest picture on screen, so a big window is sharp and a small one costs little.
    func pictureDrawn(_ picture: UUID, pixels: CGFloat, mine: Bool, _ coordinator: CoordinatorController) {
        drawn[picture] = (pixels, mine)
        for own in [true, false] {
            guard let most = drawn.values.filter({ $0.mine == own }).map(\.pixels).max() else { continue }
            (own ? coordinator.myViewPreview : coordinator.consolePreview).width = RoomPictureWidth.made(drawn: most)
        }
    }
    func windowSeen(_ picture: UUID, _ on: Bool) { pictures.saw(picture, on); apply() }
    func bar(up: Bool, _ coordinator: CoordinatorController) { self.coordinator = coordinator; pictures.barUp = up; apply() }
    func barGone() { pictures.barUp = false; apply() }

    func apply() {
        coordinator?.setProgramViewer(.console, present: pictures.wanted)
        // Who watches may be the same while what they watch is not.
        coordinator?.syncProgramPreview()
    }
}
