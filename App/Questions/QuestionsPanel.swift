//
//  QuestionsPanel.swift
//  Greenroom
//
//  Stage mode's Questions pop-out, its own dock button (StagePopouts.swift; docs/specs/stage-mode.md S9.4):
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
                    .accessibilityLabel(service.code.map { "Code \($0)" } ?? "Starting")
                Spacer(minLength: 0)
                if let link = service.joinLink {
                    CopyButton("Copy link") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(link, forType: .string)
                    }
                }
                if QuestionsRules.showsStartFresh(sessionStarted: service.sessionStarted) {
                    Button(QuestionsRules.startFreshTitle) { service.startFresh() }
                        .help(QuestionsRules.startFreshHelp)
                }
            }
            Text(service.code == nil ? QuestionsRules.joinHint(code: nil) : QuestionsRules.codeLine)
                .font(.system(size: 11)).foregroundStyle(.secondary)
            if QuestionsRules.showsStartFresh(sessionStarted: service.sessionStarted) {
                Text(QuestionsRules.startFreshHelp)
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            HomeTileToggleRow(title: "Show join card", isOn: $service.showJoinCard,
                              help: "Puts the QR code and the code on the presenter\u{2019}s screen and in the recording.")
            ForEach([service.joinCardByLine, service.shownByLine, service.slotNote].compactMap { $0 }, id: \.self) { line in
                Text(line).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if let problem = service.problem {
                Text(problem).font(.system(size: 11)).foregroundStyle(Brand.netText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !QuestionsRules.showsList(sessionStarted: service.sessionStarted) {
                // S14.7: the audience sees a waiting screen too; the list exists once Start Session opens the room.
                Text(QuestionsRules.waitingText).font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                list
            }
        }
    }

    @ViewBuilder private var list: some View {
        VStack(alignment: .leading, spacing: 8) {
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
                        ForEach(rows) { q in QuestionRow(question: q) { service.perform($0, on: q.id) } }
                    }
                }
                .frame(maxHeight: 280)
            }
        }
    }
}
