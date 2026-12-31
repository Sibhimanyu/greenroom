//
//  RoomView.swift
//  Greenroom Rooms
//
//  The room's frame: title bar, a picture centred in the rest of the window, one card beside it when there is
//  something to say, and the control pill on the picture.
//

import SwiftUI

/// The room window. The parts other folders own come in as views. Sheets are drawn over this by `RoomsScreen`.
struct RoomView<Picture: View, Card: View, Bar: View>: View {
    let model: RoomModel
    let actions: RoomActions
    /// The live picture (the sample's `SamplePicture`).
    @ViewBuilder var picture: () -> Picture
    /// The card beside the picture (PeoplePanel); asked for only while `model.card` says so.
    @ViewBuilder var card: () -> Card
    /// RoomControls.
    @ViewBuilder var bar: () -> Bar

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The controls' height and place: the same recording or not, so Stop never moves when Record is pressed.
    private static var barHeight: CGFloat { 64 }
    private static var barInset: CGFloat { 22 }
    private static var barGap: CGFloat { 12 }

    var body: some View {
        VStack(spacing: 0) {
            RoomTitleBar(model: model, actions: actions)
            GeometryReader { space in arranged(in: space.size.width) }
            .padding(.horizontal, RoomsLayout.edge)
            .padding(.bottom, RoomsLayout.edge)
        }
    }

    /// The picture, the card beside it, and the controls. In a narrow window the controls stay in the middle of the
    /// window and the card ends above them: opening a panel moves and folds no button.
    private func arranged(in width: CGFloat) -> some View {
        let narrow = width < RoomsLayout.narrowBelow
        let panel = narrow ? 320 : RoomsLayout.panelMax
        let beside = model.card == nil ? 0 : panel + RoomsLayout.gap
        return HStack(alignment: .top, spacing: RoomsLayout.gap) {
            stage
            if model.card != nil {
                VStack(spacing: RoomsSpace.x3) { card() }
                    .frame(width: panel)
                    .padding(.bottom, narrow && model.showsControls ? barRoom : 0)
            }
        }
        .overlay(alignment: .bottomLeading) {
            if model.showsControls {
                bar().modifier(RoomsBarPlace())
                    .frame(width: narrow ? width : width - beside).padding(.bottom, Self.barInset)
            }
        }
        // With Reduce Motion the card is simply there: nothing slides.
        .animation(reduceMotion ? nil : RoomsMotion.animation(reduceMotion: false), value: model.card)
    }

    /// The whiteboard has its tools in a row above the toolbar.
    private var barRoom: CGFloat {
        Self.barInset + Self.barHeight + Self.barGap + (model.boardUp && model.drawing != nil ? Self.toolsHeight : 0)
    }
    private static var toolsHeight: CGFloat { 52 }

    /// Anything but your own camera alone ends above the controls.
    private var stage: some View {
        RoomPicture(model: model, actions: actions, barRoom: barRoom, picture: picture)
            .overlay {
                if model.asking == .share, let ask = model.shareAsk, model.sheet == nil {
                    RoomShareAskCard(card: ask, escapes: model.cardTakesEscape, press: actions.shareAsk)
                        .padding(RoomsSpace.x4).padding(.bottom, model.showsControls ? barRoom : 0)
                }
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.4), value: model.pictureClearsBar)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }
}

/// The title bar row of Recordings, Watch and Settings: one pill for the running take and what is wrong with it,
/// which goes back to the room, and the message pill beside it where there is room. Nothing lies on the page.
struct RoomElsewhereRow: View {
    let model: RoomModel
    let page: RoomsPage
    let actions: RoomActions

    /// Rooms and Recordings in the middle of the title bar, and the gaps beside them.
    private static var segments: CGFloat { 224 }
    /// The account button and the bar's own edge.
    private static var account: CGFloat { 72 }
    /// The back button and its words.
    private static var back: CGFloat { 220 }

    var body: some View {
        if page == .recordings {
            HStack(spacing: 0) {
                gap.frame(maxWidth: .infinity)
                gap.frame(width: Self.segments)
                pills.frame(maxWidth: .infinity, alignment: .trailing)
            }
            .frame(height: RoomsLayout.titleBar)
            .padding(.horizontal, Self.account)
        } else {
            pills
                .frame(maxWidth: .infinity, alignment: .trailing)
                .frame(height: RoomsLayout.titleBar)
                .padding(.leading, Self.back)
                .padding(.trailing, RoomsSpace.x6)
        }
    }

    private var gap: some View { Color.clear.frame(height: 1).allowsHitTesting(false) }

    /// The first that fits: the fuller words come before the message pill.
    @ViewBuilder private var pills: some View {
        if let ask = model.shareAsk {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: RoomsSpace.x2) { sharePill(ask); takeAndChat }
                sharePill(ask)
            }
        } else {
            takeAndChat
        }
    }

    /// The room\u{2019}s unanswered question; a press brings its card.
    private func sharePill(_ ask: RoomShareCard) -> some View {
        Button(action: actions.showRoom) {
            HStack(spacing: RoomsSpace.x2) {
                RoomsIcon(RoomsSymbol.screen, small: true)
                Text(ask.pill).font(.rooms(.small, .semibold)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 15)
            .padding(.vertical, RoomsSpace.x1)
            .frame(minHeight: 36)
            .background(Capsule().fill(Brand.surface).shadow(color: Brand.shadow, radius: 16, y: 6))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(ask.pill). Back to the room")
    }

    @ViewBuilder private var takeAndChat: some View {
        let take = model.takePill
        let chat = model.chatPanel.unread > 0
        if let take {
            ViewThatFits(in: .horizontal) {
                if chat { HStack(spacing: RoomsSpace.x2) { pill(take.words, take); chatPill } }
                pill(take.words, take)
                if let two = take.twoLines { pill(two, take) }
                if let short = take.short { pill(short, take) }
                pill(take.words, take, cuts: true)
            }
        } else if chat {
            chatPill
        }
    }

    private var chatPill: some View { RoomChatPill(panel: model.chatPanel) { actions.chatOpenNews(); actions.chooseTab(.chat) } }

    private func pill(_ words: String, _ take: RoomTakePill, cuts: Bool = false) -> some View {
        Button(action: actions.showRoom) {
            HStack(spacing: RoomsSpace.x2) {
                switch take.mark {
                case .rolling: Circle().fill(Brand.timeDot).frame(width: 9, height: 9)
                case .paused: Image(systemName: "pause.fill").font(.system(size: 9)).foregroundStyle(Brand.timeDot)
                case .trouble: RoomsIcon(RoomsSymbol.disk, small: true).foregroundStyle(Brand.amber)
                }
                Text(RoomsDigits.steady(words, .small, weight: 600)).lineLimit(cuts ? 1 : 2)
                    .fixedSize(horizontal: !cuts, vertical: true)
            }
            .padding(.horizontal, 15)
            .padding(.vertical, RoomsSpace.x1)
            .frame(minHeight: 36)
            .background(Capsule().fill(Brand.surface).shadow(color: Brand.shadow, radius: 16, y: 6))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(take.words). Back to the room")
    }
}
