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

/// Under the Share popover's choices: where it is kept, what else can be done, and its saved versions. Save to cloud and
/// Share are left out: the choice cards right above already offer them.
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
            CloudCardView(status: s, actions: list.filter { $0.action != .share && $0.action != .saveToCloud }, run: run, cancelUpload: { share.cancelJob() },
                          needsSignIn: !account.isSignedIn,
                          needsConnect: account.isSignedIn && share.connection != .connecting && !share.isConnected && share.connection != .notSetUp,
                          signIn: { account.signIn() }, connect: { share.connectWorkDrive() })
            // What another account left queued here (account-safety.md AM2): it waits for them, or goes.
            if let line = share.waitingLine(forFolder: folderPath) {
                HStack(spacing: 8) {
                    Text(line).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Remove") { share.removeWaiting(folder: folderPath) }
                        .controlSize(.small)
                        .help("Forget what is waiting to upload. The session on this Mac stays.")
                }
            }
            VersionsSection(folderPath: folderPath, takeURL: takeURL, watching: watchingVersion, status: s, actions: actions)
            if let id = share.libraryRowSessionID(forFolder: folderPath) {
                RendersSection(sessionID: id)
            }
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

    /// Why this Mac's versions are waiting, or the person's own edit-access line (only while something is not as it should be).
    private var note: String? {
        if let n = share.directNotes[folderPath] { return n }
        return share.libraryRowSessionID(forFolder: folderPath).flatMap { share.editLine(forSession: $0) }
    }

    var body: some View {
        let rows = VersionRows.merge(local: local, cloud: cloud, openID: watching)
        VersionsListView(rows: rows, note: note, fetching: fetching, you: AccountStore.shared.profile?.name ?? "", open: open)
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

/// The renders sent to a session, with "Use for preview and YouTube" for the owner and people who can edit.
struct RendersSection: View {
    let sessionID: String
    @ObservedObject private var share = ShareController.shared
    @ObservedObject private var library = LibraryClient.shared

    private var row: AccountRules.Row? { library.rows.first { $0.id == sessionID } }

    var body: some View {
        let list = share.renderLists[sessionID] ?? RenderList(renders: [], play: nil)
        TimelineView(.periodic(from: .now, by: 60)) { context in
            RendersListView(rows: DirectEditRules.renderRows(list, you: AccountStore.shared.profile?.name ?? "", now: context.date),
                            canChoose: row.map { $0.mine || $0.canEdit } ?? false,
                            use: { r in Task { await share.usePlay(sessionID: sessionID, source: DirectEditRules.playSource(renderID: r.id)) } })
        }
        .task(id: sessionID) { await share.refreshRenders(sessionID: sessionID) }
    }
}

extension ShareController {
    /// The library session id of the cloud copy of a folder (from this Mac's record or the library), nil when none.
    func libraryRowSessionID(forFolder path: String) -> String? {
        let metadata = SessionMetadata.load(in: URL(fileURLWithPath: path))
        guard metadata.deletedFromCloud != true else { return nil }
        return metadata.library?.id ?? record(for: path)?.sessionID ?? libraryRow(forFolder: path, rows: LibraryClient.shared.rows)?.id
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
    /// The session was shared in part: it is watched on the web, never downloaded (sections.md SC16).
    @State private var sectionOnly = false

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
                    if sectionOnly || share.downloadFailures[row.id] == ShareScopeRules.sectionOnlyLine {
                        EmptyView()
                    } else if let f = progress {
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
                if sectionOnly || share.downloadFailures[row.id] == ShareScopeRules.sectionOnlyLine {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(ShareScopeRules.sectionOnlyLine, systemImage: "rectangle.split.1x2").foregroundStyle(.secondary)
                        if let link = ShareModalRules.pageLink(origin: QuestionsRules.serviceOrigin, sessionID: row.id), let url = URL(string: link) {
                            Button { NSWorkspace.shared.open(url) } label: { Label(ShareScopeRules.openOnWebTitle, systemImage: "safari") }
                                .buttonStyle(.borderedProminent).tint(Brand.labelFill)
                        }
                    }
                } else if let failure = share.downloadFailures[row.id] {
                    Label(failure, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Brand.netText)
                }
                if !account.isSignedIn {
                    Label(CloudRules.signInReason, systemImage: "person.crop.circle").foregroundStyle(.secondary)
                }
                remoteVersions
                RendersSection(sessionID: row.id)
                if let d = detail { notes(d) } else if failed {
                    Label("Couldn\u{2019}t read the feedback and questions. Check your connection and try again.", systemImage: "exclamationmark.triangle.fill")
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
            do { info = try await share.carrier.packageInfo(sessionID: row.id) }
            catch { if (error as? ShareProblem) == .sectionOnly { sectionOnly = true } }
        }
        .shareConfirm(isPresented: $confirmingDelete, spec: ShareConfirmRules.deleteEverywhere(title: row.title, onThisMac: false, sharedWith: s.sharedWith)) { _ in
            LibrarySync.shared.deleteEverywhere(id: row.id, folder: nil); back()
        }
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
                Text("This is a saved editable session, so it has no live feedback or questions.").foregroundStyle(.secondary)
            } else {
                Text("No feedback or questions were saved for this session.").foregroundStyle(.secondary)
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

/// "Save new sessions to the cloud automatically" (on by default), under Account > WorkDrive.
struct CloudAutoSaveToggle: View {
    @AppStorage(CloudRules.autoSaveKey) private var on = true
    @AppStorage(SharedVideoRules.settingKey) private var updateShared = true

    var body: some View {
        Toggle(LibrarySyncRules.autoUploadSwitch, isOn: $on)
        Text(LibrarySyncRules.autoUploadHelp)
            .font(.callout).foregroundStyle(.secondary)
        Toggle("Update the shared video when I save an edit", isOn: $updateShared)
        Text("For a session in the cloud, Greenroom makes the video of your latest save and sends it, so everyone with the session sees it. Never while you are recording or in a meeting.")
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

    /// What a `greenroom://session?id=` link does (W155): open the session, or leave a banner that says what is missing and keep the
    /// link, so the sign-in or the account switch carries straight on to the session.
    private func resolveLink(_ id: String) {
        Task { @MainActor in
            var step = SessionLinkRules.step(signedIn: account.isSignedIn, listLoaded: LibraryClient.shared.loaded,
                                             listProblem: LibraryClient.shared.listProblem,
                                             hasRow: LibraryClient.shared.rows.contains { $0.id == id }, needsWorkDrive: needsWorkDrive(id))
            if step == .notShared || step == .unreachable {   // the list may be older than the share: ask once more
                await LibraryClient.shared.refresh()
                step = SessionLinkRules.step(signedIn: account.isSignedIn, listLoaded: LibraryClient.shared.loaded,
                                             listProblem: LibraryClient.shared.listProblem,
                                             hasRow: LibraryClient.shared.rows.contains { $0.id == id }, needsWorkDrive: needsWorkDrive(id))
            }
            if step == .open {
                share.linkNotice = nil; share.pendingLibraryOpen = nil
                onLibraryLink(id)
            } else {
                share.pendingLibraryOpen = id
                share.linkNotice = SessionLinkRules.notice(for: step, sessionID: id, email: account.profile?.email ?? "")
            }
        }
    }

    /// Can edit on someone else's session, and WorkDrive is known not to be connected (W156).
    private func needsWorkDrive(_ id: String) -> Bool {
        guard let row = LibraryClient.shared.rows.first(where: { $0.id == id }) else { return false }
        return !row.mine && row.canEdit && share.connection == .notConnected
    }

    private func runNotice(_ n: SessionLinkRules.Notice) {
        share.pendingLibraryOpen = n.sessionID
        switch n.button {
        case .signIn: account.signIn()
        case .switchAccount: account.signOut(); share.pendingLibraryOpen = n.sessionID; account.signIn()
        case .tryAgain: resolveLink(n.sessionID)
        case .connectWorkDrive: share.connectWorkDrive()
        }
    }

    func body(content: Content) -> some View {
        content
            .task(id: account.isSignedIn) {
                guard account.isSignedIn else {
                    LibraryClient.shared.clear()
                    if let id = share.pendingLibraryOpen { resolveLink(id) }   // a link waiting for the sign-in says so
                    return
                }
                await LibrarySync.shared.sync()
                await share.refreshConnection()
                if let id = share.pendingLibraryOpen { resolveLink(id) }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                if let notice = share.linkNotice {
                    LinkNoticeBanner(notice: notice, run: runNotice, dismiss: { share.linkNotice = nil; share.pendingLibraryOpen = nil })
                }
            }
            .onChange(of: share.isConnected) { _, on in if on, let id = share.pendingLibraryOpen { resolveLink(id) } }
            .onReceive(NotificationCenter.default.publisher(for: .openLibrarySession)) { n in
                if let id = n.object as? String { resolveLink(id) }
            }
            // Picking anything in the sidebar leaves a session's page that is open over the grid.
            .onChange(of: place) { opening = nil }
            .onChange(of: show) { opening = nil }
            .onChange(of: need) { opening = nil }
            .shareConfirm(isPresented: Binding(get: { removeFromMac != nil }, set: { if !$0 { removeFromMac = nil } }),
                          spec: ShareConfirmRules.removeFromMac(
                            title: removeFromMac.map(title) ?? "",
                            editedOnly: removeFromMac?.folder.map { RoomShareEditedOnly.applies(to: $0.path) } ?? false)) { _ in
                if let s = removeFromMac, let folder = s.folder {
                    coordinator.mainPage = .sessions
                    share.removeFromThisMac(folder: folder)
                }
                removeFromMac = nil
            }
            .shareConfirm(isPresented: Binding(get: { deleteEverywhere != nil }, set: { if !$0 { deleteEverywhere = nil } }),
                          spec: ShareConfirmRules.deleteEverywhere(title: deleteEverywhere.map(title) ?? "", onThisMac: true,
                                                                   sharedWith: deleteEverywhere.map { share.cloudStatus(forFolder: $0.id, rows: rows).sharedWith } ?? 0)) { _ in
                if let s = deleteEverywhere {
                    if let id = share.libraryRowSessionID(forFolder: s.id) {
                        LibrarySync.shared.deleteEverywhere(id: id, folder: s.folder)
                    } else if let folder = s.folder {
                        if let problem = LibrarySync.shared.deleteEverywhere(id: "", folder: folder) {
                            ToastController.show(problem, kind: .failure)
                        }
                    }
                }
                deleteEverywhere = nil
            }
            .shareConfirm(isPresented: Binding(get: { deleteRemote != nil }, set: { if !$0 { deleteRemote = nil } }),
                          spec: ShareConfirmRules.deleteEverywhere(title: deleteRemote?.title ?? "", onThisMac: false, sharedWith: deleteRemote?.sharedCount ?? 0)) { _ in
                if let r = deleteRemote { LibrarySync.shared.deleteEverywhere(id: r.id, folder: nil) }
                deleteRemote = nil
            }
    }

    private func title(_ s: RecordingsView.Session) -> String { SessionsIndex.shared.title(for: s.id, fallback: s.displayTitle) }
}

/// The line above the Sessions page for a link that could not open yet (signed out, another account, offline).
struct LinkNoticeBanner: View {
    let notice: SessionLinkRules.Notice
    var run: (SessionLinkRules.Notice) -> Void
    var dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "link").font(.system(size: 15, weight: .medium)).foregroundStyle(Brand.link).padding(.top, 2).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(notice.title).font(.system(size: 14, weight: .semibold))
                Text(notice.text).font(.system(size: 12)).foregroundStyle(ShareInk.body).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button(notice.buttonTitle) { run(notice) }.buttonStyle(.borderedProminent).tint(Brand.green)
            Button("Dismiss", action: dismiss).buttonStyle(.plain).foregroundStyle(ShareInk.body)
        }
        .padding(12)
        .background(ShareInk.card)
        .overlay(alignment: .bottom) { Rectangle().fill(ShareInk.line).frame(height: 1) }
        .accessibilityElement(children: .contain)
    }
}
