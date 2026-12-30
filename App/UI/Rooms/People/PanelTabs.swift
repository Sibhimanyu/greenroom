//
//  PanelTabs.swift
//  Greenroom Rooms
//
//  The Questions and Feedback tabs (Chat is in Chat/). Plain rows of their own: the app's question views take the
//  engine's types.
//

import SwiftUI

/// Words with a hairline above all but the first.
private struct PanelLine<Under: View>: View {
    let text: String
    var isFirst: Bool
    @ViewBuilder var under: Under

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(text).fixedSize(horizontal: false, vertical: true)
            under
        }
        .padding(.vertical, 13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) {
            if !isFirst { Rectangle().fill(Brand.line).frame(height: 1) }
        }
    }
}

private struct PanelByline: View {
    let text: String
    var body: some View {
        Text(text).font(.rooms(.small)).roomsQuietWords()
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The quiet one-line field along the panel's bottom. Return sends and empties it.
private struct PanelLineField: View {
    let placeholder: String
    let send: (String) -> Void
    @State private var text: String

    init(placeholder: String, initial: String = "", send: @escaping (String) -> Void) {
        self.placeholder = placeholder
        self.send = send
        _text = State(initialValue: initial)
    }

    var body: some View {
        // The placeholder is drawn here so a render shows it, as in RoomsField.
        ZStack(alignment: .leading) {
            if text.isEmpty { Text(placeholder).foregroundStyle(Brand.muted).accessibilityHidden(true) }
            TextField("", text: $text)
                .textFieldStyle(.plain)
                .onSubmit {
                    let line = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !line.isEmpty { send(line) }
                    text = ""
                }
                .accessibilityLabel(placeholder)
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .background(Brand.surface, in: Capsule())
    }
}

struct FeedbackTab: View {
    let model: RoomModel
    let actions: RoomActions
    @State private var editing: String?

    var body: some View {
        PanelPage {
            ForEach(model.feedback) { line in
                PanelLine(text: line.text, isFirst: line.id == model.feedback.first?.id) { under(line) }
                    .roomsContextMenu(name: Self.more) { menu(line) }
                    .accessibilityElement(children: .contain)
            }
        } footer: {
            PanelFooter { footer }
        }
        .onAppear(perform: seen)
        .onChange(of: model.feedback.map(\.id)) { _, _ in seen() }
    }

    private static let more = "More for this feedback"

    private func seen() { actions.sawFeedback(model.feedback.map(\.id)) }

    @ViewBuilder private func under(_ line: RoomFeedbackLine) -> some View {
        if editing == line.id {
            PanelLineField(placeholder: "New words", initial: line.text) {
                editing = nil
                if $0 != line.text { actions.editFeedback(line.id, $0) }
            }
            .onExitCommand { editing = nil }
        } else {
            HStack(spacing: RoomsSpace.x2) {
                if !line.author.isEmpty {
                    RoomsFace(face: line.face, name: line.author,
                              fill: (line.mine ? RoomPersonColours.you : RoomPersonColours.shared.tint(for: line.author)).color,
                              size: 22, font: .system(size: 9, weight: .bold))
                }
                PanelByline(text: line.byline).frame(maxWidth: .infinity, alignment: .leading)
                if line.canChange {
                    RoomsMenuButton(name: Self.more, rows: { menu(line) }) {
                        RoomsIcon(RoomsSymbol.more, small: true).contentShape(Rectangle())
                    }
                    .opacity(0.45)
                    .accessibilityLabel(Self.more)
                }
            }
        }
    }

    private func menu(_ line: RoomFeedbackLine) -> [RoomsMenuRow] {
        guard line.canChange else { return [] }
        return [RoomsMenuRow(title: "Edit") { editing = line.id },
                RoomsMenuRow(title: "Delete") { actions.deleteFeedback(line.id) }]
    }

    /// The box while something records; else why there is none.
    @ViewBuilder private var footer: some View {
        if let notice = model.feedbackNotice {
            VStack(alignment: .leading, spacing: 4) {
                Text(notice.title).font(.rooms(.body, .semibold))
                if let text = notice.text { Text(text).font(.rooms(.small)).roomsQuietWords() }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            PanelLineField(placeholder: "Write feedback on this moment", send: actions.leaveNote)
        }
    }
}

/// The questions card: a list by votes, one button each. Show puts it on the picture, Done takes it off.
struct QuestionsTab: View {
    let model: RoomModel
    let actions: RoomActions

    var body: some View {
        PanelPage {
            if let why = model.questionsSignIn {
                said(why)
                MainButton("Sign in", fillsWidth: true, action: actions.signIn).padding(.top, RoomsSpace.x3)
            } else if !model.room.questionsOn {
                // Only this button turns them on.
                said("Questions are off. Turn them on and people can ask from their phones" + (model.questionsAnytime ? "." : " while you record."))
                MainButton("Turn on questions", fillsWidth: true, action: actions.toggleQuestions)
                    .padding(.top, RoomsSpace.x3)
            } else {
                if let problem = model.questionsProblem {
                    // Alone: nothing beside it promises that people can ask.
                    RoomsBox(text: problem) {
                        QuietButton("Try again", size: .small, action: actions.retryServices)
                    }
                    .padding(.bottom, RoomsSpace.x3)
                } else if !model.isRecording && !model.questionsTaken {
                    said(model.questionsNotYetWords)
                } else if model.isRecording {
                    if model.questions.contains(where: { $0.votes > 0 }) { said("\(votes) so far.") }
                } else if !model.questions.isEmpty {
                    said(RoomPeopleRules.questionsNotSaved)
                }
                if model.questionsProblem == nil, let note = model.questionsNote {
                    if let link = model.questionsLink { AskCode(link: link, words: note, large: model.questions.isEmpty, copy: actions.copyQuestionsLink) }
                    else { said(note) }
                }
                if let on = model.audience?.joinCard {
                    QuietButton(RoomKeyRules.joinCardWords(on), icon: RoomsSymbol.code, fillsWidth: true) { actions.audience.setJoinCard(!on) }
                        .padding(.top, RoomsSpace.x3)
                    if let by = model.audience?.joinCardBy { said(by).padding(.top, RoomsSpace.x2) }
                }
                if let clash = model.questionsClash { RoomsBox(text: clash).padding(.top, RoomsSpace.x3) }
                if model.isRecording || model.questionsTaken {
                    RoomsLazyRows(alignment: .center, spacing: RoomsSpace.x2) {
                        ForEach(RoomKeyRules.panelOrder(model.questions)) { QuestionCardRow(question: $0, actions: actions,
                                                                             onAudience: model.audience?.isOn == true && model.audience?.questionIsUp == true) }
                    }
                    .padding(.top, RoomsSpace.x3)
                }
            }
            // Only once there is one.
            if model.hasPastQuestions {
                Button { actions.openPastQuestions(model.room.id) } label: {
                    Text(RoomPastRules.title).font(.rooms(.body)).roomsQuietWords()
                        .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, RoomsSpace.x2)
            }
        } footer: {
            if model.room.questionsOn {
                VStack(spacing: RoomsSpace.x2) {
                    // Only while people can ask; until then the words above stand.
                    if model.questionsSignIn == nil && model.questionsLink != nil {
                        PanelAskBox(draft: model.askDraft, send: actions.addQuestion).padding(.horizontal, RoomsSpace.x3)
                    }
                    Button("Turn questions off", action: actions.toggleQuestions)
                        .buttonStyle(.plain)
                        .font(.rooms(.body, .semibold))
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                }
            }
        }
    }

    private var votes: String {
        let total = model.questions.reduce(0) { $0 + $1.votes }
        return RoomsWords.count(total, "vote")
    }

    private func said(_ text: String) -> some View {
        Text(text).font(.rooms(.small)).roomsQuietWords()
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The code people scan to ask: large while nobody has asked, small above the questions after that.
private struct AskCode: View {
    let link: String
    let words: String
    let large: Bool
    let copy: () -> Void
    @State private var copied = false

    var body: some View {
        let arranged = large ? AnyLayout(VStackLayout(spacing: RoomsSpace.x4)) : AnyLayout(HStackLayout(spacing: RoomsSpace.x3))
        arranged {
            // Black on white with a white edge, so every phone reads it.
            RoomsCodeImage(link: link, side: large ? 200 : 84)
                .padding(large ? RoomsSpace.x3 : 6)
                .background(.white, in: RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous))
            VStack(alignment: large ? .center : .leading, spacing: RoomsSpace.x2) {
                Text(words).font(.rooms(.small)).roomsQuietWords()
                    .multilineTextAlignment(large ? .center : .leading)
                    .fixedSize(horizontal: false, vertical: true)
                QuietButton(copied ? "Copied" : "Copy link", size: .small) { copy(); copied = true }
            }
        }
        .frame(maxWidth: .infinity, alignment: large ? .center : .leading)
        .padding(.top, large ? RoomsSpace.x3 : RoomsSpace.x2)
        .onChange(of: link) { copied = false }
    }
}

/// One question; deep green while it is on the picture. The rest of what can be done is in its menu.
private struct QuestionCardRow: View {
    let question: RoomQuestionLine
    let actions: RoomActions
    var onAudience = false
    @State private var hovered = false

    var body: some View {
        let on = question.isOnScreen
        VStack(alignment: .leading, spacing: RoomsSpace.x3) {
            Text(question.text).font(.rooms(.body, .semibold)).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: RoomsSpace.x2) {
                Text(question.teamLine)
                    .font(.rooms(.small)).opacity(0.75).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                RoomsMenuButton(name: "More for this question", rows: { menu }) {
                    RoomsIcon(RoomsSymbol.more, small: true).contentShape(Rectangle())
                }
                    // Faint rather than gone, so the keyboard and VoiceOver reach it (W-storage, step 20 C).
                    .opacity(hovered ? 1 : 0.45)
                    .accessibilityLabel("More for this question")
                Button(on ? (onAudience ? "Take off the screen" : "Done") : "Show") { if on { actions.takeDown() } else { actions.putOnScreen(question.id) } }
                    .buttonStyle(.plain)
                    .font(.rooms(.small, .semibold))
                    .foregroundStyle(Brand.ink)
                    .padding(.horizontal, 16)
                    .frame(height: 34)
                    .background(on ? Brand.surface : Brand.quiet, in: Capsule())
                    .contentShape(Capsule())
                    .accessibilityLabel(on ? "Done with: \(question.text)" : "Show: \(question.text)")
            }
        }
        .padding(RoomsSpace.x4)
        .foregroundStyle(on ? Brand.onAct : Brand.ink)
        .background(on ? Brand.act : Brand.surface,
                    in: RoundedRectangle(cornerRadius: RoomsCorner.tile, style: .continuous))
        .onHover { hovered = $0 }
        .roomsContextMenu(name: "More for this question") { menu }
        .accessibilityElement(children: .contain)
    }

    private var menu: [RoomsMenuRow] {
        var rows: [RoomsMenuRow] = []
        rows.append(RoomsMenuRow(title: "Mark answered") { actions.markAnswered(question.id) })
        rows.append(RoomsMenuRow(title: "Hide") { actions.hideQuestion(question.id) })
        return rows
    }
}
