//
//  SharingBar.swift
//  Greenroom Rooms
//
//  The room while you share your screen: the room's own pill, slim, and above it what you asked for (step 13). News
//  and questions that come by themselves are on the island. A view only; SharingBarWindow floats it.
//

import SwiftUI

struct SharingBar: View {
    let model: RoomModel
    let actions: RoomActions
    /// Near the top of the screen the cards and menus open below the pill.
    var opensDown = false
    /// How tall a menu may be on the side it opens.
    var room: CGFloat = 464
    /// Shrunk to the small G, and how to shrink or open it (nil: it cannot be).
    var small = false
    var setSmall: ((Bool) -> Void)? = nil
    /// More was open when the bar was dragged: gone at once, though the next drawing waits for the drag to end.
    @State private var shutMore = false
    @Environment(\.roomBarOverhang) private var overhang
    /// The G grew for the Stop question, and goes back once it is answered.
    @State private var grewToAsk = false
    @ObservedObject private var menus = RoomsMenus.shared
    @State private var clicks = RoomOutsideClicks()
    /// Where the smile button is along the bar, and how wide the bar\u{2019}s column is.
    @State private var smile: CGFloat?
    @State private var column: CGFloat = 0

    var body: some View {
        Group {
            if small {
                RoomBarSmall(shows: RoomBarG(model), rows: { gRows }) { menus.close(); setSmall?(false) }
            } else {
                whole
            }
        }
        .onChange(of: model.menuOpen) { _, open in if !open { shutMore = false } }
        .onChange(of: model.callStatus) { _, now in
            RoomCallCard.follow(now, actions.openingTheRoom(for: model), owner: RoomCallCard.barOwner)
        }
        // A press in the app underneath closes More and a menu; one of the two is open at a time.
        .onChange(of: model.menuOpen || model.reactCardOpen || menus.open != nil, initial: true) { _, open in
            clicks.close = { menus.close(); actions.closeMenu(); actions.closeReactCard() }
            clicks.follow(open: open)
        }
        .onChange(of: menus.open?.id) { _, id in if id != nil && model.menuOpen { actions.closeMenu() } }
        .onDisappear { clicks.follow(open: false); menus.close() }
        // The G has no room for a question.
        .onChange(of: model.sheet?.asksOnTheBar == true, initial: true) { _, asks in
            if asks && small {
                grewToAsk = true
                setSmall?(false)
            } else if !asks && grewToAsk {
                grewToAsk = false
                setSmall?(true)
            }
        }
    }

    private var gRows: [RoomsMenuRow] {
        RoomGMenu.rows(sharing: model.iAmSharing, open: { setSmall?(false) }, stopShare: actions.stopShare,
                       end: actions.askToClose)
    }

    private var whole: some View {
        let inBar = actions.openingTheRoom(for: model)
        return VStack(spacing: RoomsSpace.x3) {
            if opensDown { pill(inBar) }
            // While the toolbar asks End or Stop there is nothing else to press.
            if model.confirmUp(back: false) != nil {
                EmptyView()
            } else if model.menuOpen && !shutMore {
                RoomBarKept(over: overhang) {
                    RoomMoreMenu(model: model, actions: inBar, maxHeight: min(464, max(room, 200)),
                                 onBar: true, opensDown: opensDown)
                        .fixedSize(horizontal: true, vertical: false)
                }
            } else if model.reactCardOpen {
                RoomBarKept(over: overhang, above: smile.map { ($0, column) }) { RoomReactCard(actions: inBar) }
            } else if model.asking == .share, let ask = model.shareAsk {
                RoomBarKept(over: overhang) { shareCard(ask, inBar) }
            }
            // Step 20 C: a message came while you share; pressing opens chat in its own window. Its words only:
            // the count is on the Chat button.
            if model.confirmUp(back: false) == nil && !model.chatPanel.isOut && model.chatPanel.preview != nil {
                RoomBarKept(over: overhang) { RoomChatPill(panel: model.chatPanel) { actions.chatOpenNews(); actions.chatPopOut() } }
            }
            if !opensDown { pill(inBar) }
        }
        .coordinateSpace(name: RoomSmileSpot.space)
        .onGeometryChange(for: CGFloat.self, of: { $0.size.width }) { column = $0 }
        .onPreferenceChange(RoomSmileSpot.self) { smile = $0 }
    }

    /// The last button of the bar: the small G.
    private var collapse: (() -> Void)? {
        // The G has no room for a question that is up.
        guard let setSmall, model.sheet?.asksOnTheBar != true else { return nil }
        return { if model.menuOpen { actions.toggleMenu() }; setSmall(true) }
    }

    private func pill(_ actions: RoomActions) -> some View {
        RoomControls(model: model, actions: actions, ends: AnyView(open), collapse: collapse,
                     tipsBelow: opensDown) {
            guard model.menuOpen else { return }
            shutMore = true
            actions.toggleMenu()
        }
    }

    /// First on the bar.
    private var open: some View {
        RoomBarEndButton(icon: RoomsSymbol.open, spoken: "Open the room", tipsBelow: opensDown, action: actions.unfold)
    }

    /// The room\u{2019}s opening question, the same card as over the picture. Its window list is in the room.
    private func shareCard(_ ask: RoomShareCard, _ actions: RoomActions) -> some View {
        RoomShareAskCard(card: ask, escapes: model.cardTakesEscape) { choice in
            if choice == .chooseWindow { self.actions.unfold() }
            actions.shareAsk(choice)
        }
    }
}
