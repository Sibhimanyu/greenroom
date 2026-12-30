//
//  PastQuestionsPanel.swift
//  Greenroom Rooms
//
//  Every question asked in a room before, on this Mac only: a side panel like the others, over the list or the room.
//

import SwiftUI

struct PastQuestionsPanel: View {
    let page: RoomPastPage
    let actions: RoomActions
    /// A delete question is up: Escape is its.
    var questionUp = false
    @State private var search: String
    @State private var copied = false

    init(page: RoomPastPage, actions: RoomActions, questionUp: Bool = false, search: String = "") {
        self.page = page
        self.actions = actions
        self.questionUp = questionUp
        _search = State(initialValue: search)
    }

    var body: some View {
        let days = page.searches ? RoomPastRules.matching(page.days, search) : page.days
        RoomSidePanel(title: RoomPastRules.title, escapes: !questionUp, onClose: actions.closePastQuestions) {
            PanelPage {
                if page.searches {
                    RoomsField(placeholder: "Search", text: $search).padding(.bottom, RoomsSpace.x2)
                }
                if days.isEmpty {
                    Text(RoomPastRules.nothingFound).font(.rooms(.small)).roomsQuietWords()
                }
                RoomsLazyRows(alignment: .leading, spacing: RoomsSpace.x2) {
                    ForEach(days) { day in
                        heading(day)
                        ForEach(day.questions) { row($0) }
                    }
                }
            } footer: {
                PanelFooter {
                    HStack(spacing: RoomsSpace.x2) {
                        QuietButton(copied ? "Copied" : "Copy all", fillsWidth: true) { actions.copyPastQuestions(); copied = true }
                        QuietButton("Delete all\u{2026}", destructive: true, fillsWidth: true, action: actions.deleteAllPast)
                    }
                }
            }
        }
    }

    private func heading(_ day: RoomPastDay) -> some View {
        HStack {
            Text(day.title).font(.rooms(.small, .semibold)).roomsQuietWords()
                .accessibilityAddTraits(.isHeader)
                .frame(maxWidth: .infinity, alignment: .leading)
            more("More for \(day.title)") {
                [RoomsMenuRow(title: "Delete this day\u{2026}", destructive: true) { actions.deletePastDay(day.id) }]
            }
        }
        .padding(.top, RoomsSpace.x2)
        .padding(.trailing, RoomsSpace.x4)
    }

    private func row(_ question: RoomPastQuestion) -> some View {
        let line = RoomPastRules.line(question)
        let menu = { [RoomsMenuRow(title: "Delete\u{2026}", destructive: true) { actions.deletePastQuestion(question.id) }] }
        return VStack(alignment: .leading, spacing: RoomsSpace.x2) {
            Text(question.words).font(.rooms(.body, .semibold)).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: RoomsSpace.x2) {
                Text(line).font(.rooms(.small)).roomsQuietWords().lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                more("More for this question", rows: menu)
                if page.askedAgain.contains(question.id) {
                    Text("Asked").font(.rooms(.small, .semibold)).roomsQuietWords()
                } else if page.canAsk {
                    QuietButton("Ask again", size: .small, spoken: "Ask again: \(question.words)") { actions.askAgain(question.id) }
                }
            }
        }
        .padding(RoomsSpace.x4)
        .background(Brand.surface, in: RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous))
        .environment(\.roomsOnCard, false)
        .roomsContextMenu(name: "More for this question", rows: menu)
        .accessibilityElement(children: .contain)
    }

    private func more(_ name: String, rows: @escaping () -> [RoomsMenuRow]) -> some View {
        RoomsMenuButton(name: name, rows: rows) {
            RoomsIcon(RoomsSymbol.more, small: true).contentShape(Rectangle())
        }
        .opacity(0.45)
        .accessibilityLabel(name)
    }
}
