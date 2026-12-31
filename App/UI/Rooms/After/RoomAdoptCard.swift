//
//  RoomAdoptCard.swift
//  Greenroom Rooms
//
//  "Add these to your account?": what was made on this Mac before signing in. Adds only to your own account.
//

import SwiftUI

struct RoomAdoptCard: View {
    let adoption: RoomAdoption
    let actions: RoomActions

    /// Everything is ticked until someone takes one out.
    @State private var left: Set<String> = []

    private var ticked: Set<String> { Set(adoption.items.map(\.id)).subtracting(left) }

    var body: some View {
        ZStack {
            Brand.sheetScrim.contentShape(Rectangle()).accessibilityHidden(true)
            card
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .roomsAsks()
        .background {
            Button("", action: actions.after.askAccountLater).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true)
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x3) {
            Text(RoomAdoption.title).roomsHeading(.page).accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
            words(RoomAdoption.line, .body, Brand.ink2)
            RoomsFitsHeight(yields: true, atLeast: 104) {
                ScrollView {
                    VStack(spacing: 0) { ForEach(adoption.items) { row($0) } }
                }
            }
            .background(Brand.quiet, in: RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous))
            words(RoomAdoption.later, .small, Brand.muted)
            HStack(spacing: RoomsSpace.x2) {
                if !ticked.isEmpty {
                    MainButton(RoomAdoption.yes(ticked.count)) { actions.after.addToAccount(ticked) }
                }
                QuietButton(RoomAdoption.no) { actions.after.addToAccount([]) }
            }
            .padding(.top, RoomsSpace.x2)
        }
        .padding(RoomsSpace.x8)
        .frame(width: 470, alignment: .leading)
        .background(Brand.surface, in: RoundedRectangle(cornerRadius: RoomsCorner.panel, style: .continuous))
        .padding(.vertical, RoomsSpace.x4)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    private func row(_ item: RoomAdoption.Item) -> some View {
        let on = !left.contains(item.id)
        return Button {
            if on { left.insert(item.id) } else { left.remove(item.id) }
        } label: {
            HStack(spacing: RoomsSpace.x3) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.name).font(.rooms(.body, .semibold)).foregroundStyle(Brand.ink).lineLimit(1)
                    Text(item.when).font(.rooms(.small)).foregroundStyle(Brand.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
                if on { RoomsIcon(RoomsSymbol.check, small: true) }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func words(_ text: String, _ size: RoomsTextSize, _ color: Color) -> some View {
        Text(text).font(.rooms(size)).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
    }
}
