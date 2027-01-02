//
//  LabRecordingPage.swift
//
//  One recording's page (docs/specs/lab-web.md LW10): the header every recording has, and the page of one that is only
//  in WorkDrive (or still on its way there): streamed, never downloaded. A session on this Mac is `LabSessionPage`.
//
import SwiftUI

/// Back, the name, when and where, and what can be done.
struct LabPlayerHeader<Actions: View>: View {
    let title: String
    let line: String
    let back: () -> Void
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(spacing: 10) {
            Button(action: back) { Label("Recordings", systemImage: "chevron.left").labelStyle(.iconOnly).labIcon(15, .semibold) }
                .buttonStyle(.labPill(.quiet, .large, round: true))
                .keyboardShortcut(LabShortcuts.backToSessions.keyboard)
                .help("Back to Recordings (Esc)").accessibilityLabel("Back to Recordings")
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.lab(.title, .semibold)).lineLimit(1).accessibilityAddTraits(.isHeader)
                Text(line).font(.lab(.caption)).foregroundStyle(LabColor.muted).lineLimit(1)
            }
            .help(title)
            Spacer(minLength: 8)
            actions
        }
        .padding(.horizontal, LabSpace.page).padding(.top, 2).padding(.bottom, 12)
    }
}

/// The dark stage of a recording that cannot be watched yet.
struct LabWaitingStage: View {
    let heading: String
    let words: String
    var percent: Int?
    var symbol = "arrow.up.circle"

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: symbol).labIcon(52, .regular).accessibilityHidden(true)
            Text(heading).labHeading(.section).monospacedDigit()
            if let percent { LabThinBar(value: Double(percent) / 100, track: LabColor.onAct.opacity(0.22)).frame(maxWidth: 420) }
            Text(words).foregroundStyle(LabColor.onAct.opacity(0.78)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 460)
        }
        .foregroundStyle(LabColor.onAct)
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LabColor.stageDark, in: RoundedRectangle(cornerRadius: LabRadius.card, style: .continuous))
    }
}

/// The sections of a recording that is still on its way.
struct LabWaitingSections: View {
    let parts: [LabCloudRecording.Part]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 6) {
                Text("Sections").font(.lab(.caption, .semibold)).foregroundStyle(LabColor.muted).padding(.horizontal, 4)
                ForEach(parts, id: \.from) { part in
                    HStack(spacing: 10) {
                        Text("\(part.n)").font(.lab(.small, .semibold)).monospacedDigit()
                        Text(part.name).font(.lab(.small)).lineLimit(2)
                        Spacer(minLength: 8)
                        Text(LabRecordingsRules.clock(seconds: Int(part.from))).font(.lab(.caption)).monospacedDigit().foregroundStyle(LabColor.muted)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(LabColor.surface, in: RoundedRectangle(cornerRadius: LabRadius.note, style: .continuous))
                }
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(LabColor.quiet, in: RoundedRectangle(cornerRadius: LabRadius.card, style: .continuous))
    }
}

struct LabCloudRecordingPage: View {
    @ObservedObject var model: LabModel
    let recording: LabRecording
    @ObservedObject private var store: LabRecordingsStore
    @State private var view: LabWebView?
    @State private var take: Int?
    @State private var player: LabPlayerModel?
    @State private var problem: String?
    @State private var tab = LabWatchTab.notes
    @State private var big = false
    @State private var query = ""
    @State private var renaming = false
    @State private var deleting = false

    init(model: LabModel, recording: LabRecording) {
        self.model = model
        self.recording = recording
        store = model.recordings
    }

    private var ready: Bool { recording.cloud?.ready == true }

    var body: some View {
        VStack(spacing: 0) {
            if !big { header }
            if !ready { waiting }
            else if let player { LabWatchView(player: player, tab: $tab, big: $big, back: close) }
            else { opening }
        }
        .onChange(of: query) { _, new in player?.search = new }
        .navigationSubtitle(recording.title)
        .task(id: ready) { if ready, view == nil { await openRecording() } }
        // While it is on its way, asked again until it can be watched.
        .task(id: recording.id) {
            while !Task.isCancelled, !ready {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                await store.load()
            }
        }
        .onDisappear { stop() }
        .sheet(isPresented: $renaming) {
            LabRenameDialog(title: "Rename recording", name: recording.title, cancel: { renaming = false }) { model.rename(recording, to: $0); renaming = false }
        }
        .sheet(isPresented: $deleting) {
            LabAskDialog(title: LabRecordingsRules.deleteFromWorkDriveTitle(recording.title),
                         message: LabRecordingsRules.deleteFromWorkDriveWords(alsoOnThisMac: false), confirm: "Delete", destructive: true,
                         cancel: { deleting = false }) { deleting = false; stop(); model.deleteFromWorkDrive(recording) }
        }
    }

    private var header: some View {
        LabPlayerHeader(title: recording.title, line: LabRecordingsRules.playerLine(recording, now: Date()), back: close) {
            if let view, view.takes.count > 1 {
                LabMenuButton(name: "Take", rows: {
                    view.takes.map { t in .choice(t.name, id: "\(t.no)", chosen: t.no == take) { Task { await show(view, take: t.no) } } }
                }) { LabMenuLabel(title: view.takes.first { $0.no == take }?.name ?? "Take", symbol: "film.stack") }
                    .buttonStyle(.labPill(.quiet, .large)).fixedSize().accessibilityLabel("Take")
            }
            if player != nil { LabToolbarSearch(text: $query, prompt: "Search notes and words", label: "Search notes and words") }
            if model.canShare(recording) {
                Button { player?.player.pause(); model.share(recording) } label: { LabIconLabel(title: "Share", symbol: "square.and.arrow.up") }
                    .buttonStyle(.labPill(.main, .large))
            }
            if recording.canRename {
                Button("Rename") { renaming = true }.buttonStyle(.labPill(.quiet, .large))
            }
            let more = LabMenuRules.groups(exportRows + model.commonItems(recording) { deleting = true })
            if !more.isEmpty {
                LabMenuButton(name: "More", rows: { LabMenuRules.groups(exportRows + model.commonItems(recording) { deleting = true }) }) {
                    Image(systemName: "ellipsis").labIcon(15, .semibold)
                }
                .buttonStyle(.labPill(.quiet, .large, round: true)).fixedSize().help("More").accessibilityLabel("More")
            }
        }
    }

    private var exportRows: [[LabMenuRow]] {
        guard let player else { return [] }
        return [[LabMenuRow("Save Clip of This Moment\u{2026}", unavailable: player.clipBlockReason) { player.saveClip(aroundMs: player.currentMs) }]]
    }

    private var waiting: some View {
        let words = LabRecordingsRules.waiting(recording)
        var percent: Int?
        if case .uploading(let p) = recording.place { percent = p }
        var symbol = "arrow.up.circle"
        if case .onLaptop = recording.place { symbol = "laptopcomputer" }
        if case .stopped = recording.place { symbol = "exclamationmark.triangle" }
        return HStack(spacing: 16) {
            LabWaitingStage(heading: words.heading, words: words.words, percent: percent, symbol: symbol)
            if let parts = recording.cloud?.parts, !parts.isEmpty { LabWaitingSections(parts: parts).frame(width: 300) }
        }
        .padding(.horizontal, LabSpace.page).padding(.bottom, 20)
    }

    @ViewBuilder private var opening: some View {
        VStack(spacing: 14) {
            if let problem {
                Image(systemName: "icloud.slash").labIcon(30, .regular).foregroundStyle(LabColor.muted)
                Text(problem).multilineTextAlignment(.center).frame(maxWidth: 420).fixedSize(horizontal: false, vertical: true)
                Button("Try Again") { Task { await openRecording() } }.buttonStyle(.labPill(.main))
            } else {
                ProgressView().controlSize(.small)
                Text("Opening\u{2026}").foregroundStyle(LabColor.muted)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func close() {
        if big { NSApp.keyWindow.map { if $0.styleMask.contains(.fullScreen) { $0.toggleFullScreen(nil) } } }
        stop()
        model.openCloud = nil
    }

    private func stop() { player?.player.pause(); player?.player.replaceCurrentItem(with: nil); player?.screens.close() }

    private var loader: LabCloudTakeLoader? {
        recording.cloud.map { LabCloudTakeLoader(client: store.client, sessionID: $0.id) }
    }

    private func openRecording() async {
        guard let loader else { return }
        problem = nil
        if let preview = model.previewPlayer { player = preview; return }
        do {
            let found = try await loader.view()
            guard let last = found.takes.last else { problem = "This recording has nothing to show."; return }
            view = found
            await show(found, take: last.no)
        } catch let error as LabRecordingsError {
            problem = error.words
        } catch {
            problem = "This recording could not be opened."
        }
    }

    private func show(_ view: LabWebView, take number: Int) async {
        guard let loader, let copy = recording.cloud else { return }
        stop()
        player = nil
        take = number
        guard let loaded = await loader.load(view, take: number), take == number else { return }
        if loaded.partial { model.recordings.notice = "Some of the recording\u{2019}s details couldn\u{2019}t be loaded. Open it again to try once more." }
        var take = loaded
        take.fromWeb = recording.cloud?.device?.isEmpty == false
        let session = LabSessionSummary(folderName: copy.id, title: recording.title, createdAt: recording.started, deviceCount: loaded.contents.devices.count)
        let made = LabPlayerModel(cloud: take, session: session)
        made.search = query
        if take.canEdit {
            let client = store.client, id = copy.id, no = take.number
            made.notesServer = LabNotesServer(owner: recording.mine,
                                              add: { try await client.addNote(id, take: no, atMs: $0, text: $1, noteID: $2) },
                                              remove: { try await client.deleteNote(id, noteID: $0) })
        }
        player = made
    }
}
