//
//  PanelAskBox.swift
//  Greenroom Rooms
//
//  "Add a question" at the foot of the Questions panel: the chat composer's box and round Send, and a second line for who
//  asked it once the box has the keyboard or words.
//

import SwiftUI

struct PanelAskBox: View {
    @ObservedObject var draft: RoomAskDraft
    let send: () -> Void

    private enum Field { case words, name }
    @FocusState private var typing: Field?

    private var opened: Bool { typing != nil || !draft.text.isEmpty || !draft.name.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: RoomsSpace.x2) {
            if let problem = draft.problem {
                Text(problem).font(.rooms(.small, .semibold)).foregroundStyle(Brand.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let left = RoomAskBoxRules.left(draft.text) {
                Text(left < 0 ? "\(-left) too many" : "\(left) left").font(.rooms(.small))
                    .foregroundStyle(left < 0 ? Brand.red : Brand.muted)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
            HStack(spacing: RoomsSpace.x2) {
                line(RoomAskBoxRules.placeholder, $draft.text, .words)
                RoomSendButton(send: send)
                    .shown(RoomAskBoxRules.canSend(draft.text, busy: draft.busy))
            }
            .padding(.leading, 18)
            .padding(.trailing, 5)
            .frame(height: 48)
            .background(Brand.surface, in: Capsule())
            if opened {
                line(RoomAskBoxRules.namePlaceholder, $draft.name, .name)
                    .font(.rooms(.small))
                    .padding(.horizontal, 18)
                    .frame(height: 34)
                    .background(Brand.surface, in: Capsule())
            }
        }
        // The box is white, so what hovers on it is not.
        .environment(\.roomsOnCard, false)
    }

    // The placeholder is drawn here so a render shows it, as in the chat's box.
    private func line(_ placeholder: String, _ text: Binding<String>, _ field: Field) -> some View {
        ZStack(alignment: .leading) {
            if text.wrappedValue.isEmpty { Text(placeholder).foregroundStyle(Brand.muted).lineLimit(1).accessibilityHidden(true) }
            TextField("", text: text)
                .textFieldStyle(.plain)
                .focused($typing, equals: field)
                .onSubmit(send)
                .accessibilityLabel(placeholder)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
