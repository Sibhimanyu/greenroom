//
//  ChatTab.swift
//  Greenroom Rooms
//
//  Chat in the card beside the picture, its own window's page, and the pill that says a message came.
//

import SwiftUI

struct ChatTab: View {
    let model: RoomModel
    let actions: RoomActions

    var body: some View {
        ChatBody(model: model, actions: actions)
    }
}

/// The whole of the chat's own window.
struct ChatWindowPage: View {
    let model: RoomModel
    let actions: RoomActions
    @Environment(\.roomsSeen) private var seen

    var body: some View {
        VStack(spacing: 0) {
            RoomWindowHeader(title: RoomPanel.chat.title,
                             note: !model.chatPanel.people.isEmpty ? "\(model.chatPanel.people.count + 1) people" : nil,
                             putBack: { actions.putBack(.chat) },
                             close: { actions.closeWindow(.chat, in: model) })
                .padding(.horizontal, 18)
            ChatBody(model: seen?.look.out == true ? RoomSeenRules.forEveryone(model) : model, actions: actions)
        }
        .padding(.bottom, RoomsSpace.x2)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .roomsGround(Brand.quiet)
        .environment(\.roomsOnCard, true)
    }
}

/// The chat. You can always write: with nobody else here the line still goes in the chat, and on a screen that shows it.
private struct ChatBody: View {
    let model: RoomModel
    let actions: RoomActions

    var body: some View {
        RoomChatView(model: model, actions: actions)
    }
}

/// "Maya: Can you see my slides?" for a few seconds, then how many are unread. No sound, no notification.
struct RoomChatPill: View {
    let panel: RoomChatPanel
    let open: () -> Void

    var body: some View {
        if panel.unread > 0 {
            Button(action: open) {
                HStack(spacing: RoomsSpace.x2) {
                    RoomsIcon(RoomsSymbol.chat, small: true)
                    if let preview = panel.preview {
                        Text(preview).font(.rooms(.body, .semibold)).lineLimit(1).truncationMode(.tail)
                    } else {
                        Text("\(panel.unread)").font(.rooms(.body, .semibold))
                    }
                }
                .foregroundStyle(Brand.onAct)
                .padding(.horizontal, 16)
                .frame(height: 40)
                .frame(maxWidth: 360)
                .fixedSize(horizontal: true, vertical: false)
                .background(Brand.ink, in: Capsule())
                .contentShape(Capsule())
                .shadow(color: Brand.shadow, radius: 12, y: 6)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(panel.preview
                ?? "\(RoomsWords.count(panel.unread, "unread message")). Open chat")
        }
    }
}
