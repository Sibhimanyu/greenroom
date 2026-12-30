//
//  RoomsAccessCard.swift
//  Greenroom Rooms
//
//  Said before macOS asks for the camera and microphone, the first time a room needs them.
//

import AppKit
import SwiftUI

struct RoomsAccessCard: View {
    let goOn: () -> Void
    let notNow: () -> Void
    /// macOS is asked once.
    @State private var pressed = false

    var body: some View {
        ZStack {
            Brand.sheetScrim.contentShape(Rectangle()).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text("Let Greenroom see and hear you").roomsHeading(.sheet).fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text("Your camera and microphone are only on while a room is open. macOS will ask you to allow each one.")
                    .font(.rooms(.heading)).foregroundStyle(Brand.ink2).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)
                    .padding(.bottom, RoomsSpace.x6)
                HStack(spacing: RoomsSpace.x2) {
                    MainButton("Continue", action: press)
                        .keyboardShortcut(.defaultAction)
                    Button("Not now", action: notNow)
                        .buttonStyle(.plain)
                        .font(.rooms(.body, .semibold))
                        .padding(.horizontal, RoomsSpace.x4)
                        .frame(height: 44)
                        .keyboardShortcut(.cancelAction)
                }
            }
            .padding(RoomsSpace.x8)
            .frame(width: 430, alignment: .leading)
            .background(Brand.surface, in: RoundedRectangle(cornerRadius: RoomsCorner.panel, style: .continuous))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityAddTraits(.isModal)
    }

    private func press() {
        // A Return still held from the page before is not an answer to this card.
        let event = NSApp.currentEvent
        guard !pressed, !(event?.type == .keyDown && event?.isARepeat == true) else { return }
        pressed = true
        goOn()
    }
}
