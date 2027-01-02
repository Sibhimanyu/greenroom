//
//  LabRecordingsActions.swift
//
//  What can be done with one recording, the same from its card and its page: rename, share, upload, open on the web, and
//  delete, which says from where. And `LabRecordingsView`, the list joined to the model.
//
import SwiftUI

extension LabModel {
    /// The one list: this Mac's sessions and what the server says.
    func recordingRows() -> [LabRecording] {
        let local = sessions.map { s -> LabLocalRecording in
            var session = s
            session.lengthSeconds = details[s.folderName]?.seconds ?? s.lengthSeconds
            let path = sessionFolder(s).path
            return LabLocalRecording(session: session, upload: cloud.uploads.state(path), sessionID: cloud.uploads.record(path)?.sessionID)
        }
        return LabRecordingsRules.rows(local: local, cloud: recordings.cloud)
    }

    func open(_ recording: LabRecording) {
        if let local = recording.local { openSession = sessions.first { $0.folderName == local.folderName } }
        else { openCloud = recording.id }
    }

    /// Renames it everywhere it is: this Mac, and its copy in WorkDrive when this person may.
    func rename(_ recording: LabRecording, to typed: String) {
        let name = String(typed.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        guard !name.isEmpty, name != recording.title else { return }
        if let local = recording.local { rename(local, to: name) }
        if let copy = recording.cloud, copy.canEdit == true {
            Task { await recordings.rename(copy, to: name) }
        }
    }

    /// To Recently deleted. A copy on this Mac stays, and its upload is forgotten or stopped.
    func deleteFromWorkDrive(_ recording: LabRecording) {
        guard let copy = recording.cloud, copy.isMine else { return }
        let path = recording.local.map { sessionFolder($0).path }
        Task {
            if let path { cloud.uploads.sessionTrashed(path) }
            guard await recordings.delete(copy) else { return }
            if openCloud == recording.id { openCloud = nil }
            await cloud.uploads.reconcile()
        }
    }

    func share(_ recording: LabRecording) {
        guard let copy = recording.cloud, copy.ready, copy.isMine else {
            if let local = recording.local { cloud.perform(.share, folder: sessionFolder(local), title: local.title) }
            return
        }
        // Only the server's id is used to share; a recording that is not on this Mac has no folder.
        let folder = recording.local.map { sessionFolder($0) } ?? URL(fileURLWithPath: "/dev/null/" + copy.id)
        cloud.shareRequest = LabShareRequest(folder: folder, title: recording.title, sessionID: copy.id)
    }

    func canShare(_ recording: LabRecording) -> Bool {
        if let copy = recording.cloud, copy.ready, copy.isMine { return true }
        return recording.local.map { cloud.uploads.hasCopy(sessionFolder($0).path) } ?? false
    }

    /// Upload, pause, resume and cancel for a session on this Mac (sharing and the web have their own rows).
    func uploadItems(_ recording: LabRecording) -> [LabMenuRow] {
        guard let local = recording.local else { return [] }
        let folder = sessionFolder(local), path = folder.path
        return LabCloudRules.actions(cloud.uploads.state(path), hasCopy: cloud.uploads.hasCopy(path), recording: cloud.uploads.recording,
                                     hasTakes: !takeNames(local).isEmpty, available: cloud.available)
            .filter { $0.action != .share && $0.action != .openWeb }
            .map { item in LabMenuRow(item.title, unavailable: item.reason) { [cloud] in cloud.perform(item.action, folder: folder, title: local.title) } }
    }

    func uploadPressed(_ recording: LabRecording) {
        guard let local = recording.local else { return }
        let action: LabCloudAction
        switch recording.place {
        case .changedHere: action = .uploadAgain
        case .stopped: action = .tryAgain
        default: action = .upload
        }
        cloud.perform(action, folder: sessionFolder(local), title: local.title)
    }

    func webLink(_ recording: LabRecording) -> URL? {
        if let copy = recording.cloud, copy.ready { return cloud.link(copy.id) }
        return nil
    }

    /// Open on the Web, and the deletes, each saying from where. `askDelete` shows the question for WorkDrive.
    func commonItems(_ recording: LabRecording, askDelete: @escaping () -> Void) -> [[LabMenuRow]] {
        var web: [LabMenuRow] = []
        if let url = webLink(recording) { web.append(LabMenuRow("Open on the Web") { NSWorkspace.shared.open(url) }) }
        var deletes: [LabMenuRow] = []
        if let local = recording.local {
            var row = LabMenuRow("Move to Trash on This Mac") { [weak self] in self?.trash(local) }
            row.destructive = true
            deletes.append(row)
        }
        if let copy = recording.cloud, copy.isMine, copy.upload?.state != "waiting" || copy.hasPackage != nil {
            var row = LabMenuRow("Delete from WorkDrive\u{2026}", action: askDelete)
            row.destructive = true
            deletes.append(row)
        }
        return [web, deletes]
    }
}

/// The name, typed again.
struct LabRenameDialog: View {
    let title: String
    @State var name: String
    let cancel: () -> Void
    let done: (String) -> Void

    var body: some View {
        LabDialog(title: title) {
            TextField("Name", text: $name).textFieldStyle(.lab(height: 44)).onSubmit { done(name) }.accessibilityLabel("Name")
        } buttons: {
            Spacer()
            Button("Cancel", action: cancel).buttonStyle(.labPill()).keyboardShortcut(.cancelAction)
            Button("Rename") { done(name) }.buttonStyle(.labPill(.main)).keyboardShortcut(.defaultAction)
        }
    }
}

/// A box for the rows' order, changed while drawing without asking for another draw.
final class LabKeptOrder {
    var ids: [String] = []
}

struct LabRecordingsView: View {
    @ObservedObject var model: LabModel
    @ObservedObject private var cloud: LabCloud
    @ObservedObject private var store: LabRecordingsStore
    @ObservedObject private var account: LabAccountStore
    @State private var scope = LabRecordingScope.all
    @State private var renaming: LabRecording?
    @State private var deleting: LabRecording?
    @State private var forGood: LabCloudRecording?
    @State private var discarding: LabRecording?
    /// The order the rows have taken, kept while the page is up.
    @State private var order = LabKeptOrder()

    init(model: LabModel) {
        self.model = model
        cloud = model.cloud
        store = model.recordings
        account = model.cloud.account
    }

    var body: some View {
        let rows = model.recordingRows()
        Group {
            if let trashed = store.trashed {
                LabRecentlyDeletedPage(recordings: trashed, back: { store.closeTrash() },
                                       restore: { r in Task { await store.restore(r); await cloud.uploads.reconcile() } }, deleteForGood: { forGood = $0 })
            } else {
                page(rows)
            }
        }
        .sheet(item: $renaming) { r in
            LabRenameDialog(title: "Rename recording", name: r.title, cancel: { renaming = nil }) { name in
                model.rename(r, to: name); renaming = nil
            }
        }
        .sheet(item: $deleting) { r in
            LabAskDialog(title: LabRecordingsRules.deleteFromWorkDriveTitle(r.title),
                         message: LabRecordingsRules.deleteFromWorkDriveWords(alsoOnThisMac: r.local != nil),
                         confirm: "Delete", destructive: true, cancel: { deleting = nil }) {
                model.deleteFromWorkDrive(r); deleting = nil
            }
        }
        .sheet(item: $discarding) { r in
            LabAskDialog(title: "Delete this recording?", message: LabRecordingsRules.deleteWaitingWords(r),
                         confirm: "Delete recording", destructive: true, cancel: { discarding = nil }) {
                if let copy = r.cloud { Task { await store.discard(copy) } }
                discarding = nil
            }
        }
        .sheet(item: $forGood) { r in
            LabAskDialog(title: "Delete for good?", message: LabRecordingsRules.deleteForGoodWords(r.title), confirm: "Delete for Good",
                         destructive: true, cancel: { forGood = nil }) {
                Task { await store.deleteForGood(r) }; forGood = nil
            }
        }
        .sheet(isPresented: Binding(get: { store.notice != nil }, set: { if !$0 { store.notice = nil } })) {
            LabMessageDialog(title: "Recordings", message: store.notice ?? "") { store.notice = nil }
        }
        // Asked again while the page is up: often while something is on its way.
        .task(id: "\(account.signedIn) \(account.userID ?? "")") {
            store.forget()
            while !Task.isCancelled {
                await store.load()
                try? await Task.sleep(nanoseconds: (store.moving ? 10 : 60) * 1_000_000_000)
            }
        }
        .task(id: cloud.uploads.records.map(\.lastUpdated)) {
            for r in cloud.uploads.records { await cloud.uploads.checkChanged(r.folderPath) }
            await store.load()
        }
    }

    private func page(_ rows: [LabRecording]) -> some View {
        let shown = LabRecordingsRules.filter(rows, scope: scope, query: model.search)
        let now = Date()
        order.ids = LabRecordingsRules.arrange(rows, kept: order.ids)
        let byID = Dictionary(shown.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let cards = order.ids.compactMap { byID[$0] }.map { model.recordingCard($0, now: now) }
        func row(_ id: String) -> LabRecording? { rows.first { $0.id == id } }
        return LabRecordingsPage(
            rows: cards, any: !rows.isEmpty, scope: $scope, query: $model.search,
            problem: !cloud.available ? nil : !account.signedIn ? LabRecordingsError.signedOut.words : store.problem,
            showsDeleted: cloud.available && account.signedIn, now: now,
            open: { id in row(id).map(model.open) },
            upload: { id in row(id).map(model.uploadPressed) },
            delete: { id in discarding = row(id) },
            allow: { if let url = LabLaptopSessions.websiteLive { NSWorkspace.shared.open(url) } },
            menu: { id in row(id).map(menu) ?? [] },
            retry: account.signedIn && store.problem != nil ? { Task { await store.load() } } : nil,
            showDeleted: { store.openTrash() },
            appear: { id in if let copy = row(id)?.cloud, row(id)?.local == nil { Task { await store.loadPicture(copy) } } })
    }

    private func menu(_ r: LabRecording) -> [LabMenuRow] {
        var first = [LabMenuRow("Open") { model.open(r) }]
        if r.canRename { first.append(LabMenuRow("Rename\u{2026}") { renaming = r }) }
        if model.canShare(r) { first.append(LabMenuRow("Share\u{2026}") { model.share(r) }) }
        if let local = r.local { first.append(LabMenuRow("Show in Finder") { model.showInFinder(local) }) }
        return LabMenuRules.groups([first, model.uploadItems(r)] + model.commonItems(r) { deleting = r })
    }
}

extension LabModel {
    /// A recording as its card draws it.
    func recordingCard(_ r: LabRecording, now: Date) -> LabRecordingCard {
        var card = LabRecordingCard(id: r.id, recording: r, subtitle: LabRecordingsRules.subtitle(r, now: now),
                                    duration: r.length.flatMap { $0 > 0 ? LabRecordingsRules.clock(seconds: $0) : nil })
        if let local = r.local {
            let detail = details[local.folderName]
            card.images = detail?.images ?? []
            card.deviceCount = local.deviceCount
            card.loaded = detail != nil
        } else if let picture = recordings.pictures[r.id] {
            card.images = [picture]
        }
        return card
    }
}
