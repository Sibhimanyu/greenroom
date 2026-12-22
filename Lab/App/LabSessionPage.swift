//
//  LabSessionPage.swift
//
//  One session, as the watch page (docs/specs/lab-ux.md, "The session page"; docs/specs/lab.md R30): the newest take plays
//  in `LabWatchView` (switcher, picture, transport, lanes, inspector). A session with several takes gets a take menu in the
//  toolbar. The toolbar also has Open Control Room, Show in Finder, Export (a zip) and Delete (to the Trash, with Undo on
//  the Sessions page). A session with no take yet says so and offers the control room.
//
import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct LabSessionPage: View {
    @ObservedObject var model: LabModel
    let session: LabSessionSummary
    @State private var takes: [String] = []
    @State private var file: LabSessionFile?
    @State private var take: String?
    @State private var player: LabPlayerModel?
    @State private var tab: LabWatchTab = .moments
    @State private var exportMessage: String?

    var body: some View {
        Group {
            if let player { LabWatchView(player: player, tab: $tab) }
            else { empty }
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button { player?.player.pause(); model.openSession = nil } label: { Label("Sessions", systemImage: "chevron.left") }
                    .help("Back to all sessions").accessibilityLabel("Back to Sessions")
            }
            if takes.count > 1 {
                ToolbarItem(placement: .automatic) {
                    Menu {
                        ForEach(takes, id: \.self) { name in
                            Button { take = name } label: { if name == take { Label(name, systemImage: "checkmark") } else { Text(name) } }
                        }
                    } label: { Text(take ?? "Take") }
                        .help("Which take to watch").accessibilityLabel("Take")
                }
            }
            ToolbarItemGroup(placement: .automatic) {
                let why = model.openControlRoomBlockReason(session)
                Button { model.openControlRoom(session) } label: { Label("Open Control Room", systemImage: "dot.radiowaves.left.and.right") }
                    .unavailable(because: why).help(why ?? "Open this session's control room to record another take")
                Button { model.showInFinder(session) } label: { Label("Show in Finder", systemImage: "folder") }.help("Show in Finder")
                Button { export() } label: { Label("Export", systemImage: "square.and.arrow.up") }.help("Save the session as a zip")
                Button { player?.player.pause(); model.trash(session) } label: { Label("Delete", systemImage: "trash") }
                    .help("Move this session to the Trash. You can undo it.")
            }
        }
        .navigationSubtitle(session.title + (take.map { " \u{00B7} \($0)" } ?? ""))
        .onAppear(perform: reload)
        .onChange(of: take) { _, _ in if model.previewPlayer == nil { openTake() } }
        .onDisappear { player?.player.pause() }
        .alert("Export", isPresented: Binding(get: { exportMessage != nil }, set: { if !$0 { exportMessage = nil } })) {
            Button("OK") { exportMessage = nil }
        } message: { Text(exportMessage ?? "") }
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Image(systemName: "film").font(.system(size: 30)).foregroundStyle(.tertiary)
            Text("No takes yet").font(.system(size: 15, weight: .bold))
            Text("Open the control room and press Record. The take shows up here to watch.").font(.callout).foregroundStyle(.secondary)
            let why = model.openControlRoomBlockReason(session)
            Button("Open Control Room") { model.openControlRoom(session) }
                .buttonStyle(.borderedProminent).tint(Brand.buttonFill).unavailable(because: why)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func reload() {
        if let preview = model.previewPlayer { player = preview; take = preview.takeName; takes = [preview.takeName]; return }
        file = model.sessionFile(session)
        takes = model.takeNames(session)
        if take == nil || !takes.contains(take ?? "") { take = takes.last }
        openTake()
    }

    private func openTake() {
        guard let take, let file else { player = nil; return }
        player?.player.pause()
        player = model.playerModel(session: session, file: file, take: take)
    }

    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.zip]
        panel.nameFieldStringValue = session.title + ".zip"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { exportMessage = await model.export(session, to: url).map { $0 } }
    }
}
