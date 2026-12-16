//
//  QuestionRow.swift
//  Greenroom
//
//  One audience question as a row with its buttons (docs/specs/stage-mode.md S9.4). The Screen pop-out's Questions
//  section and the Stage console's Questions card both draw this row; which buttons it offers is `QuestionsRules.actions`.
//
import SwiftUI

struct QuestionRow: View {
    let question: AudienceQuestion
    let perform: (QuestionAction) -> Void
    /// Sends a private reply (S9.11); nil hides the Reply button (a surface that cannot reply).
    var reply: ((String) -> Void)? = nil
    /// Vote counts show only while everyone sees all questions (`QuestionsRules.listView`).
    var showsVotes = true
    @State private var replying = false
    @State private var draft = ""

    var body: some View {
        let q = question
        let on = q.status == .shown
        return VStack(alignment: .leading, spacing: 4) {
            Text(q.text).font(.system(size: 12)).lineLimit(4).fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(q.status == .answered ? .secondary : .primary)
            let meta = [QuestionsRules.listName(q).isEmpty ? nil : QuestionsRules.listName(q),
                        showsVotes ? "\(q.votes) \(q.votes == 1 ? "vote" : "votes")" : nil]
                .compactMap { $0 }.joined(separator: " \u{00B7} ")
            if !meta.isEmpty {
                Text(meta).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
            }
            HStack(spacing: 6) {
                let split = QuestionsRules.rowActions(for: q.status)
                Spacer(minLength: 0)
                if let main = split.primary {
                    Button(main.title) { perform(main) }.controlSize(.small)
                }
                if reply != nil {
                    Button(q.reply.isEmpty ? QuestionsRules.replyTitle : QuestionsRules.editReplyTitle) {
                        draft = q.reply; replying.toggle()
                    }.controlSize(.small).help(QuestionsRules.replyHelp)
                }
                if !split.menu.isEmpty {
                    Menu {
                        ForEach(split.menu, id: \.self) { action in
                            Button(action.title, role: action == .remove ? .destructive : nil) { perform(action) }
                        }
                    } label: { Image(systemName: "ellipsis") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .controlSize(.small).help("More").accessibilityLabel("More actions")
                }
            }
            if !q.reply.isEmpty, !replying {
                Text(QuestionsRules.repliedLine(q.reply)).font(.system(size: 11)).foregroundStyle(.secondary)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
            if replying, let reply {
                TextField(QuestionsRules.replyPlaceholder, text: $draft)
                    .textFieldStyle(.roundedBorder).font(.system(size: 12))
                    .onChange(of: draft) { _, new in
                        if new.count > QuestionsRules.maxReplyLength { draft = String(new.prefix(QuestionsRules.maxReplyLength)) }
                    }
                    .onSubmit { reply(draft); replying = false }
                    .help(QuestionsRules.replyHelp)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(on ? Brand.green.opacity(0.18) : Color.primary.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(on ? Brand.green : .clear, lineWidth: 1))
        .accessibilityElement(children: .contain)
    }
}
