//
//  RunsOnTally.swift
//  Greenroom Rooms
//
//  "Sent privately to 3 people who joined later": a press lists them in the house menu card.
//

import SwiftUI

struct RoomRunsOnTally: View {
    let line: RoomChatLine
    @Environment(\.roomsOnGlass) private var onGlass

    var body: some View {
        RoomsMenuButton(name: line.text, rows: {
            line.toNames.enumerated().map { index, name in
                RoomsMenuRow(id: "runsOn\(index)", title: name, isChosen: nil) {}
            }
        }) {
            Text(line.text).font(.rooms(.small)).foregroundStyle(onGlass ? Brand.ink : Brand.muted)
                .underline()
                .fixedSize(horizontal: false, vertical: true)
                .contentShape(Rectangle())
        }
    }
}
