//
//  RoomCallChip.swift
//  Greenroom Rooms
//
//  Zoom's mark beside the room's name (day 29) and the card it opens: the house menu card, made from `RoomCallStatus`.
//  The bar's More menu opens the same card (`RoomCallCard.show`).
//

import AppKit
import SwiftUI

@MainActor enum RoomCallCard {
    /// The bar's card is opened by a row that is gone at once, so it is known by this.
    static let barOwner = UUID()

    static func rows(_ status: RoomCallStatus, _ actions: RoomActions) -> [RoomsMenuRow] {
        var rows: [RoomsMenuRow] = []
        let people = { actions.chooseTab(.people) }
        func add(_ id: String, _ title: String, _ icon: String, startsGroup: Bool = false,
                 action: @escaping () -> Void) {
            var row = RoomsMenuRow(title: title, icon: icon, startsGroup: startsGroup, action: action)
            row.id = "call-" + id
            rows.append(row)
        }
        /// A press that copies and leaves the card up, saying so.
        func copies(_ id: String, _ title: String, _ icon: String, copied: Bool, startsGroup: Bool,
                    press: String, action: @escaping () -> Void) {
            let word = copied ? RoomCallWords.copied : press
            add(id, title, icon, startsGroup: startsGroup, action: action)
            rows[rows.count - 1].stays = true
            rows[rows.count - 1].answer = word
            rows[rows.count - 1].mark = word
            rows[rows.count - 1].accessoryWidth = RoomsMenuMeasure.text(press, .small)
            rows[rows.count - 1].accessory = AnyView(Text(word).font(.rooms(.small, .semibold)).foregroundStyle(Brand.act)
                .frame(minWidth: RoomsMenuMeasure.text(press, .small), alignment: .trailing))
        }
        if status.isUp { add("people", status.peopleWords, RoomsSymbol.people, action: people) }
        if let words = status.waitingWords { add("waiting", words, RoomsSymbol.person, action: people) }
        if let words = status.directWords { add("direct", words, "globe", action: people) }
        if let link = status.shortLink {
            copies("link", link, RoomsSymbol.link, copied: status.linkCopied, startsGroup: !rows.isEmpty,
                   press: RoomCallWords.copyLink, action: actions.copyLink)
        }
        if let id = status.meetingID {
            copies("id", "ID \(id)", "number", copied: status.idCopied,
                   startsGroup: status.shortLink == nil && !rows.isEmpty, press: "Copy ID", action: actions.copyMeetingID)
        }
        if let again = status.again {
            add("again", again, "arrow.clockwise", startsGroup: !rows.isEmpty, action: actions.retryGuest)
        }
        return rows
    }

    static func show(_ status: RoomCallStatus, _ actions: RoomActions, from anchor: CGRect, in window: NSWindow?,
                     owner: UUID, closed: @escaping () -> Void = {}) {
        RoomsMenus.shared.show(name: RoomCallStatus.menuTitle, header: status.header(now: Date()),
                               rows: rows(status, actions), from: anchor, in: window, owner: owner, closed: closed)
    }

    /// An open card follows the call; with no call left to speak of it goes.
    static func follow(_ status: RoomCallStatus?, _ actions: RoomActions, owner: UUID) {
        let menus = RoomsMenus.shared
        guard menus.open?.owner == owner else { return }
        guard let status else { return menus.close() }
        menus.refresh(owner: owner, rows: rows(status, actions), header: status.header(now: Date()))
    }
}

/// The room's name, then Zoom's mark once the call has been on. The mark takes its room first; the name is cut.
struct RoomNameAndCall: View {
    let model: RoomModel
    let actions: RoomActions

    var body: some View {
        // Its own padding and the mark's are the gap.
        HStack(spacing: 0) {
            RoomsBackButton(title: model.room.name, action: actions.showRooms)
                .roomConfirmSpot(.endRoom)
            if let status = model.callStatus {
                RoomCallChip(status: status, actions: actions).transition(.opacity)
            }
        }
        .roomsAnimation(model.callStatus != nil)
    }
}

/// Blue while the call is on, grey while it is being found again or after it ended. A press opens the card.
struct RoomCallChip: View {
    let status: RoomCallStatus
    let actions: RoomActions
    @ObservedObject private var menus = RoomsMenus.shared
    @State private var frame = CGRect.zero
    @State private var place = RoomsWindowBox()
    @State private var owner = UUID()
    @FocusState private var focused: Bool

    var body: some View {
        Button {
            // Under the mark, from its left edge.
            RoomCallCard.show(status, actions, from: CGRect(x: frame.minX, y: frame.minY, width: 0, height: frame.height),
                              in: place.window, owner: owner) { focused = true }
        } label: {
            ZoomMark(fill: status.state == .on ? Brand.zoomBlue : Brand.controlLine)
                .frame(width: 34, height: 34)
        }
        .buttonStyle(RoomsHoverStyle())
        .fixedSize()
        .focused($focused)
        .background(GeometryReader { space in
            Color.clear.onChange(of: space.frame(in: .global), initial: true) { _, new in frame = new }
        })
        .background(RoomsWindowReader(box: place))
        .onChange(of: status) { _, now in RoomCallCard.follow(now, actions, owner: owner) }
        .roomsAnimation(status.state)
        .roomsTip(RoomCallStatus.menuTitle)
        .accessibilityLabel(RoomCallStatus.menuTitle)
        // Grey says it to the eye; this says it aloud.
        .accessibilityValue(status.title)
        .accessibilityHint("Opens a menu")
    }
}

/// Zoom's mark: the rounded square with a white camera, on a 20 pt grid so its edges fall on pixels.
struct ZoomMark: View {
    let fill: Color

    var body: some View {
        RoundedRectangle(cornerRadius: 5, style: .continuous)
            .fill(fill)
            .overlay(Camera().fill(Brand.paper))
            .frame(width: 20, height: 20)
            .accessibilityHidden(true)
    }

    private struct Camera: Shape {
        func path(in rect: CGRect) -> Path {
            var path = Path(roundedRect: CGRect(x: 4, y: 6.5, width: 8, height: 7),
                            cornerSize: CGSize(width: 2, height: 2), style: .continuous)
            path.addLines([CGPoint(x: 13, y: 8.75), CGPoint(x: 16, y: 6.5),
                           CGPoint(x: 16, y: 13.5), CGPoint(x: 13, y: 11.25)])
            path.closeSubpath()
            return path
        }
    }
}
