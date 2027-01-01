//
//  LabSessionPage.swift
//
//  The page of a session on this Mac (docs/specs/lab-web.md LW10; docs/specs/lab.md R30): the newest take plays in
//  `LabWatchView`. A session with several takes gets a take menu in the header, which also searches, shares, renames the
//  session or take, and holds the rest: upload, show in Finder, export (report, zip, log or a clip), and deleting, which
//  says from where (this Mac's Trash, with Undo; or WorkDrive, which asks first). A session with no take says so.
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
    @State private var tab: LabWatchTab = .notes
    @State private var big = false
    @State private var deleting = false
    @State private var exportMessage: String?
    @State private var writingReport = false
    @State private var query = ""
    @State private var renaming: Renaming?
    @State private var typedName = ""

    private enum Renaming: String, Identifiable { case session, take; var id: String { rawValue } }

    var body: some View {
        let recording = model.recordingRows().first { $0.local?.folderName == session.folderName }
        VStack(spacing: 0) {
            if !big, let recording { header(recording) }
            if !big { LabSessionCloudStrip(cloud: model.cloud, folder: model.sessionFolder(session), title: session.title, hasTakes: !takes.isEmpty) }
            if let player { LabWatchView(player: player, tab: $tab, big: $big, back: close) }
            else { empty }
        }
        .onChange(of: query) { _, new in
            player?.search = new
            if !new.isEmpty, tab == .heatmap { tab = .notes }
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
        .sheet(isPresented: $deleting) {
            LabAskDialog(title: LabRecordingsRules.deleteFromWorkDriveTitle(session.title),
                         message: LabRecordingsRules.deleteFromWorkDriveWords(alsoOnThisMac: true), confirm: "Delete", destructive: true,
                         cancel: { deleting = false }) {
                deleting = false
                if let recording { model.deleteFromWorkDrive(recording) }
            }
        }
    }

    private func header(_ recording: LabRecording) -> some View {
        var line = LabRecordingsRules.playerLine(recording, now: Date())
        if takes.count > 1, let take { line = takeTitle(take) + " \u{00B7} " + line }
        return LabPlayerHeader(title: session.title, line: line, back: close) {
            if takes.count > 1 {
                LabMenuButton(name: "Take", rows: {
                    takes.map { name in .choice(takeTitle(name), id: name, chosen: name == take) { take = name } }
                }) { LabMenuLabel(title: take.map(takeTitle) ?? "Take", symbol: "film.stack") }
                    .buttonStyle(.labPill(.quiet, .large)).fixedSize().help("Which take to watch").accessibilityLabel("Take")
            }
            if writingReport {
                ProgressView().controlSize(.small).help("Writing the report").accessibilityLabel("Writing the report")
            }
            LabToolbarSearch(text: $query, prompt: "Search notes and words", label: "Search notes and words")
            if model.canShare(recording) {
                Button { player?.player.pause(); model.share(recording) } label: { LabIconLabel(title: "Share", symbol: "square.and.arrow.up") }
                    .buttonStyle(.labPill(.main, .large)).help("Share with people")
            }
            LabMenuButton(name: "Rename", rows: {
                var rows = [LabMenuRow("Rename Session\u{2026}") { typedName = session.title; renaming = .session },
                            LabMenuRow("Rename Take\u{2026}") { typedName = take.map(takeTitle) ?? ""; renaming = .take }]
                rows[1].off = take == nil
                return rows
            }) { Text("Rename") }
                .buttonStyle(.labPill(.quiet, .large)).fixedSize().help("Rename the session or this take")
            LabMenuButton(name: "More", rows: { moreRows(recording) }) { Image(systemName: "ellipsis").labIcon(15, .semibold) }
                .buttonStyle(.labPill(.quiet, .large, round: true)).fixedSize().help("More").accessibilityLabel("More")
        }
    }

    private func moreRows(_ recording: LabRecording) -> [LabMenuRow] {
        var clip = LabMenuRow("Clip of This Moment\u{2026}", unavailable: player?.clipBlockReason) {
            player.map { $0.saveClip(aroundMs: $0.currentMs) }
        }
        clip.off = player == nil
        var report = LabMenuRow("Report\u{2026}") { exportReport() }
        report.off = writingReport
        let export = [clip, LabMenuRow("Event Log (CSV or JSON)\u{2026}") { exportLog() }, LabMenuRow("Whole Session (zip)\u{2026}") { export() }, report]
        var common = model.commonItems(recording) { player?.player.pause(); deleting = true }
        common.insert([LabMenuRow("Show in Finder") { model.showInFinder(session) }], at: 0)
        return LabMenuRules.groups([export, model.uploadItems(recording)] + common)
    }

    private func close() {
        if big, let window = NSApp.keyWindow, window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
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
