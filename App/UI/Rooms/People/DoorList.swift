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
    private var asking: [RoomKnock] { knocks.filter { !$0.lettingIn } }

    var body: some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x3) {
            Text(RoomLetAll.words(knocks.map(\.name))).font(.rooms(.body, .semibold))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            if isOpen { list }
            HStack(spacing: RoomsSpace.x3) {
                // Every name is seen before the press: in the summary, or in the open list.
                if asking.isEmpty {
                    // The open list says it on each row.
                    if !isOpen { RoomLettingInPill(name: RoomLetAll.count(knocks.map(\.name))) }
                } else if asking.count > 1 && (isOpen || RoomLetAll.namesEveryone(knocks.count)) {
                    MainButton(RoomLetAll.button(asking.count), size: .small) { letAll(asking.map(\.id)) }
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
                        RoomKnockRow(knock: knock, font: .rooms(.body),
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
    let knock: RoomKnock
    let font: Font
    let letIn: () -> Void
    let notNow: () -> Void

    private var name: String { knock.name }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            row
            if let problem = knock.problem { RoomDoorProblem(problem).padding(.bottom, RoomsSpace.x2) }
        }
    }

    private var row: some View {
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
            if knock.lettingIn {
                RoomLettingInPill(name: name)
            } else {
                MainButton("Let in", size: .small, spoken: "Let \(name) in", action: letIn)
                QuietButton("Not now", size: .small, spoken: "Not now, \(name)", action: notNow)
            }
        }
        .fixedSize()
    }
}

/// Where "Let in" was, until they are in: a spinner and no button, so nothing can be pressed twice.
struct RoomLettingInPill: View {
    let name: String

    var body: some View { RoomBusyPill(words: RoomLettingIn.button, spoken: RoomLettingIn.spoken(name)) }
}

/// A button that was pressed and waits for its answer. It looks pressed at once, as `idle`; the spinner and the
/// words come only with `spinner`, so a quick answer flashes nothing.
struct RoomBusyPill: View {
    let words: String
    let spoken: String
    var spinner = true
    var idle = ""
    var size = RoomsButtonSize.small
    var fillsWidth = false
    @Environment(\.roomsOnCard) private var onCard

    var body: some View {
        ZStack {
            if spinner {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(words)
                }
            } else {
                Text(idle.isEmpty ? words : idle).opacity(0.5)
            }
        }
        .font(.rooms(size.text, .semibold))
        .lineLimit(1)
        .foregroundStyle(Brand.muted)
        .padding(.horizontal, size.padding)
        .frame(maxWidth: fillsWidth ? .infinity : nil, minHeight: size.height)
        .background(onCard ? Brand.surface : Brand.quiet, in: Capsule())
        .fixedSize(horizontal: !fillsWidth, vertical: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }
}

extension RoomBusyPill {
    init(_ sign: RoomWaitSign, idle: String = "", size: RoomsButtonSize = .small, fillsWidth: Bool = false) {
        self.init(words: sign.words, spoken: sign.spoken, spinner: sign.spinner, idle: idle, size: size,
                  fillsWidth: fillsWidth)
    }
}

/// Why a press did not work, under the name it was for.
struct RoomDoorProblem: View {
    let words: String
    init(_ words: String) { self.words = words }

    var body: some View {
        Text(words).font(.rooms(.small, .semibold)).foregroundStyle(Brand.ink2)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

extension RoomActions {
    /// The door card\u{2019}s "from now on": nil once the room lets people in by itself.
    func fromNowOn(_ model: RoomModel) -> (() -> Void)? {
        model.room.autoAdmit == true ? nil : { chooseAutoAdmit(true) }
    }
}
