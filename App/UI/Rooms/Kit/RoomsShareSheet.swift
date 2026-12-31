//
//  RoomsShareSheet.swift
//  Greenroom Rooms
//
//  "Share this room": the link somebody else gets their own copy by. Draws what it is given; stopping is asked first.
//

import SwiftUI

extension EnvironmentValues {
    /// The room a link into the app pointed at.
    @Entry var roomsMarked: UUID? = nil
}

struct RoomShareSheet: View {
    static let press = "Share this room\u{2026}"
    static let copyLine = "They get their own copy. Your meeting link, cameras and pictures are not in it."

    enum State: Equatable {
        case signedOut, making
        case link(String)
        /// Shared, by a link this Mac does not have.
        case shared
        /// Why there is no link.
        case cannot(String)
    }

    let room: String
    let state: State
    var copy: (String) -> Void = { _ in }
    var makeNew: () -> Void = {}
    var stop: () -> Void = {}
    var signIn: () -> Void = {}
    var close: () -> Void = {}

    @SwiftUI.State private var copied = false
    @SwiftUI.State private var asksStop = false

    var body: some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x4) {
            Text("Share \u{201C}\(room)\u{201D}").roomsHeading(.large).accessibilityAddTraits(.isHeader)
                .fixedSize(horizontal: false, vertical: true)
            if asksStop { question } else { content }
        }
        .padding(RoomsSpace.x4 * 1.5)
        .frame(width: RoomsDialogCard.width, alignment: .leading)
        .background(Brand.surface)
    }

    @ViewBuilder private var content: some View {
        switch state {
        case .signedOut:
            line("Sign in to share this room.")
            row { QuietButton("Sign in", action: signIn) }
        case .making:
            HStack(spacing: RoomsSpace.x2) { ProgressView().controlSize(.small); line("Making the link\u{2026}") }
            row { EmptyView() }
        case .link(let link):
            Text(link).font(.rooms(.small)).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
            line(Self.copyLine)
            row {
                QuietButton("Stop sharing", destructive: true) { asksStop = true }
                QuietButton(copied ? "Copied" : "Copy", spoken: "Copy the link") { copy(link); copied = true }
            }
        case .shared:
            line("This room is shared. A new link stops the old one.")
            line(Self.copyLine)
            row {
                QuietButton("Stop sharing", destructive: true) { asksStop = true }
                QuietButton("Make a new link", action: makeNew)
            }
        case .cannot(let why):
            line(why)
            row { EmptyView() }
        }
    }

    @ViewBuilder private var question: some View {
        line("Stop sharing? The link stops working. Copies already added stay.")
        HStack(spacing: RoomsSpace.x2) {
            Spacer()
            QuietButton("Keep sharing") { asksStop = false }
            QuietButton("Stop sharing", destructive: true) { asksStop = false; stop() }
        }
    }

    private func line(_ text: String) -> some View {
        Text(text).font(.rooms(.body)).foregroundStyle(Brand.muted).fixedSize(horizontal: false, vertical: true)
    }

    private func row<Buttons: View>(@ViewBuilder _ buttons: () -> Buttons) -> some View {
        HStack(spacing: RoomsSpace.x2) {
            Spacer()
            buttons()
            QuietButton("Done", action: close).keyboardShortcut(.cancelAction)
        }
    }
}
