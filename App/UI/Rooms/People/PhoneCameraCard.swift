//
//  PhoneCameraCard.swift
//  Greenroom Rooms
//
//  The card for using a phone as the second camera, from plain values (`RoomsPhonePairing` fills it).
//

import SwiftUI

/// The card itself, from plain values.
struct RoomsPhoneCard: View {
    /// What the code holds; nil while there is none yet.
    let url: String?
    /// The room\u{2019}s page, whose code is never shown as words: it lets one phone in.
    let isRoomPage: Bool
    let status: String
    let help: String
    /// Closes the card. Nothing is done while it waits, so it is quiet; the card closes itself once the phone is in.
    let closeTitle: String
    let newCodeTitle: String
    let firewallInTheWay: Bool
    let done: () -> Void
    let newCode: () -> Void
    let openFirewall: () -> Void

    var body: some View {
        VStack(spacing: RoomsSpace.x3) {
            Text(RoomSecondCameraRules.scanTitle).roomsHeading(.page).accessibilityAddTraits(.isHeader)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            if let url, let code = QRCodeImage.make(url) {
                Image(nsImage: code).interpolation(.none).resizable().frame(width: 220, height: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .accessibilityLabel("Code to scan with your phone")
                if !isRoomPage {
                    Text(url).font(.rooms(.small)).foregroundStyle(Brand.muted).textSelection(.enabled)
                        .multilineTextAlignment(.center)
                }
            }
            Text(status).font(.rooms(.body, .semibold)).multilineTextAlignment(.center)
            Text(help).font(.rooms(.small)).foregroundStyle(Brand.muted).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if firewallInTheWay { QuietButton("Open Firewall settings", action: openFirewall) }
            HStack(spacing: RoomsSpace.x2) {
                QuietButton(closeTitle, action: done)
                QuietButton(newCodeTitle, action: newCode)
            }
        }
        .padding(RoomsSpace.x6)
        .frame(width: 400)
        .background(Brand.surface, in: RoundedRectangle(cornerRadius: RoomsCorner.panel, style: .continuous))
        .shadow(color: Brand.shadow, radius: 24, y: 14)
        .background { Button("", action: done).keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true) }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }
}
