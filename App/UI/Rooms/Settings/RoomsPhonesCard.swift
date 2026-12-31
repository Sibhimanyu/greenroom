//
//  RoomsPhonesCard.swift
//  Greenroom Rooms
//
//  Settings' card of remembered phone cameras, each with "Forget". There is none while no phone is remembered. The
//  values come through the environment (`Live/RoomPhonesSettings.swift`), so the page's own values know nothing of it.
//

import SwiftUI

struct RoomsPhones {
    var list: [RoomRememberedPhone] = []
    /// Asks first.
    var forget: (RoomRememberedPhone) -> Void = { _ in }
}

private struct RoomsPhonesKey: EnvironmentKey {
    static let defaultValue = RoomsPhones()
}

extension EnvironmentValues {
    var roomsPhones: RoomsPhones {
        get { self[RoomsPhonesKey.self] }
        set { self[RoomsPhonesKey.self] = newValue }
    }
}

struct RoomsPhonesCard: View {
    @Environment(\.roomsPhones) private var phones

    var body: some View {
        if !phones.list.isEmpty {
            VStack(alignment: .leading, spacing: RoomsSpace.x1) {
                Text(RoomRememberedPhone.heading).roomsHeading(.large).accessibilityAddTraits(.isHeader)
                Text(RoomRememberedPhone.line).font(.rooms(.small)).foregroundStyle(Brand.muted)
                    .fixedSize(horizontal: false, vertical: true)
                ForEach(phones.list) { phone in
                    HStack(spacing: 14) {
                        Text(phone.name).font(.rooms(.body, .medium)).lineLimit(1).truncationMode(.middle)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        QuietButton(RoomRememberedPhone.forget, spoken: "Forget \(phone.name)") { phones.forget(phone) }
                    }
                    .frame(minHeight: 44)
                }
            }
            // The sand card of the page's other cards.
            .padding(.horizontal, 28)
            .padding(.vertical, 22)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Brand.quiet, in: RoundedRectangle(cornerRadius: RoomsCorner.panel, style: .continuous))
            .roomsOnCard()
        }
    }
}
