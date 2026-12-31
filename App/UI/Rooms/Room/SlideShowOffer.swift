//
//  SlideShowOffer.swift
//  Greenroom Rooms
//
//  In the room's own window: the slide show opened elsewhere. The sharing bar asks the same with its own card.
//

import SwiftUI

struct SlideShowOffer: View {
    let actions: RoomActions

    var body: some View {
        RoomOfferLine(prompt: RoomAskFirst.slideShow, yes: actions.showSlideShow, no: actions.keepWindow)
    }
}

/// The screen may have moved to their laptop: asked once, here.
struct CableOffer: View {
    let name: String
    let actions: RoomActions

    var body: some View {
        RoomOfferLine(prompt: RoomAskFirst.cable(name), yes: actions.audience.cableYes, no: actions.audience.cableNotNow)
    }
}

/// Somebody let in to share does, while something else is shared: asked once, here.
struct LaptopOffer: View {
    let name: String
    let actions: RoomActions

    var body: some View {
        RoomOfferLine(prompt: RoomAskFirst.laptop(name), yes: actions.showLaptop, no: actions.laptopNotNow)
    }
}

/// A question the app asks by itself, in one line above the picture: the yes, then Not now.
private struct RoomOfferLine: View {
    let prompt: RoomPrompt
    let yes: () -> Void
    let no: () -> Void

    var body: some View {
        HStack(spacing: RoomsSpace.x3) {
            RoomsIcon(RoomsSymbol.screen).foregroundStyle(Brand.ink2)
            Text(prompt.title).font(.rooms(.body, .medium)).fixedSize(horizontal: false, vertical: true)
            RoomPromptButtons(prompt: prompt, size: .small) { $0 == 0 ? yes() : no() }
        }
        .roomsNote()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(prompt.title)
    }
}
