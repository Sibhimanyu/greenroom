//
//  RoomLayoutGround.swift
//  Greenroom Rooms
//
//  "Background" in the layout editor (`RoomGround`): a quiet button with a swatch, there while no part is chosen,
//  and the house menu of the colours.
//

import SwiftUI

struct RoomLayoutGroundButton: View {
    static let title = "Background"

    let chosen: RoomGround
    let pick: (RoomGround) -> Void

    var body: some View {
        RoomsMenuButton(name: Self.title, rows: rows) {
            HStack(spacing: 6) {
                RoomGroundSwatch(ground: chosen)
                Text(Self.title)
            }
            .font(.rooms(.small, .semibold)).foregroundStyle(Brand.ink).lineLimit(1).fixedSize()
            .padding(.horizontal, 12).frame(height: 36)
            .background(Brand.surface, in: Capsule())
            .contentShape(Capsule())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(Self.title), \(chosen.title)")
        }
    }

    func rows() -> [RoomsMenuRow] {
        RoomGround.allCases.map { ground in
            RoomsMenuRow(id: ground.rawValue, title: ground.title, isChosen: ground == chosen,
                         accessory: AnyView(RoomGroundSwatch(ground: ground)), accessoryWidth: 20,
                         action: { pick(ground) })
        }
    }
}

struct RoomGroundSwatch: View {
    let ground: RoomGround

    var body: some View {
        // Sand is the room's own ground, as the picture draws it (`Room.ground`).
        Circle().fill(ground.color ?? Color(.sRGB, red: 0.961, green: 0.949, blue: 0.925))
            .overlay(Circle().strokeBorder(Brand.ink.opacity(0.3), lineWidth: 1))
            .frame(width: 16, height: 16)
            .accessibilityHidden(true)
    }
}
