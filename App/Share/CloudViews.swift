//
//  CloudViews.swift
//  Greenroom
//
//  The cloud on the Sessions pages (docs/specs/workdrive-sharing.md W100 to W119): the card on a session's page (where it is kept,
//  Save to cloud, Remove from this Mac, Delete everywhere, and its Versions), the page of a session that is not on this Mac
//  (in the cloud only, or shared with this account), and the setting that saves new sessions to the cloud. Thin: every decision
//  is in CloudRules. Amber marks what leaves the Mac (DESIGN.md); the cloud is amber, the laptop is plain.
//
import AppKit
import SwiftUI

// MARK: - A session's page: the Cloud card

/// Under the YouTube card of a session on this Mac: where it is kept, what can be done, and its saved versions.
struct CloudCardSection: View {
    let folderPath: String
    let title: String
    let takeURL: URL?
    let watchingVersion: String?
    let actions: SessionInspectorActions

    @ObservedObject private var share = ShareController.shared
    @ObservedObject private var library = LibraryClient.shared
    @ObservedObject private var account = AccountStore.shared
    @ObservedObject private var index = SessionsIndex.shared
    private var status: CloudStatus {
        share.cloudStatus(forFolder: folderPath, rows: library.rows, localVersions: index.extras[folderPath]?.versionCount ?? 0)
    }

    var body: some View {
        let s = status
        let list = CloudRules.actions(for: s, context: share.cloudContext)
        VStack(alignment: .leading, spacing: 8) {
            CloudCardView(status: s, actions: list.filter { $0.action != .share }, run: run, cancelUpload: { share.cancelJob() },
                          needsSignIn: !account.isSignedIn,
                          needsConnect: account.isSignedIn && share.connection != .connecting && !share.isConnected && share.connection != .notSetUp,
                          signIn: { account.signIn() }, connect: { share.connectWorkDrive() })
            VersionsSection(folderPath: folderPath, takeURL: takeURL, watching: watchingVersion, status: s, actions: actions)
        }
        .onAppear {
            if account.isSignedIn { Task { await library.refresh() } }
        }
    }

    private func run(_ a: CloudAction) {
        switch a {
        case .saveToCloud, .updateCloud: actions.saveToCloud()
        case .share: actions.shareToGreenroom()
        case .download: break
        // Both ask first, in CloudHooks (RecordingsView hosts the question).
        case .removeFromMac: actions.removeFromMac()
        case .deleteEverywhere: actions.deleteEverywhere()
        }
    }
}

// MARK: - Versions

/// Every saved version of the edit: who saved it, when, where it is kept, which is the latest, which Watch is showing. Open puts
/// it in the editor as the working draft (nothing unsaved is replaced).
struct VersionsSection: View {
    let folderPath: String
    let takeURL: URL?
    let watching: String?
    let status: CloudStatus
    let actions: SessionInspectorActions

    @ObservedObject private var share = ShareController.shared
    @State private var local: [LocalVersionInfo] = []
    @State private var fetching: String?

    private var record: ShareRecord? { share.record(for: folderPath) }
    private var cloud: [CloudVersionInfo] {
        let info = record?.sessionID.flatMap { share.ownPackages[$0] }
            ?? share.libraryRowSessionID(forFolder: folderPath).flatMap { share.packageInfos[$0] }
        return (info?.versions ?? []).map { CloudVersionInfo(id: $0.id, name: $0.name, by: $0.by, at: $0.at) }
    }

    var body: some View {
        let rows = VersionRows.merge(local: local, cloud: cloud, openID: watching)
        VersionsListView(rows: rows, fetching: fetching, you: AccountStore.shared.profile?.name ?? "", open: open)
            .task(id: takeURL) { reload() }
            .onReceive(NotificationCenter.default.publisher(for: .takeVersionSaved)) { _ in reload() }
            .task(id: record?.sessionID) {
                if let r = record { await share.refreshOwn(r) }
            }
    }

    private func reload() {
        guard let take = takeURL else { local = []; return }
        let entries = TakeVersionStore.scan(take: take).filter { !$0.isDeleted }
        local = entries.map { LocalVersionInfo(id: $0.id, author: $0.author, created: $0.created, name: $0.name) }
    }

    private func open(_ row: VersionRow) {
        guard row.needsFetch, let id = record?.sessionID ?? share.libraryRowSessionID(forFolder: folderPath) else { actions.editVersion(row.id); return }
        fetching = row.id
        Task {
            await share.installVersions(sessionID: id, into: URL(fileURLWithPath: folderPath))
            fetching = nil
            reload()
            actions.editVersion(row.id)
        }
    }
}

extension ShareController {
    /// The library session id of the cloud copy of a folder (from this Mac's record or the library), nil when none.
    func libraryRowSessionID(forFolder path: String) -> String? {
        record(for: path)?.sessionID ?? libraryRow(forFolder: path, rows: LibraryClient.shared.rows)?.id
    }
}

// MARK: - A session that is not on this Mac

/// The page of a library session with no folder here: in the cloud only, or shared with this account. Download brings it to this
/// Mac; Open in editor downloads first. Notes, questions and the video link are read from the service.
struct CloudSessionPage: View {
    let row: AccountRules.Row
    let back: () -> Void

    @ObservedObject private var share = ShareController.shared
    @ObservedObject private var library = LibraryClient.shared
    @ObservedObject private var account = AccountStore.shared
    @State private var detail: AccountRules.Detail?
    @State private var failed = false
    @State private var info: CarrierPackageInfo?
    @State private var confirmingDelete = false

    private var status: CloudStatus {
        CloudMerge.remote(rows: [AccountRules.info(row)], matched: [], hidden: [], uploading: [:]).first?.status
            ?? { var s = CloudStatus(); s.onThisMac = false; return s }()
    }

    private var sharedRow: SharedRow? { share.row(for: row.id) }
    private var progress: Double? { share.downloadProgress[row.id] }

    var body: some View {
        let s = status
        let list = CloudRules.actions(for: s, context: busyContext)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Button(action: back) { Label("Sessions", systemImage: "chevron.left") }.buttonStyle(.link)
                header(s)
                HStack(spacing: 8) {
                    if let f = progress {
                        ProgressView(value: f).progressViewStyle(.linear).tint(Brand.net).frame(maxWidth: 220)
                        Text("Downloading \(Int(f * 100))%").font(.callout).foregroundStyle(.secondary)
                        Button("Cancel") { share.cancelDownload(row.id) }
                    } else {
                        ForEach(list) { a in
                            if a.action == .download {
                                Button { download(openEditor: false) } label: { Label("Download", systemImage: a.action.symbol) }
                                    .buttonStyle(.borderedProminent).unavailable(because: a.reason)
                                if row.hasPackage {
                                    Button { download(openEditor: true) } label: { Label("Open in editor", systemImage: "slider.horizontal.3") }
                                        .unavailable(because: a.reason)
                                }
                            } else if a.action == .deleteEverywhere {
                                Button(role: .destructive) { confirmingDelete = true } label: { Label(a.action.rawValue, systemImage: a.action.symbol) }
                                    .unavailable(because: a.reason)
                            }
                        }
                    }
                }
                if let failure = share.downloadFailures[row.id] {
                    Label(failure, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Brand.netText)
                }
                if !account.isSignedIn {
                    Label(CloudRules.signInReason, systemImage: "person.crop.circle").foregroundStyle(.secondary)
                }
                remoteVersions
                if let d = detail { notes(d) } else if failed {
                    Label("Couldn\u{2019}t read the notes and questions. Check your connection and try again.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Brand.netText)
                }
            }
            .padding(24)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .task(id: row.id) {
            detail = await LibraryClient.shared.detail(row.id)
            failed = detail == nil
            info = try? await share.carrier.packageInfo(sessionID: row.id)
        }
        .confirmationDialog(CloudRules.deleteEverywhereTitle(row.title), isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete everywhere", role: .destructive) { share.deleteEverywhere(sessionID: row.id, folderPath: nil); back() }
            Button("Cancel", role: .cancel) {}
        } message: { Text(CloudRules.deleteEverywhereMessage(onThisMac: false, sharedWith: s.sharedWith)) }
    }

    private var busyContext: CloudContext {
        var c = share.cloudContext
        c.busy = progress != nil || share.job != nil
        return c
    }

    private func header(_ s: CloudStatus) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(row.title).font(.title2.weight(.semibold))
            Text(AccountRules.rowLine(row)).font(.callout).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Label(s.label, systemImage: s.symbol).foregroundStyle(Brand.netText)
                if s.isShared { Label(s.sharedLabel, systemImage: s.sharedSymbol).foregroundStyle(.secondary) }
                if row.hasPackage { Text(row.canEdit ? "Can edit" : "Can view").foregroundStyle(.secondary) }
                if let size = row.cloud?.size, size > 0 { Text(ShareSizeRules.bytesLine(size)).foregroundStyle(.secondary) }
            }
            .font(.callout)
        }
    }

    private func download(openEditor: Bool) {
        if row.mine, let cloud = row.cloud {
            share.downloadOwn(sessionID: row.id, title: row.title, cloud: cloud, thenEditor: openEditor)
        } else if let shared = sharedRow {
            share.download(shared, inEditor: openEditor)
        } else {
            Task {
                await share.refreshShared(libraryRows: library.sharedRows, force: true)
                if let shared = share.row(for: row.id) { share.download(shared, inEditor: openEditor) }
            }
        }
    }

    /// "Meera saved a new version" lines; opening one downloads the session first.
    @ViewBuilder private var remoteVersions: some View {
        if let versions = info?.versions, !versions.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Versions").font(.callout.weight(.medium))
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(versions.enumerated()), id: \.element.id) { i, v in
                            HStack(spacing: 8) {
                                Image(systemName: "icloud.and.arrow.down").foregroundStyle(Brand.net).frame(width: 16)
                                Text(CarrierRules.versionLine(by: v.by, at: v.at, now: context.date)).font(.callout)
                                if i == 0 {
                                    Text("Latest").font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                                        .padding(.horizontal, 6).padding(.vertical, 1).background(Capsule().fill(Color.secondary.opacity(0.14)))
                                }
                                Spacer(minLength: 0)
                            }
                        }
                    }
                }
                Text("Download the session to open a version in the editor.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func notes(_ d: AccountRules.Detail) -> some View {
        if let url = AccountRules.youtubeURL(d.youtubeID) {
            Button { NSWorkspace.shared.open(url) } label: { Label("Watch on YouTube", systemImage: "play.rectangle") }
        }
        if !d.reactions.isEmpty {
            Text("Audience reactions: " + AccountRules.reactionLine(d.reactions)).font(.callout)
        }
        if !d.crew.isEmpty {
            Text("Crew: " + d.crew.map(\.name).joined(separator: ", ")).font(.callout).foregroundStyle(.secondary)
        }
        if d.entries.isEmpty {
            if row.hasPackage {
                Text("This is a saved editable session, so it has no live notes or questions.").foregroundStyle(.secondary)
            } else {
                Text("No notes or questions were saved for this session.").foregroundStyle(.secondary)
            }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(d.entries) { e in
                    HStack(alignment: .top, spacing: 12) {
                        Text(e.take.map(AccountRules.clock) ?? e.at.formatted(date: .omitted, time: .shortened))
                            .font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary).frame(width: 52, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(e.kind.rawValue).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Text(e.text).textSelection(.enabled)
                            Text(e.detail.isEmpty ? e.who : "\(e.who) \u{B7} \(e.detail)").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 8)
                    Divider()
                }
            }
        }
    }
}

// MARK: - Settings

/// "Save new sessions to the cloud automatically" (off by default), under Account > WorkDrive.
struct CloudAutoSaveToggle: View {
    @AppStorage(CloudRules.autoSaveKey) private var on = false

    var body: some View {
        Toggle("Save new sessions to the cloud automatically", isOn: $on)
        Text("When a session ends it is uploaded to your own WorkDrive. Only you can see it until you share it. Off by default.")
            .font(.callout).foregroundStyle(.secondary)
    }
}

// MARK: - What the Sessions page hosts for the cloud

/// The questions (Remove from this Mac, Delete everywhere), the library refresh and the `greenroom://session?id=` link, kept
/// out of `RecordingsView.body`, whose modifier chain is already at the type checker's limit.
struct CloudHooks: ViewModifier {
    @Binding var opening: String?
    var onLibraryLink: (String) -> Void
    @Binding var removeFromMac: RecordingsView.Session?
    @Binding var deleteEverywhere: RecordingsView.Session?
    @Binding var deleteRemote: AccountRules.Row?
    let rows: [AccountRules.Row]

    @EnvironmentObject private var coordinator: CoordinatorController
    @ObservedObject private var share = ShareController.shared
    @ObservedObject private var account = AccountStore.shared
    @AppStorage("sessionsPlace") private var place: CloudPlace = .all
    @AppStorage("sessionsShow") private var show: SessionsShow = .everything
    @AppStorage("sessionsNeed") private var need = ""
    private let tick = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    func body(content: Content) -> some View {
        content
            .task(id: account.isSignedIn) {
                guard account.isSignedIn else { LibraryClient.shared.clear(); return }
                await LibraryClient.shared.refresh()
                await share.refreshConnection()
                if let id = share.pendingLibraryOpen { share.pendingLibraryOpen = nil; onLibraryLink(id) }
            }
            .onReceive(tick) { _ in
                guard account.isSignedIn, share.job == nil else { return }
                Task { await LibraryClient.shared.refresh() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .openLibrarySession)) { n in
                if let id = n.object as? String { onLibraryLink(id) }
            }
            // Picking anything in the sidebar leaves a session's page that is open over the grid.
            .onChange(of: place) { opening = nil }
            .onChange(of: show) { opening = nil }
            .onChange(of: need) { opening = nil }
            .confirmationDialog(removeFromMac.map { CloudRules.removeFromMacTitle(title($0)) } ?? "",
                                isPresented: Binding(get: { removeFromMac != nil }, set: { if !$0 { removeFromMac = nil } }),
                                titleVisibility: .visible) {
                Button("Remove from this Mac", role: .destructive) {
                    if let s = removeFromMac, let folder = s.folder {
                        coordinator.mainPage = .sessions
                        share.removeFromThisMac(folder: folder)
                    }
                    removeFromMac = nil
                }
                Button("Cancel", role: .cancel) { removeFromMac = nil }
            } message: { Text(CloudRules.removeFromMacMessage) }
            .confirmationDialog(deleteEverywhere.map { CloudRules.deleteEverywhereTitle(title($0)) } ?? "",
                                isPresented: Binding(get: { deleteEverywhere != nil }, set: { if !$0 { deleteEverywhere = nil } }),
                                titleVisibility: .visible) {
                Button("Delete everywhere", role: .destructive) {
                    if let s = deleteEverywhere, let id = share.libraryRowSessionID(forFolder: s.id) {
                        share.deleteEverywhere(sessionID: id, folderPath: s.id)
                    }
                    deleteEverywhere = nil
                }
                Button("Cancel", role: .cancel) { deleteEverywhere = nil }
            } message: {
                Text(CloudRules.deleteEverywhereMessage(onThisMac: true, sharedWith: deleteEverywhere.map { share.cloudStatus(forFolder: $0.id, rows: rows).sharedWith } ?? 0))
            }
            .confirmationDialog(deleteRemote.map { CloudRules.deleteEverywhereTitle($0.title) } ?? "",
                                isPresented: Binding(get: { deleteRemote != nil }, set: { if !$0 { deleteRemote = nil } }),
                                titleVisibility: .visible) {
                Button("Delete everywhere", role: .destructive) {
                    if let r = deleteRemote { share.deleteEverywhere(sessionID: r.id, folderPath: nil) }
                    deleteRemote = nil
                }
                Button("Cancel", role: .cancel) { deleteRemote = nil }
            } message: { Text(CloudRules.deleteEverywhereMessage(onThisMac: false, sharedWith: deleteRemote?.sharedCount ?? 0)) }
    }

    private func title(_ s: RecordingsView.Session) -> String { SessionsIndex.shared.title(for: s.id, fallback: s.displayTitle) }
}
