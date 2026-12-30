//
//  ChatChips.swift
//  Greenroom Rooms
//
//  Which conversation the chat shows: Everyone, each person you have one with, newest first, and the way to write to
//  somebody else.
//

import SwiftUI

struct RoomChatChips: View {
    let panel: RoomChatPanel
    let actions: RoomActions

    var body: some View {
        HStack(spacing: RoomsSpace.x2) {
            ScrollViewReader { scroll in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: RoomsSpace.x1) {
                        chip("Everyone", id: nil, unread: panel.unreadEveryone)
                        ForEach(panel.conversations) {
                            chip(name($0.person), id: $0.id, unread: $0.unread, person: $0.person)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                // The chosen one is always in view.
                .onChange(of: panel.to?.id, initial: true) { _, id in scroll.scrollTo(id ?? "") }
                .onChange(of: panel.conversations.map(\.id)) { _, _ in scroll.scrollTo(panel.to?.id ?? "") }
            }
            if !panel.people.isEmpty { more }
        }
        .frame(height: 32)
    }

    /// The first name, unless two here would read alike.
    private func name(_ person: RoomChatPerson) -> String {
        let short = RoomChatRules.firstName(person.name)
        let alike = panel.conversations.filter { RoomChatRules.firstName($0.person.name) == short }.count > 1
        return alike ? person.name : short
    }

    private func chip(_ title: String, id: String?, unread: Int, person: RoomChatPerson? = nil) -> some View {
        let chosen = panel.to?.id == id
        return Button { actions.chatWriteTo(id) } label: {
            HStack(spacing: 6) {
                if let person { Self.face(person).padding(.leading, -7) }
                Text(title).font(.rooms(.small, .semibold)).lineLimit(1)
                if unread > 0 && !chosen {
                    Text("\(unread)").font(.rooms(.small, weight: 700)).foregroundStyle(Brand.onAct)
                        .padding(.horizontal, 6).frame(minWidth: 18, minHeight: 18)
                        .background(Brand.act, in: Capsule())
                }
            }
            .foregroundStyle(chosen ? Brand.onAct : Brand.ink)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(chosen ? Brand.act : Brand.surface, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .id(id ?? "")
        .accessibilityLabel(unread > 0 ? "\(title), \(RoomsWords.count(unread, "unread message"))" : title)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private static func face(_ person: RoomChatPerson) -> RoomsFace {
        RoomsFace(face: person.face, name: person.name, fill: RoomPersonColours.shared.tint(for: person.name).color,
                  size: 20, font: .system(size: 8, weight: .bold))
    }

    private var more: some View {
        RoomsMenuButton(name: "Message someone", rows: {
            RoomChatRules.menu(panel.people).map { person, heading in
                RoomsMenuRow(title: person.name, leading: AnyView(Self.face(person)),
                             startsGroup: heading != nil, heading: heading,
                             accessory: AnyView(Text(person.role).font(.rooms(.small)).foregroundStyle(Brand.muted)),
                             accessoryWidth: 88) { actions.chatWriteTo(person.id) }
            }
        }) {
            RoomsIcon("plus", small: true)
                .frame(width: 30, height: 30)
                .background(Brand.surface, in: Circle())
                .contentShape(Circle())
        }
        .accessibilityLabel("Message someone")
    }
}
