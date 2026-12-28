//
//  LabSessionPage.swift
//
//  One session, as the watch page (docs/specs/lab-ux.md, "The session page"; docs/specs/lab.md R30): the newest take plays
//  in `LabWatchView` (switcher, picture, transport, timeline, panel). A session with several takes gets a take menu in the
//  toolbar. The toolbar also searches the moments, renames the session or take, shows it in Finder, exports (report, zip, log or a
//  clip) and deletes (to the Trash, with Undo on the Sessions page). A session with no take says so.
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
    @State private var writingReport = false
    @State private var query = ""
    @State private var renaming: Renaming?
    @State private var typedName = ""

    private enum Renaming { case session, take }

    var body: some View {
        Group {
            if let player { LabWatchView(player: player, tab: $tab, back: close) }
            else { empty }
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button(action: close) { Label("Sessions", systemImage: "chevron.left") }
                    .keyboardShortcut(LabShortcuts.backToSessions.keyboard)
                    .help("Back to all sessions (Esc)").accessibilityLabel("Back to Sessions")
            }
            if takes.count > 1 {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        ForEach(takes, id: \.self) { name in
                            Button { take = name } label: { if name == take { Label(takeTitle(name), systemImage: "checkmark") } else { Text(takeTitle(name)) } }
                        }
                    } label: { Label(take.map(takeTitle) ?? "Take", systemImage: "film.stack").labelStyle(.titleAndIcon) }
                        .help("Which take to watch").accessibilityLabel("Take")
                }
            }
            if writingReport {
                ToolbarItem(placement: .primaryAction) {
                    ProgressView().controlSize(.small).help("Writing the report").accessibilityLabel("Writing the report")
                }
            }
            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    Button("Rename Session\u{2026}") { typedName = session.title; renaming = .session }
                    Button("Rename Take\u{2026}") { typedName = take.map(takeTitle) ?? ""; renaming = .take }.disabled(take == nil)
                } label: { Label("Rename", systemImage: "pencil") }
                    .help("Rename the session or this take")
                Button { model.showInFinder(session) } label: { Label("Show in Finder", systemImage: "folder") }.help("Show in Finder")
                Menu {
                    Button("Clip of This Moment\u{2026}") { player.map { $0.saveClip(aroundMs: $0.currentMs) } }.disabled(player?.clipBlockReason != nil || player == nil)
                    Button("Event Log (CSV or JSON)\u{2026}") { exportLog() }
                    Button("Whole Session (zip)\u{2026}") { export() }
                    Divider()
                    Button("Report\u{2026}") { exportReport() }.disabled(writingReport)
                } label: { Label("Export", systemImage: "square.and.arrow.up") }
                    .help("Save a report, a clip, the log or the whole session")
                Button { player?.player.pause(); model.trash(session) } label: { Label("Delete", systemImage: "trash") }
                    .help("Move this session to the Trash. You can undo it.")
            }
            if #available(macOS 26, *) { ToolbarSpacer(.fixed, placement: .primaryAction) }
            ToolbarItem(placement: .primaryAction) { LabToolbarSearch(text: $query, prompt: "Search moments and words", label: "Search moments and words") }
        }
        .onChange(of: query) { _, new in
            player?.search = new
            if !new.isEmpty, tab != .transcript { tab = .moments }
        }
        .navigationSubtitle(session.title + (take.map { " \u{00B7} \(takeTitle($0))" } ?? ""))
        .onAppear(perform: reload)
        .onChange(of: take) { _, _ in if model.previewPlayer == nil { openTake() } }
        .onDisappear { player?.player.pause(); player?.screens.close() }
        .alert("Export", isPresented: Binding(get: { exportMessage != nil }, set: { if !$0 { exportMessage = nil } })) {
            Button("OK") { exportMessage = nil }
        } message: { Text(exportMessage ?? "") }
        .alert(renaming == .take ? "Rename take" : "Rename session", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $typedName)
            Button("Rename", action: rename)
            Button("Cancel", role: .cancel) { renaming = nil }
        }
    }

    private func close() {
        player?.player.pause()
        model.openSession = nil
    }

    private func takeTitle(_ name: String) -> String { model.takeTitle(session, take: name) }

    private func rename() {
        if renaming == .session { model.rename(session, to: typedName) }
        else if let take { model.rename(session, take: take, to: typedName) }
        renaming = nil
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Image(systemName: "film").font(.system(size: 30)).foregroundStyle(.tertiary)
            Text("No takes").font(.system(size: 15, weight: .bold))
            Text("Nothing was recorded in this session.").font(.callout).foregroundStyle(.secondary)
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
        player?.screens.close()
        player = model.playerModel(session: session, file: file, take: take)
        player?.search = query
    }

    private func exportLog() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText, .json]
        panel.nameFieldStringValue = session.title + " log.csv"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        exportMessage = model.exportLog(session, to: url)
    }

    private func exportReport() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.html]
        panel.nameFieldStringValue = LabReportRules.fileName(title: session.title)
        panel.canCreateDirectories = true
        panel.message = "One file with notes, screen pictures, heatmaps and moments. Anyone with it can see the recorded screens."
        let open = NSButton(checkboxWithTitle: "Open in the browser when saved", target: nil, action: nil)
        open.state = .on
        open.sizeToFit()
        let box = NSView(frame: NSRect(x: 0, y: 0, width: open.frame.width + 32, height: open.frame.height + 16))
        open.setFrameOrigin(NSPoint(x: 16, y: 8))
        box.addSubview(open)
        panel.accessoryView = box
        guard panel.runModal() == .OK, let url = panel.url else { return }
        writingReport = true
        Task {
            let failure = await model.writeReport(session, to: url)
            writingReport = false
            if let failure { exportMessage = failure }
            else if open.state == .on { NSWorkspace.shared.open(url) }
            else { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        }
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

extension LabModel {
    /// Writes the report of every take to `destination`. nil when it was saved.
    func writeReport(_ session: LabSessionSummary, to destination: URL) async -> String? {
        let takes = takeNames(session).map { (name: $0, title: takeTitle(session, take: $0)) }
        let report = await LabReportCollect.collect(folder: sessionFolder(session), title: session.title, takes: takes)
        do {
            try Data(LabReportHTML.build(report).utf8).write(to: destination, options: .atomic)
            return nil
        } catch { return "The report could not be saved: \(error.localizedDescription)" }
    }
}
