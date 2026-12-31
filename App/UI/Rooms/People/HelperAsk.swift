//
//  HelperAsk.swift
//  Greenroom Rooms
//
//  Someone who came with the helper code, at the door: the role is the answer. The same three presses wherever the
//  door is shown, in one order and both roles alike.
//

import SwiftUI

/// Moderator, Operator, Not now. Where the place is narrow, Not now goes under the roles.
struct HelperRoleButtons: View {
    let knock: RoomKnock
    let helper: RoomKnockHelper
    let actions: RoomActions

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: RoomsSpace.x2) { roles; notNow }.fixedSize()
            VStack(alignment: .leading, spacing: RoomsSpace.x2) {
                HStack(spacing: RoomsSpace.x2) { roles }.fixedSize()
                notNow
            }
        }
    }

    private var prompt: RoomPrompt {
        RoomAskFirst.helper(knock.name, roles: helper.roles, titles: helper.roles.map(\.word))
    }

    private var notNow: some View {
        RoomPressButton(prompt.presses[helper.roles.count], size: .small, spoken: "Not now, \(knock.name)") {
            actions.notNow(knock.id)
        }
    }

    private var roles: some View {
        ForEach(Array(helper.roles.enumerated()), id: \.element) { at, role in
            RoomPressButton(prompt.presses[at], size: .small,
                            spoken: "Let \(knock.name) in as \(role.word.lowercased())") {
                actions.helperAdmit(knock.id, role)
            }
        }
    }
}

/// The ask on a narrow card or in a list: who, their email, and the answers under it.
struct HelperAskRow: View {
    let knock: RoomKnock
    let helper: RoomKnockHelper
    let actions: RoomActions
    /// Off on a screen others may be looking at.
    var showsEmail = true

    var body: some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x2) {
            VStack(alignment: .leading, spacing: 2) {
                Text(RoomHelperCodeRules.wants(knock.name)).font(.rooms(.body, .semibold))
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                // Why the card is back is said whole, wherever it is.
                if helper.failed {
                    Text(knock.detail).font(.rooms(.small)).foregroundStyle(Brand.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                } else if (showsEmail || helper.guest) && knock.detail != knock.name {
                    Text(knock.detail).font(.rooms(.small)).foregroundStyle(Brand.ink2)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
            HelperRoleButtons(knock: knock, helper: helper, actions: actions)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}
