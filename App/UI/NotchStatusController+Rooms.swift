//
//  NotchStatusController+Rooms.swift
//  Greenroom
//
//  What the island does differently in rooms: the room\u{2019}s card, which display it is on, how big its panel is,
//  and clicks going through it everywhere but its black shape.
//

import SwiftUI
import AppKit

extension NotchStatusController {
    static let roomsWidth: CGFloat = 540
    /// Tall enough for the count down with the recorded picture; under the notch.
    static let roomsHeight: CGFloat = 400

    /// The room\u{2019}s one card, or nothing. The same card again changes nothing.
    func showRoom(_ card: IslandCard?) {
        guard queue.room != card else { return }
        if queue.room?.key != card?.key { model.failureOpen = false }
        queue.setRoom(card)
        refresh()
    }

    /// The count down shows what will be recorded when that is not what the room shows.
    func setCountdownLook(_ look: IslandCountdownLook?) {
        guard model.countdownLook != look else { return }
        model.countdownLook = look
    }

    /// The key of the room\u{2019}s card that is on the screen now.
    var roomShowing: String? {
        guard panel != nil, model.shown, case .room(let card) = queue.content else { return nil }
        return card.key
    }

    var pointerOnIsland: Bool {
        guard let panel, !model.shape.isEmpty else { return false }
        return islandRect(panel.frame).contains(NSEvent.mouseLocation)
    }

    func roomsTarget() -> NSScreen? {
        roomsScreen?() ?? NSScreen.main ?? NSScreen.screens.first
    }

    /// The bar moved to another display, or that one now shows the audience screen: the island goes with it.
    func followRoomsScreen() {
        guard panel != nil, let target = roomsTarget(), target.frame != screen?.frame else { return }
        closePanel()
    }

    /// Flush with the top and centred on the notch; without one, a little under the menu bar.
    func roomsFrame() -> CGRect {
        let frame = screen?.frame ?? .zero
        let notch = model.notch
        let top = notch == nil ? (screen?.visibleFrame.maxY ?? frame.maxY) - NotchGeometry.fallbackGap : frame.maxY
        let height = Self.roomsHeight + (notch?.height ?? 0)
        let width = min(Self.roomsWidth, frame.width)
        return CGRect(x: (notch?.midX ?? frame.midX) - width / 2, y: top - height, width: width, height: height)
    }

    /// The black shape on the screen: the drawing\u{2019}s own measure, which is from the panel\u{2019}s top left.
    private func islandRect(_ frame: CGRect) -> CGRect {
        CGRect(x: frame.minX + model.shape.minX, y: frame.maxY - model.shape.maxY,
               width: model.shape.width, height: model.shape.height)
    }

    /// Clicks go through to the menu bar and whatever is under the panel, except on the island\u{2019}s own buttons.
    /// The strip the notch is on is left to the menu bar.
    func followPointer() {
        takeClicks()
        guard pointerTask == nil, panel != nil else { return }
        pointerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 80_000_000)
                guard let self, self.panel != nil else { return }
                self.takeClicks()
            }
        }
    }

    private func takeClicks() {
        guard let panel else { return }
        var rect = islandRect(panel.frame)
        rect.size.height = max(0, rect.height - (model.notch?.height ?? 0))
        let on = model.shown && queue.content.isInteractive && rect.contains(NSEvent.mouseLocation)
        if panel.ignoresMouseEvents == on { panel.ignoresMouseEvents = !on }
    }
}
