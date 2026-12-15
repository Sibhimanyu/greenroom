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

    var body: some View {
        let q = question
        let on = q.status == .shown
        return VStack(alignment: .leading, spacing: 4) {
            Text(q.text).font(.system(size: 12)).lineLimit(4).fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(q.status == .answered ? .secondary : .primary)
            HStack(spacing: 6) {
                Text([q.name.isEmpty ? nil : q.name, "\(q.votes) \(q.votes == 1 ? "vote" : "votes")"].compactMap { $0 }.joined(separator: " \u{00B7} "))
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 4)
                ForEach(QuestionsRules.actions(for: q.status), id: \.self) { action in
                    Button(action.title) { perform(action) }
                        .controlSize(.small)
                }
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(on ? Brand.green.opacity(0.18) : Color.primary.opacity(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(on ? Brand.green : .clear, lineWidth: 1))
        .accessibilityElement(children: .contain)
    }
}
