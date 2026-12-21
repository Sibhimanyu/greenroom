//
//  LabSessionsView.swift
//
//  Sessions: the folders found under ~/Documents/Greenroom Lab/, newest first, and New session.
//  Rows use the Sessions list's tile (`greenroomTile(role: .browse)`, App/UI/SessionsRow.swift)
//  and its title/subtitle type sizes.
//
import SwiftUI

struct LabSessionsView: View {
    @ObservedObject var model: LabModel
    @State private var settingUp = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                LabPageHeader(eyebrow: "02 \u{00B7} Past and planned", title: "Sessions") {
                    Button("New session\u{2026}") { settingUp = true }
                        .buttonStyle(.borderedProminent).tint(Brand.buttonFill)
                }
                if model.sessions.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("No sessions yet").font(.system(size: 15, weight: .bold))
                        Text("A session is a set of devices, a task list and the network each device starts on. Its folder is made in Documents/\(LabIdentity.folderName).")
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    VStack(spacing: 2) {
                        ForEach(model.sessions) { session in
                            Button { model.openSession = session } label: { row(session) }
                                .greenroomTile(role: .browse, radius: 12)
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .sheet(isPresented: $settingUp) {
            LabSessionSetupSheet(model: model, hub: model.hub) { settingUp = false }
        }
    }

    private func row(_ s: LabSessionSummary) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(s.title).font(.system(size: 15, weight: .bold)).foregroundStyle(.primary).lineLimit(1).truncationMode(.middle)
                Text("\(s.createdAt.formatted(date: .abbreviated, time: .shortened)) \u{00B7} \(LabSessionRules.detail(s))")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}
