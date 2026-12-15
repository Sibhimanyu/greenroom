//
//  QuestionsPanel.swift
//  Greenroom
//
//  Stage mode's Questions section, under the Presentation section of the Screen pop-out (docs/specs/stage-mode.md S9.4):
//  the session code, the "Show join card" switch, the list (Top / New) and a few buttons per row. One question is on the
//  projector at a time. All decisions are in `QuestionsRules`; the network is `QuestionsService`.
//
import AppKit
import SwiftUI

struct QuestionsPanel: View {
    @ObservedObject private var service = QuestionsService.shared
    @State private var order: QuestionOrder = .top

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // DESIGN.md: anything sent to a hosted service reads amber (glyph `Brand.net`, small text `Brand.netText`).
            HStack(spacing: 5) {
                Image(systemName: "arrow.up.right.circle.fill").foregroundStyle(Brand.net).imageScale(.small)
                Text("Questions \u{00B7} hosted service, leaves this Mac")
                    .font(.system(size: 11)).foregroundStyle(Brand.netText)
            }
            .help("Questions and the session code go through a hosted service so phones on any network can reach them.")
            .accessibilityElement(children: .combine)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(service.code ?? "\u{2026}")
                    .font(.system(size: 22, weight: .bold, design: .monospaced)).tracking(2)
                    .textSelection(.enabled)
                    .accessibilityLabel(service.code.map { "Session code \($0)" } ?? "Starting")
                Spacer(minLength: 0)
                if let link = service.joinLink {
                    CopyButton("Copy link") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(link, forType: .string)
                    }
                }
                Button("New session") { service.newSession() }
                    .help("Closes this session and makes a new code. Questions so far are left behind.")
            }
            Text(QuestionsRules.joinHint(code: service.code))
                .font(.system(size: 11)).foregroundStyle(.secondary)
            HomeTileToggleRow(title: "Show join card", isOn: $service.showJoinCard,
                              help: "Puts the QR code and the code on the presenter\u{2019}s screen and in the recording.")
            if let problem = service.problem {
                Text(problem).font(.system(size: 11)).foregroundStyle(Brand.netText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Picker("Order", selection: $order) {
                    ForEach(QuestionOrder.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 120)
                Spacer(minLength: 0)
                if service.shown != nil {
                    Button("Clear") { service.clear() }.help("Takes the question off the screen.")
                }
            }
            let rows = QuestionsRules.ordered(service.questions, by: order)
            if rows.isEmpty {
                Text(QuestionsRules.emptyListText).font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(rows) { row($0) }
                    }
                }
                .frame(maxHeight: 280)
            }
        }
    }

    private func row(_ q: AudienceQuestion) -> some View {
        let on = q.status == .shown
        return VStack(alignment: .leading, spacing: 4) {
            Text(q.text).font(.system(size: 12)).lineLimit(4).fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(q.status == .answered ? .secondary : .primary)
            HStack(spacing: 6) {
                Text([q.name.isEmpty ? nil : q.name, "\(q.votes) \(q.votes == 1 ? "vote" : "votes")"].compactMap { $0 }.joined(separator: " \u{00B7} "))
                    .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 4)
                ForEach(QuestionsRules.actions(for: q.status), id: \.self) { action in
                    Button(action.title) { service.perform(action, on: q.id) }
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
