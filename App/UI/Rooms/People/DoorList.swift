//
//  DoorList.swift
//  Greenroom Rooms
//
//  Several at the door: every name, each with its own Let in and Not now, and one press for the ones listed.
//

import SwiftUI

struct DoorList: View {
    let knocks: [RoomKnock]
    var letIn: (String) -> Void
    var notNow: (String) -> Void
    var letAll: ([String]) -> Void
    /// "Let everyone in from now on"; nil where the room does that already.
    var fromNowOn: (() -> Void)? = nil
    /// Open where there is room for the list; elsewhere "See who" opens it when the summary can't name everyone.
    var startsOpen = false
    var maxHeight: CGFloat = 220
    @State private var opened: Bool?

    private var isOpen: Bool { opened ?? startsOpen }

    var body: some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x3) {
            Text(RoomLetAll.words(knocks.map(\.name))).font(.rooms(.body, .semibold))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            if isOpen { list }
            HStack(spacing: RoomsSpace.x3) {
                // Every name is seen before the press: in the summary, or in the open list.
                if isOpen || RoomLetAll.namesEveryone(knocks.count) {
                    MainButton(RoomLetAll.button(knocks.count), size: .small) { letAll(knocks.map(\.id)) }
                }
                QuietButton(isOpen ? "Hide names" : "See who", size: .small) { opened = !isOpen }
            }
            // Only guests of the call or the link ever come by themselves.
            if let fromNowOn, knocks.filter(RoomLetAll.isGuest).count > 1 {
                QuietButton(RoomSetupRules.fromNowOn, size: .small, fillsWidth: true, action: fromNowOn)
            }
        }
    }

    /// As tall as its rows, up to `maxHeight`; a name that takes a line of its own makes its row taller.
    private var list: some View {
        RoomsFitsHeight(atMost: maxHeight) {
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(knocks) { knock in
                        RoomKnockRow(name: knock.name, font: .rooms(.body),
                                 letIn: { letIn(knock.id) }, notNow: { notNow(knock.id) })
                    }
                }
            }
        }
    }
}

/// One of several at the door: the name beside "Let in" and "Not now", or, only when it does not fit there, on a
/// line of its own above them. The buttons stay at the right either way.
struct RoomKnockRow: View {
    let name: String
    let font: Font
    let letIn: () -> Void
    let notNow: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                Text(name).font(font).lineLimit(1).fixedSize()
                Spacer(minLength: RoomsSpace.x2)
                answers
            }
            VStack(alignment: .trailing, spacing: RoomsSpace.x1) {
                Text(name).font(font).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                answers
            }
            .padding(.vertical, RoomsSpace.x2)
        }
        .frame(minHeight: 44)
    }

    private var answers: some View {
        HStack(spacing: RoomsSpace.x2) {
            MainButton("Let in", size: .small, spoken: "Let \(name) in", action: letIn)
            QuietButton("Not now", size: .small, spoken: "Not now, \(name)", action: notNow)
        }
        .fixedSize()
    }
}

/// Those a list of guests leaves out: someone who wants to help, or was turned away before. Each answered by name.
struct RoomDoorOthers: View {
    let knocks: [RoomKnock]
    let actions: RoomActions

    var body: some View {
        ForEach(RoomLetAll.others(knocks)) { knock in
            if let helper = knock.helper {
                HelperAskRow(knock: knock, helper: helper, actions: actions)
            } else {
                RoomKnockRow(name: knock.name, font: .rooms(.body),
                             letIn: { actions.letIn(knock.id) }, notNow: { actions.notNow(knock.id) })
            }
        }
    }
}

extension RoomActions {
    /// The door card\u{2019}s "from now on": nil once the room lets people in by itself.
    func fromNowOn(_ model: RoomModel) -> (() -> Void)? {
        model.room.autoAdmit == true ? nil : { chooseAutoAdmit(true) }
    }
}
