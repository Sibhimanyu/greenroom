//
//  DoorNotice.swift
//  Greenroom Rooms
//
//  Someone at the door of the open room while another page is up (Watch, Settings, Recordings): a small honey
//  card, answered there.
//

import SwiftUI

struct DoorNotice: View {
    let knock: RoomKnock
    let actions: RoomActions
    /// Several guests at once are listed instead of one.
    var several: [RoomKnock]? = nil
    /// Everyone at the door: those the list leaves out are answered under it.
    var all: [RoomKnock] = []
    var fromNowOn: (() -> Void)? = nil

    var body: some View {
        Group {
            if let several {
                VStack(alignment: .leading, spacing: RoomsSpace.x3) {
                    DoorList(knocks: several, letIn: actions.letIn, notNow: actions.notNow, letAll: actions.letAllIn,
                             fromNowOn: fromNowOn)
                    RoomDoorOthers(knocks: all, actions: actions)
                }
            } else if let helper = knock.helper {
                HelperAskRow(knock: knock, helper: helper, actions: actions)
            } else {
                one
            }
        }
        .padding(RoomsSpace.x4)
        .frame(width: 380)
        .background(Brand.honey, in: RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous))
        .shadow(color: Brand.shadow, radius: 16, y: 10)
        .roomsOnCard()
        .accessibilityElement(children: .contain)
    }

    private var one: some View {
        HStack(spacing: RoomsSpace.x3) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(knock.name) is here").font(.rooms(.body, .semibold)).lineLimit(1)
                Text(knock.detail).font(.rooms(.small)).foregroundStyle(Brand.ink2).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            let prompt = RoomAskFirst.door(knock.name)
            RoomPromptButtons(prompt: prompt, size: .small,
                              spoken: { $0.kind == .wayOut ? "Not now, \(knock.name)" : "Let \(knock.name) in" }) {
                if $0 == 0 { actions.letIn(knock.id) } else { actions.notNow(knock.id) }
            }
        }
    }
}

extension View {
    /// The door's card in a page's bottom corner. While it is up, what scrolls gets its height as room at the end,
    /// and a page that cannot scroll (`scrolls` false) ends above it: no control stays under the card.
    func doorCorner(_ knock: RoomKnock?, actions: RoomActions, several: [RoomKnock]?, all: [RoomKnock] = [],
                    scrolls: Bool, behind: Bool, fromNowOn: (() -> Void)? = nil) -> some View {
        modifier(DoorCorner(knock: knock, actions: actions, several: several, all: all, fromNowOn: fromNowOn, scrolls: scrolls, behind: behind))
    }
}

private struct DoorCorner: ViewModifier {
    let knock: RoomKnock?
    let actions: RoomActions
    let several: [RoomKnock]?
    let all: [RoomKnock]
    let fromNowOn: (() -> Void)?
    let scrolls: Bool
    let behind: Bool
    @State private var height: CGFloat = 0

    func body(content: Content) -> some View {
        // The card, its margin from the edge and as much again above it.
        let room = knock == nil ? nil : height + RoomsSpace.x6 + RoomsSpace.x3
        content
            .contentMargins(.bottom, scrolls ? room : nil, for: .scrollContent)
            .padding(.bottom, scrolls ? 0 : room ?? 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(alignment: .bottomTrailing) {
                if let knock {
                    DoorNotice(knock: knock, actions: actions, several: several, all: all, fromNowOn: fromNowOn)
                        .background {
                            GeometryReader { card in
                                Color.clear
                                    .onAppear { height = card.size.height }
                                    .onChange(of: card.size.height) { _, new in height = new }
                            }
                        }
                        .padding(RoomsSpace.x6)
                        .roomsBehind(behind)
                }
            }
    }
}
