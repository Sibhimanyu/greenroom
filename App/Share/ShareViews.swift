//
//  ShareViews.swift
//  Greenroom
//
//  The sharer's views: the Share sheet (emails and Can view / Can edit; the session goes to the sharer's own WorkDrive, which
//  people never see), the card under a session's Share popover (status, who has it, saved versions, Update share, Stop
//  sharing) and the calm bottom pill while an upload runs (the same pattern as SaveProgressPill). Thin: every decision is in
//  ShareStateRules, CarrierRules, ShareManifestRules and ShareProblem. Amber marks what leaves the Mac (DESIGN.md).
//  Spec W20 to W27, W70 to W99.
//
import SwiftUI

// MARK: - The modal

/// The one Share modal, fed from the controllers (ShareModalViews.swift draws it). Opened from every Share entry point.
/// For a Save to cloud that found sign-in or WorkDrive missing it is the small setup modal instead, and uploads on its own once
/// both are there.
struct ShareModal: View {
    let request: ShareRequest
    var done: () -> Void
    @ObservedObject private var controller = ShareController.shared
    @ObservedObject private var account = AccountStore.shared
    @State private var includeChat = true
    @State private var includeQuestions = false
    @State private var estimate: (bytes: Int64, files: Int)?
    @State private var started = false
    @State private var sections: [SectionRules.Section] = []
    @State private var tickSection: String?

    private var options: ShareOptions { ShareOptions(includeChat: includeChat, includeQuestions: includeQuestions) }
    private var record: ShareRecord? { controller.record(for: request.folder.path) }
    private var signingIn: Bool { if case .signingIn = account.state { return true }; return false }

    var body: some View {
        Group {
            if request.intent == .saveToCloud {
                CloudSetupModalView(title: request.title, image: request.image, kindSymbol: request.kindSymbol,
                                    readiness: controller.readiness, signingIn: signingIn,
                                    action: { controller.readiness == .signedOut ? account.signIn() : controller.connectWorkDrive() },
                                    close: done)
                    .onChange(of: controller.readiness) { _, r in startCloudIfReady(r) }
                    .onAppear { startCloudIfReady(controller.readiness) }
            } else {
                ShareModalView(input: input, actions: actions, includeChat: $includeChat, includeQuestions: $includeQuestions)
            }
        }
        .task { await controller.refreshConnection() }
        .task { await Self.keepFresh(controller) }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await controller.refreshConnectionIfDue(activated: true) }
        }
        .task {
            let folder = request.folder
            sections = await Task.detached(priority: .utility) { SectionStore.sections(folder: folder) }.value
            tickSection = controller.sectionToTick
            controller.sectionToTick = nil
        }
        .task(id: options) {
            guard request.intent == .share else { return }
            estimate = nil
            let folder = request.folder, o = options
            estimate = await Task.detached(priority: .utility) { ShareScanner.estimate(folder: folder, options: o) }.value
        }
        .task(id: record?.sessionID) { if let r = record { await controller.refreshOwn(r) } }
        .onAppear {
            if let r = record { includeChat = r.options.includeChat; includeQuestions = r.options.includeQuestions }
        }
    }

    /// While the sheet is open, WorkDrive's state is read again every 30 s (CM19).
    private static func keepFresh(_ c: ShareController) async {
        while !Task.isCancelled {
            try? await Task.sleep(nanoseconds: UInt64(ShareConnectRules.refreshEvery * 1_000_000_000))
            if Task.isCancelled { break }
            await c.refreshConnectionIfDue()
        }
    }

    private func startCloudIfReady(_ r: ShareReadiness) {
        guard !started, ShareModalRules.cloudStart(r) == .upload else { return }
        started = true
        controller.saveToCloud(request)
        done()
    }

    private var input: ShareModalInput {
        let path = request.folder.path
        let r = record
        var existing: [(email: String, role: ShareRole)] = []
        if let id = r?.sessionID, let people = controller.ownPeople[id], !people.isEmpty {
            existing = people.filter { !$0.isOwner }.map { ($0.email, $0.canEdit ? .editor : .viewer) }
        } else if let r {
            existing = r.recipients.map { ($0, ShareStatusRules.role(for: $0, in: r)) }
        }
        var grants: [String: EditGrant] = [:]
        if let id = r?.sessionID, let people = controller.ownPeople[id] {
            for p in people { if let g = p.edit { grants[p.email.lowercased()] = g } }
        }
        var uploading: (fraction: Double, done: Int64, total: Int64, paused: Bool)?
        if let j = controller.job, j.folderPath == path {
            uploading = (j.progress.fraction, j.progress.doneBytes, j.progress.totalBytes, j.progress.paused)
        }
        let published = r?.lastUpdated != nil
        // A sign-in or connection that ran out in the middle is asked for by the sheet's own prompt, not shown as an error.
        let interrupted = controller.interrupted.contains(path)
        let problem = interrupted ? nil : (controller.shareProblems[path] ?? r?.lastProblem ?? controller.problem?.message)
        return ShareModalInput(
            title: request.title, length: request.lengthSeconds, image: request.image, kindSymbol: request.kindSymbol,
            readiness: controller.readiness, signingIn: signingIn, ownEmail: account.profile?.email,
            existing: existing,
            phase: ShareModalRules.phase(uploading: uploading, published: published, people: existing.count, problem: problem),
            pageLink: ShareModalRules.pageLink(origin: QuestionsRules.serviceOrigin, sessionID: r?.sessionID),
            anotherJob: controller.job != nil && controller.job?.folderPath != path,
            includedLine: estimate.map { "The recording, its layers, voices, edits and saved versions. About \(ShareSizeRules.bytesLine($0.bytes))." },
            grants: grants, sections: sections,
            existingScopes: (r?.personScopes ?? [:]),
            deliveries: r?.deliveries ?? [:], mailBlocked: controller.carrierStatus?.mailState == "blocked", mailOn: MailNotice.isOn(controller.carrierStatus),
            inCloud: r?.lastUpdated != nil, tickSection: tickSection)
    }

    private var actions: ShareModalActions {
        ShareModalActions(
            share: { people, note, opts, scopes in controller.share(request, people: people, note: note, options: opts, scopes: scopes) },
            changeScope: { email, scope in if let r = record { controller.setScope(scope, for: email, in: r) } },
            changeRole: { email, role in if let r = record { controller.setRole(role, for: email, in: r) } },
            remove: { email in if let r = record { controller.removePerson(email, from: r) } },
            cancelUpload: { controller.cancelJob() },
            signIn: { account.signIn() },
            connect: { controller.connectWorkDrive() },
            copyLink: { link in NSPasteboard.general.clearContents(); NSPasteboard.general.setString(link, forType: .string) },
            allowMail: { controller.allowZohoMail() },
            close: done)
    }
}

// MARK: - Under the Share popover

/// Who a session is shared with, its status, Update share and Stop sharing: only once something is shared. Starting to share is
/// the chooser's Share card (the Share modal).
struct ShareCardSection: View {
    let folderPath: String
    var openSheet: () -> Void
    @ObservedObject private var controller = ShareController.shared
    @State private var confirmingStop = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let record = controller.record(for: folderPath), !record.recipients.isEmpty {
                Divider().padding(.vertical, 2)
                managed(record)
            }
        }
        .onAppear {
            controller.refreshChangeState(folderPath: folderPath)
            if let r = controller.record(for: folderPath) { Task { await controller.refreshOwn(r) } }
        }
    }

    @ViewBuilder private func managed(_ record: ShareRecord) -> some View {
        let running = controller.job?.folderPath == folderPath
        TimelineView(.periodic(from: .now, by: 30)) { context in
            Label(running ? "Uploading\u{2026}" : ShareStatusRules.line(record, now: context.date), systemImage: "person.2.fill")
                .font(.callout)
        }
        if let problem = controller.shareProblems[folderPath] ?? record.lastProblem, !running {
            Text(problem).font(.callout).foregroundStyle(Brand.netText).fixedSize(horizontal: false, vertical: true)
        }
        HStack(spacing: 8) {
            if running {
                Button("Cancel") { controller.cancelJob() }
            } else {
                if controller.changedFolders.contains(folderPath) || record.jobOpen || record.lastUpdated == nil {
                    Button(record.lastUpdated == nil ? "Finish sharing" : "Update share") { controller.update(record) }
                        .buttonStyle(.borderedProminent).tint(Brand.net)
                        .disabled(controller.job != nil)
                }
                Button("People\u{2026}", action: openSheet)
                Button("Stop sharing", role: .destructive) { confirmingStop = true }
                    .help("Remove everyone's access. Your session on this Mac stays.")
            }
        }
        .controlSize(.small)
        .shareConfirm(isPresented: $confirmingStop, spec: ShareConfirmRules.stopSharing(title: record.title)) { id in
            if id == "keep" { controller.stopSharingKeepCloud(record) } else { controller.stopSharing(record, deleteCopy: true) }
        }
        if let id = record.sessionID {
            SharedPeopleList(record: record, people: controller.ownPeople[id] ?? [], controller: controller)
            SharedVersionsList(sessionID: id, folder: URL(fileURLWithPath: folderPath), info: controller.ownPackages[id], controller: controller)
        }
    }
}

/// Who has the session. The host can take a person off.
struct SharedPeopleList: View {
    let record: ShareRecord
    let people: [AccountRules.Person]
    @ObservedObject var controller: ShareController

    var body: some View {
        let others = people.filter { !$0.isOwner }
        if !others.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(others) { p in
                    HStack(spacing: 6) {
                        Text(p.email).font(.caption).lineLimit(1).truncationMode(.middle)
                        Text(p.roleLine).font(.caption).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Button { controller.removePerson(p.email, from: record) } label: { Image(systemName: "xmark.circle") }
                            .buttonStyle(.plain).foregroundStyle(.secondary)
                            .help("Remove \(p.email)")
                            .accessibilityLabel("Remove \(p.email)")
                    }
                    if p.canEdit, let g = p.edit,
                       let line = DirectEditRules.grantLine(g, owner: "", person: DirectEditRules.firstName(email: p.email), forOwner: true) {
                        Text(line).font(.caption2).foregroundStyle(DirectEditRules.isWaiting(g) ? AnyShapeStyle(.secondary) : AnyShapeStyle(Brand.netText))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}

/// "Meera saved a new version \u{B7} 4:12 pm" lines; picking one puts it in this Mac's copy and opens the editor.
struct SharedVersionsList: View {
    let sessionID: String
    let folder: URL
    let info: CarrierPackageInfo?
    @ObservedObject var controller: ShareController

    var body: some View {
        if let versions = info?.versions, !versions.isEmpty {
            TimelineView(.periodic(from: .now, by: 60)) { context in
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(versions.prefix(5)) { v in
                        HStack(spacing: 6) {
                            Text(CarrierRules.versionLine(by: v.by, at: v.at, now: context.date)).font(.caption).lineLimit(1)
                            Spacer(minLength: 0)
                            Button("Open") { controller.openVersions(sessionID: sessionID, folder: folder) }
                                .controlSize(.mini)
                                .help("Add the new versions to your copy and open the editor")
                        }
                    }
                }
            }
        }
    }
}

// MARK: - The pill

struct SharePill: View {
    @ObservedObject var controller: ShareController

    var body: some View {
        if let job = controller.job {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(ShareProgressRules.pillText(name: job.title, fraction: job.progress.fraction,
                                                     paused: job.progress.paused, updating: job.updating))
                        .font(.callout).lineLimit(1).truncationMode(.middle)
                    ProgressView(value: job.progress.fraction).progressViewStyle(.linear).tint(Brand.net)
                    if job.progress.paused {
                        Text("Waiting for the recording to finish").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: 260, alignment: .leading)
                Button("Cancel") { controller.cancelJob() }
                    .controlSize(.small)
                    .help("Stop uploading. What is already in WorkDrive stays, and Update share carries on.")
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .greenroomGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .accessibilityElement(children: .contain)
            .accessibilityLabel(ShareProgressRules.pillText(name: job.title, fraction: job.progress.fraction,
                                                            paused: job.progress.paused, updating: job.updating))
            .transition(.opacity)
        }
    }
}

/// Draws the pill once sharing exists; before that it costs nothing (no Keychain read at launch).
struct ShareIndicator: View {
    @State private var controller: ShareController? = ShareController.loaded

    var body: some View {
        Group { if let controller { SharePill(controller: controller) } }
            .onReceive(NotificationCenter.default.publisher(for: .shareControllerLoaded)) { _ in controller = ShareController.loaded }
    }
}

/// What the Sessions page hosts for sharing: the Share sheet, and a rescan when a download lands (kept out of
/// `RecordingsView.layers`, whose modifier chain is already at the type checker's limit).
struct ShareHooks: ViewModifier {
    @Binding var request: ShareRequest?
    /// The folder to open (nil: only rescan) and whether it opens in the editor.
    var onSharedChanged: (String?, Bool) -> Void

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .sharedSessionsChanged)) {
                onSharedChanged($0.object as? String, $0.userInfo?["editor"] as? Bool ?? false)
            }
            .onReceive(ShareController.shared.$pendingRequest) { r in
                if let r { request = r; ShareController.shared.pendingRequest = nil }
            }
            .sheet(item: $request) { r in ShareModal(request: r, done: { request = nil }) }
    }
}

// MARK: - The chooser on a session's Share popover

/// Upload to YouTube, Save to cloud and Share as three cards. Save to cloud uploads at once, with its progress in the card.
struct ShareChoicesSection: View {
    let folderPath: String?
    let youtube: ShareOptionRules.YouTube
    var onYouTube: () -> Void
    var onCloud: () -> Void
    var onShare: () -> Void

    @ObservedObject private var share = ShareController.shared
    @ObservedObject private var library = LibraryClient.shared
    @ObservedObject private var index = SessionsIndex.shared

    var body: some View {
        let status = folderPath.map { share.cloudStatus(forFolder: $0, rows: library.rows, localVersions: index.extras[$0]?.versionCount ?? 0) } ?? CloudStatus()
        let all = ShareOptionRules.choices(youtube: youtube, cloud: status, busy: share.job != nil && status.uploading == nil, sharedWith: status.sharedWith)
        let shown = folderPath == nil ? all.filter { $0.kind == .youtube } : all
        ShareChooserView(choices: shown, run: { kind in
            switch kind {
            case .youtube: onYouTube()
            case .cloud: onCloud()
            case .share: onShare()
            }
        }, cancelCloud: { share.cancelJob() })
    }
}
