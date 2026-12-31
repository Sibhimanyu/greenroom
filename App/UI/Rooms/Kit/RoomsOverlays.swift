//
//  RoomsOverlays.swift
//  Greenroom Rooms
//
//  The shared pieces that sit over other things: the message on the picture and the short message.
//

import SwiftUI

/// A message where the picture would be, with at most one button that fixes it.
struct RoomsPictureMessage: View {
    var icon: String? = nil
    let title: String
    let text: String
    var button: String? = nil
    var buttonIsMain = false
    var action: () -> Void = {}
    var second: String? = nil
    var secondAction: () -> Void = {}

    var body: some View {
        VStack(spacing: RoomsSpace.x3) {
            if let icon { RoomsIcon(icon) }
            Text(title).font(.rooms(.sheet, .semibold)).accessibilityAddTraits(.isHeader)
            Text(text).font(.rooms(.heading)).foregroundStyle(Brand.ink2).frame(maxWidth: 420)
                .fixedSize(horizontal: false, vertical: true)
            if let button {
                if buttonIsMain { MainButton(button, action: action) } else { QuietButton(button, action: action) }
            }
            if let second { QuietButton(second, action: secondAction) }
        }
        .multilineTextAlignment(.center)
        .padding(RoomsSpace.x5)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension View {
    /// The one shape of a line said over the room: a problem, the slide show, a short message, a saved recording.
    func roomsNote() -> some View {
        foregroundStyle(Brand.ink)
            .padding(.vertical, 8)
            .padding(.leading, 18)
            .padding(.trailing, 8)
            .frame(minHeight: 52)
            .background(RoundedRectangle(cornerRadius: RoomsCorner.control, style: .continuous)
                .fill(Brand.surface).shadow(color: Brand.shadow, radius: 16, y: 6))
            .frame(maxWidth: 680)
    }
}

/// The short message along the bottom of the window, 500 by 52, with one button.
struct RoomsShortMessage: View {
    let text: String
    let button: String
    var second: String? = nil
    var secondAction: () -> Void = {}
    let action: () -> Void

    var body: some View {
        HStack(spacing: RoomsSpace.x3) {
            Text(text).font(.rooms(.body, .medium)).lineLimit(2)
            press(button, action)
            if let second { press(second, secondAction) }
        }
        .roomsNote()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(text)
    }

    private func press(_ button: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(button).font(.rooms(.body, .semibold)).lineLimit(1).fixedSize()
                .padding(.horizontal, 14).frame(height: 36)
                .background(Brand.quiet, in: RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
