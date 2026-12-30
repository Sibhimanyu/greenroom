//
//  RoomSendTeamList.swift
//  Greenroom Rooms
//
//  "Your team in this room" on the Send card: one press each sends it. Drawn only with somebody to list.
//

import SwiftUI

struct RoomSendTeamList: View {
    let team: [RoomSend.Teammate]
    /// One address or several.
    let send: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: RoomsSpace.x2) {
                Text(RoomSendTeamRules.heading).font(.rooms(.small, .semibold)).foregroundStyle(Brand.muted)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                if team.count > 1 {
                    RoomsLinkButton(RoomSendTeamRules.sendAll) { send(team.map(\.email).joined(separator: ", ")) }
                }
            }
            .frame(minHeight: 28)
            ForEach(team) { mate in
                HStack(spacing: RoomsSpace.x3) {
                    RoomsPersonPhoto(name: mate.name, email: mate.email, zuid: nil)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(mate.name).font(.rooms(.body, .semibold)).lineLimit(1).truncationMode(.middle)
                        Text(mate.role).font(.rooms(.small)).foregroundStyle(Brand.muted)
                    }
                    Spacer(minLength: 0)
                    QuietButton(RoomSendTeamRules.send, size: .small, spoken: "Send to \(mate.name)") { send(mate.email) }
                        .environment(\.roomsOnCard, false)
                }
                .frame(minHeight: 44)
                .accessibilityElement(children: .contain)
            }
        }
    }
}
