//
//  RoomAudienceStage.swift
//  Greenroom Rooms
//
//  The audience screen\u{2019}s picture and Next (plans/rooms/briefs/jan-2-audience-next.md), in the audience panel and on
//  its card in Displays: the Recording panel\u{2019}s heading, places, colours and keys (`RoomNextTop`).
//

import SwiftUI

/// What is on the screen, and with something got ready Next beside it and "Switch to this".
struct RoomAudienceTop<Live: View>: View {
    let next: RoomAudienceNextShown
    /// The page\u{2019}s own shape: the picture stands inside the recorded one\u{2019}s place.
    let pageShape: CGFloat
    var returnTakes = true
    let take: () -> Void
    @ViewBuilder let live: () -> Live

    var body: some View {
        RoomNextTop(words: .audience,
                    next: .init(live: next.live, ready: next.ready != nil, title: next.title, blocked: next.blocked),
                    paused: false, picture: AudiencePanel.nextPicture.map { RoomsNextPicture(make: $0) },
                    returnTakes: returnTakes, take: take) {
            Color.clear.aspectRatio(pageShape, contentMode: .fit).overlay { live() }
        }
    }
}

/// "Layouts", "Go back", and what a press does or why Next was cleared.
struct RoomAudienceSection: View {
    let next: RoomAudienceNextShown
    let goBack: () -> Void
    var reset: (() -> Void)? = nil

    var body: some View {
        RoomPanelSection(title: RoomRecordingViewRules.layoutsHeading, detail: next.gone ?? RoomAudienceNextWords.hint,
                         goBack: next.canGoBack ? goBack : nil, reset: reset)
    }
}

/// Escape clears Next before it closes anything.
struct RoomAudienceEscape: ViewModifier {
    let next: RoomAudienceNextShown
    var on = true
    let clear: () -> Void

    func body(content: Content) -> some View {
        content.background {
            if on && next.ready != nil {
                Button("Back", action: clear).keyboardShortcut(.cancelAction)
                    .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
            }
        }
    }
}

extension RoomActions {
    /// As these, with a picture picked in the shelf going through Next.
    var stagingPictures: RoomActions {
        var made = self
        made.pictures.pick = { id, _, _ in audience.pressPicture(id) }
        return made
    }
}
