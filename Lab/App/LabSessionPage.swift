//
//  LabSessionPage.swift
//
//  One session (docs/specs/lab.md R30): its devices and tasks, "Open control room", and the takes recorded in it, each with
//  Play (the multi-track player). Opened from the Sessions list; a new session goes straight to its control room.
//
import SwiftUI

struct LabSessionPage: View {
    @ObservedObject var model: LabModel
    let session: LabSessionSummary
    @State private var takes: [String] = []
    @State private var file: LabSessionFile?
    @State private var playing: String?

    var body: some View {
        Group {
            if let playing, let file, let player = model.playerModel(session: session, file: file, take: playing) {
                LabPlayerView(player: player) { self.playing = nil }
            } else { page }
        }
        .onAppear(perform: reload)
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Button { model.openSession = nil } label: { Label("Sessions", systemImage: "chevron.left") }
                    .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(Brand.link)
                LabPageHeader(eyebrow: "Session", title: session.title) {
                    Button("Open control room") { model.openControlRoom(session) }
                        .buttonStyle(.borderedProminent).tint(Brand.buttonFill)
                }
                Text("\(session.createdAt.formatted(date: .abbreviated, time: .shortened)) \u{00B7} \(LabSessionRules.detail(session))")
                    .font(.callout).foregroundStyle(.secondary)
                if let file {
                    section("Devices") {
                        ForEach(file.devices) { d in
                            HStack { Text(d.name); Spacer(); Text(d.profile.title).foregroundStyle(.secondary) }
                                .font(.system(size: 13)).padding(.horizontal, 12).padding(.vertical, 8)
                            if d.id != file.devices.last?.id { Divider() }
                        }
                    }
                    if !file.tasks.isEmpty {
                        section("Tasks") {
                            ForEach(file.tasks) { t in
                                Text(t.title).font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 12).padding(.vertical, 8)
                                if t.id != file.tasks.last?.id { Divider() }
                            }
                        }
                    }
                }
                section("Takes") {
                    if takes.isEmpty {
                        Text("No takes yet. Open the control room and press Record.").font(.callout).foregroundStyle(.secondary)
                            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(takes, id: \.self) { take in
                        HStack {
                            Text(take).font(.system(size: 13, weight: .semibold))
                            Spacer()
                            Button("Play") { playing = take }
                        }
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        if take != takes.last { Divider() }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: @escaping () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.system(size: 11, weight: .semibold, design: .monospaced)).tracking(0.88).foregroundStyle(Brand.text)
            LabListBox(content: content)
        }
    }

    private func reload() {
        file = model.sessionFile(session)
        takes = model.takeNames(session)
    }
}
