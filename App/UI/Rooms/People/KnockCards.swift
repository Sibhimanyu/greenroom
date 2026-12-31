//
//  KnockCards.swift
//  Greenroom Rooms
//
//  Someone at the door.
//

import SwiftUI

/// Someone at the door, on a card of its own.
struct KnockCard: View {
    let knock: RoomKnock
    /// Others waiting behind this one.
    var others = 0
    let actions: RoomActions
    /// A small window with a line above the picture: a smaller picture and less space, so both answers are seen.
    var tight = false
    /// A panel too short for the whole card scrolls who it is and keeps the answers at its foot.
    var part = DoorCardPart.all

    var body: some View {
        let first = RoomsWords.firstWord(knock.name) ?? knock.name
        // One full stop between them, whether or not the line brought its own.
        let line = knock.detail.hasSuffix(".") ? String(knock.detail.dropLast()) : knock.detail
        let detail = others > 0 ? "\(line). \(others) more waiting." : knock.detail
        if let helper = knock.helper {
            DoorCard(name: knock.name, face: knock.face, title: RoomHelperCodeRules.wants(knock.name), detail: detail,
                     answers: helper.roles.map { role in
                         DoorAnswer(title: role.word, spoken: "Let \(knock.name) in as \(role.word.lowercased())") {
                             actions.helperAdmit(knock.id, role)
                         }
                     },
                     notNow: { actions.notNow(knock.id) }, tight: tight, part: part)
        } else {
            DoorCard(name: knock.name, face: knock.face, title: "\(knock.name) is here", detail: detail,
                     answers: [DoorAnswer(title: "Let \(first) in", spoken: "Let \(knock.name) in") {
                         actions.letIn(knock.id)
                     }],
                     notNow: { actions.notNow(knock.id) }, tight: tight, part: part)
        }
    }
}

enum DoorCardPart { case all, who, answers }

private struct DoorAnswer {
    let title: String
    let spoken: String
    let press: () -> Void
}

private struct DoorCard: View {
    let name: String
    let face: RoomFace?
    let title: String
    let detail: String
    /// Each is a yes, so they look alike.
    let answers: [DoorAnswer]
    let notNow: () -> Void
    var tight = false
    var part = DoorCardPart.all

    var body: some View {
        VStack(alignment: .leading, spacing: tight ? RoomsSpace.x2 : RoomsSpace.x3) {
            if part != .answers { who }
            if part != .who { choices }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var who: some View {
        // Not in the scrolled form: there the room goes to who it is and why the card is back.
        if part != .who {
            RoomsInitials(letters: FaceTile.initials(name), font: .rooms(tight ? .large : .title, .semibold), size: tight ? 52 : 84)
                .overlay(RoomsFacePicture(face: face, size: tight ? 52 : 84))
                .background(Brand.surface, in: Circle())
                .accessibilityHidden(true)
        }
        // Smaller where height is short, so a long name leaves both answers on screen.
        Text(title).roomsHeading(part == .who ? .input : tight ? .sheet : .page).lineLimit(4).fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
        Text(detail).font(.rooms(.small)).foregroundStyle(Brand.ink2)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var choices: some View {
        ForEach(Array(answers.enumerated()), id: \.offset) { at, answer in
            MainButton(answer.title, size: .big, fillsWidth: true, spoken: answer.spoken, action: answer.press)
                .padding(.top, at == 0 && !tight ? RoomsSpace.x2 : 0)
        }
        RoomPressButton(RoomPress(RoomPrompt.notNow, .wayOut), fillsWidth: true, action: notNow)
    }
}
