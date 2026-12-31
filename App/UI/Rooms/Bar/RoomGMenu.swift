//
//  RoomGMenu.swift
//  Greenroom Rooms
//
//  A right click on the small G: open the toolbar, stop sharing, or end the room. The G's window is only as big as
//  the G, so the house menu card gets a window of its own beside it (`.menuCard`), gone as soon as the menu closes.
//

import AppKit
import SwiftUI

@MainActor enum RoomGMenu {
    /// Clear round the card, for its shadow.
    static let margin: CGFloat = 32

    static func rows(sharing: Bool, open: @escaping () -> Void, stopShare: @escaping () -> Void,
                     end: @escaping () -> Void) -> [RoomsMenuRow] {
        RoomEndRules.gMenu(sharing: sharing).map { row in
            RoomsMenuRow(title: row.title, startsGroup: row == .end, destructive: row == .end,
                         action: row == .open ? open : row == .stopSharing ? stopShare : end)
        }
    }

    private static var panel: RoomsPressPanel?

    /// `point` is the press, on the screen. The card opens down from it, or up where the screen ends.
    static func show(_ rows: [RoomsMenuRow], at point: CGPoint, screen: CGRect) {
        RoomsMenus.shared.close()
        let width = RoomsMenuMeasure.width(header: [], rows: rows)
        let card = RoomsMenus.Open(name: "The small G", rows: rows, width: width, anchor: .zero)
        let height = RoomsMenuCard.height(card, rows: rows, page: nil)
        let size = CGSize(width: width + 2 * margin, height: height + 2 * margin)
        let top = point.y - height >= screen.minY ? point.y : point.y + height
        let x = min(max(point.x - margin, screen.minX), screen.maxX - size.width)
        let made = RoomsWindows.make(RoomsPressPanel.self, .menuCard, contentRect:
                                        CGRect(origin: CGPoint(x: x, y: top + margin - size.height), size: size),
                                     styleMask: [.borderless, .nonactivatingPanel])
        made.animationBehavior = .none
        made.isOpaque = false
        made.backgroundColor = .clear
        made.hasShadow = false
        made.hidesOnDeactivate = false
        made.appearance = NSAppearance(named: .aqua)
        made.contentView = NSHostingView(rootView: Color.clear.frame(width: size.width, height: size.height)
            .roomsMenuHost().roomsBase())
        panel = made
        made.orderFrontRegardless()
        RoomsMenus.shared.show(name: card.name, rows: rows, from: CGRect(x: margin, y: margin, width: 0, height: 0),
                               in: made) {
            made.orderOut(nil)
            if panel === made { panel = nil }
        }
        // Arrows, Return and Escape are the menu's while it is up.
        made.needsKeys("menu", true)
    }
}
