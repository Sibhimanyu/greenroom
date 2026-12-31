//
//  LabSessionPage.swift
//
//  One session, as the watch page (docs/specs/lab-ux.md, "The session page"; docs/specs/lab.md R30): the newest take plays
//  in `LabWatchView` (switcher, picture, transport, timeline, panel). A session with several takes gets a take menu in the
//  top bar. The top bar also searches the moments, renames the session or take, shows it in Finder, exports (report, zip, log or a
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

    private enum Renaming: String, Identifiable { case session, take; var id: String { rawValue } }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            LabSessionCloudStrip(cloud: model.cloud, folder: model.sessionFolder(session), title: session.title, hasTakes: !takes.isEmpty)
            if let player { LabWatchView(player: player, tab: $tab, back: close) }
            else { empty }
        }
        .onChange(of: query) { _, new in
            player?.search = new
            if !new.isEmpty, tab != .transcript { tab = .moments }
        }
        .navigationSubtitle(session.title + (take.map { " \u{00B7} \(takeTitle($0))" } ?? ""))
        .onAppear(perform: reload)
        .onChange(of: take) { _, _ in if model.previewPlayer == nil { openTake() } }
        .onDisappear { player?.player.pause(); player?.screens.close() }
        .sheet(isPresented: Binding(get: { exportMessage != nil }, set: { if !$0 { exportMessage = nil } })) {
            LabMessageDialog(title: "Export", message: exportMessage ?? "") { exportMessage = nil }
        }
        .sheet(item: $renaming) { which in
            LabDialog(title: which == .take ? "Rename take" : "Rename session") {
                TextField("Name", text: $typedName).textFieldStyle(.lab(height: 44)).onSubmit(rename).accessibilityLabel("Name")
            } buttons: {
                Spacer()
                Button("Cancel") { renaming = nil }.buttonStyle(.labPill()).keyboardShortcut(.cancelAction)
                Button("Rename", action: rename).buttonStyle(.labPill(.main)).keyboardShortcut(.defaultAction)
            }
        }
    }

    /// Back and the session's name, Machines | Sessions (with the recording, while one runs), then what can be done with
    /// this session.
    private var topBar: some View {
        LabTopBar {
            Button(action: close) { Label("Sessions", systemImage: "chevron.left").labelStyle(.iconOnly).labIcon(15, .semibold) }
                .buttonStyle(.labPill(.quiet, .large, round: true))
                .keyboardShortcut(LabShortcuts.backToSessions.keyboard)
                .help("Back to all sessions (Esc)").accessibilityLabel("Back to Sessions")
            VStack(alignment: .leading, spacing: 0) {
                Text(session.title).font(.lab(.title, .semibold)).lineLimit(1).accessibilityAddTraits(.isHeader)
                if let take { Text(takeTitle(take)).font(.lab(.caption)).foregroundStyle(LabColor.muted).lineLimit(1) }
            }
            .help(session.title)
        } center: {
            LabPageSwitcher(model: model)
        } trailing: {
            LabRecordingControls(model: model, fleet: model.fleet)
            if takes.count > 1 {
                LabMenuButton(name: "Take", rows: {
                    takes.map { name in .choice(takeTitle(name), id: name, chosen: name == take) { take = name } }
                }) { LabMenuLabel(title: take.map(takeTitle) ?? "Take", symbol: "film.stack") }
                    .buttonStyle(.labPill(.quiet, .large)).fixedSize().help("Which take to watch").accessibilityLabel("Take")
            }
            if writingReport {
                ProgressView().controlSize(.small).help("Writing the report").accessibilityLabel("Writing the report")
            }
            HStack(spacing: 0) {
                LabMenuButton(name: "Rename", rows: {
                    var rows = [LabMenuRow("Rename Session\u{2026}") { typedName = session.title; renaming = .session },
                                LabMenuRow("Rename Take\u{2026}") { typedName = take.map(takeTitle) ?? ""; renaming = .take }]
                    rows[1].off = take == nil
                    return rows
                }) { LabToolLabel("Rename", "pencil") }
                    .help("Rename the session or this take")
                Button { model.showInFinder(session) } label: { LabToolLabel("Show in Finder", "folder") }.help("Show in Finder")
                Button { player?.player.pause(); model.trash(session) } label: { LabToolLabel("Delete", "trash") }
                    .help("Move this session to the Trash. You can undo it.")
            }
            .labToolGroup()
            LabMenuButton(name: "Export", rows: {
                var clip = LabMenuRow("Clip of This Moment\u{2026}", unavailable: player?.clipBlockReason) {
                    player.map { $0.saveClip(aroundMs: $0.currentMs) }
                }
                clip.off = player == nil
                var report = LabMenuRow("Report\u{2026}") { exportReport() }
                report.off = writingReport
                return LabMenuRules.groups([[clip, LabMenuRow("Event Log (CSV or JSON)\u{2026}") { exportLog() },
                                             LabMenuRow("Whole Session (zip)\u{2026}") { export() }], [report]])
            }) { LabMenuLabel(title: "Export", symbol: "square.and.arrow.up") }
                .buttonStyle(.labPill(.main, .large)).fixedSize().help("Save a report, a clip, the log or the whole session")
            LabToolbarSearch(text: $query, prompt: "Search moments and words", label: "Search moments and words")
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
            Image(systemName: "film").labIcon(30, .regular).foregroundStyle(LabColor.muted)
            Text("No takes").labHeading(.section)
            Text("Nothing was recorded in this session.").foregroundStyle(LabColor.muted)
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
