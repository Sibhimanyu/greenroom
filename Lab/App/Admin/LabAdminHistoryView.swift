//
//  LabAdminHistoryView.swift
//
//  What admins did, newest first, a day at a time.
//
import SwiftUI

struct LabAdminHistoryView: View {
    @ObservedObject var model: LabAdminModel

    private struct Day: Identifiable {
        let id: LabMs
        var items: [(Int, LabAdminHistoryItem)]
    }

    private var days: [Day] {
        var days: [Day] = []
        for (i, item) in model.history.enumerated() {
            let day = LabAdminRules.dayStart(item.at)
            if days.last?.id == day { days[days.count - 1].items.append((i, item)) }
            else { days.append(Day(id: day, items: [(i, item)])) }
        }
        return days
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            LabAdminHead(title: "History")
            if model.history.isEmpty {
                LabAdminEmpty(symbol: "clock", title: "Nothing yet", text: "What admins do in this lab is listed here.")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(days) { day in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(LabAdminRules.historyDay(day.id, now: model.now()))
                                    .font(.lab(.small, .semibold)).padding(.horizontal, 4).accessibilityAddTraits(.isHeader)
                                ForEach(day.items, id: \.0) { row($0.1) }
                            }
                        }
                        if model.historyNext != nil {
                            Button("Show older") { Task { await model.older() } }
                                .buttonStyle(.labPill(.quiet, .medium))
                                .disabled(model.busy)
                                .frame(maxWidth: .infinity)
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
    }

    private func row(_ item: LabAdminHistoryItem) -> some View {
        let who = item.who ?? ""
        let name = who.isEmpty ? "" : model.name(of: who)
        let said = (name.isEmpty ? "" : " ") + LabAdminRules.history(item)
        return HStack(spacing: 12) {
            Text(LabAdminRules.time(item.at)).font(.lab(.small)).foregroundStyle(LabColor.muted).frame(width: 64, alignment: .leading)
            if who.isEmpty { Color.clear.frame(width: 28, height: 28) } else { LabAdminAvatar(name: name, email: who, size: 28) }
            (Text(name).font(.lab(.body, .semibold)) + Text(said + (said.hasSuffix(".") ? "" : ".")))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 7)
        .background(LabColor.quiet, in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }
}
