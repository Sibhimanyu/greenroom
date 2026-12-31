//
//  RoomAssistantLine.swift
//  Greenroom Rooms
//
//  The small line beside the "Describe it" box: who is understanding, on whose account, a quiet sign while it thinks,
//  and our own menu to change it. With none found it only says "On this Mac".
//

import SwiftUI

struct RoomAssistantLine: View {
    let models: [RoomAssistantModel]
    /// The voice that checks once they stop, if there is one.
    var second: RoomAssistantModel? = nil
    let choice: RoomAssistantChoice
    let thinking: Bool
    let choose: (RoomAssistantChoice) -> Void

    private var text: String {
        guard let model = models.first(where: { $0.kind == choice.kind }) else {
            return RoomAssistantRules.noneLine
        }
        return RoomAssistantRules.line(model, second)
    }

    var body: some View {
        HStack(spacing: 6) {
            if thinking {
                ProgressView().controlSize(.mini).accessibilityLabel("Thinking")
            }
            if models.isEmpty {
                label
            } else {
                RoomsMenuButton(name: text, header: [RoomAssistantRules.sentLine], rows: rows) {
                    HStack(spacing: 4) {
                        label
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Brand.muted)
                    }
                    .contentShape(Rectangle())
                }
            }
        }
    }

    private var label: some View {
        Text(text).font(.rooms(.small, .medium)).foregroundStyle(Brand.muted).lineLimit(1)
    }

    private func rows() -> [RoomsMenuRow] {
        let both = Set(models.map(\.kind)).isSuperset(of: [.claude, .codex])
        return models.flatMap { model -> [RoomsMenuRow] in
            if model.kind == .local { return [row(RoomAssistantRules.localName, .assistant(.local))] }
            guard both && model.kind == .claude else { return [row(model.name, .assistant(model.kind))] }
            return [row(RoomAssistantRules.checkedName, .assistant(.claude)), row(RoomAssistantRules.claudeOnlyName, .claudeOnly)]
        } + [RoomsMenuRow(title: RoomAssistantRules.onThisMacName, isChosen: choice == .onThisMac, startsGroup: true) {
            choose(.onThisMac)
        }]
    }

    private func row(_ title: String, _ value: RoomAssistantChoice) -> RoomsMenuRow {
        RoomsMenuRow(title: title, isChosen: choice == value) { choose(value) }
    }
}
