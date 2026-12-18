//
//  ShareViews.swift
//  Greenroom
//
//  The sharer's views: the Share sheet, the card under a session's Share popover (status, Update share, Stop sharing)
//  and the calm bottom pill while an upload runs (the same pattern as SaveProgressPill). Thin: every decision is in
//  ShareStateRules, ShareManifestRules and ShareProblem. Amber marks what leaves the Mac (DESIGN.md). Spec W20 to W27.
//
import SwiftUI

// MARK: - The sheet

struct ShareSheet: View {
    let request: ShareRequest
    var done: () -> Void
    @ObservedObject private var controller = ShareController.shared
    @State private var peopleText = ""
    @State private var role: ShareRole = .editor
    @State private var note = ""
    @State private var includeChat = true
    @State private var includeQuestions = false
    @State private var estimate: (bytes: Int64, files: Int)?

    private var parsed: (valid: [String], invalid: [String]) { ShareEmailRules.parse(peopleText) }
    private var canShare: Bool { controller.isSignedIn && ShareStatusRules.canShare(emails: parsed.valid) && parsed.invalid.isEmpty }
    private var options: ShareOptions { ShareOptions(includeChat: includeChat, includeQuestions: includeQuestions) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Share \u{201C}\(request.title)\u{201D}")
                .font(.title3.weight(.semibold))
                .lineLimit(2)
            Text("Sends the editable session to Zoho WorkDrive. The people you add open it in their own Greenroom, in Shared.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Label("Leaves this Mac", systemImage: "arrow.up.forward")
                .font(.system(size: 11))
                .foregroundStyle(Brand.netText)

            signInBlock

            VStack(alignment: .leading, spacing: 4) {
                Text("People").font(.callout.weight(.medium))
                TextField("Email addresses, separated by commas", text: $peopleText, axis: .vertical)
                    .lineLimit(1...3)
                    .textFieldStyle(.roundedBorder)
                if !parsed.invalid.isEmpty {
                    Text("Not an email address: \(parsed.invalid.joined(separator: ", "))")
                        .font(.caption).foregroundStyle(Brand.netText)
                } else if !parsed.valid.isEmpty {
                    Text(ShareAgoRules.people(parsed.valid.count)).font(.caption).foregroundStyle(.secondary)
                }
            }

            Picker("They can", selection: $role) {
                ForEach(ShareRole.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .help("Can edit lets them change their own copy and share it back. Your session is never changed.")

            TextField("Add a note (optional)", text: $note)
                .textFieldStyle(.roundedBorder)

            VStack(alignment: .leading, spacing: 6) {
                Text("What is included").font(.callout.weight(.medium))
                Text(estimate.map { "The recording, its layers, voices, edits and saved versions. About \(ShareSizeRules.bytesLine($0.bytes))." }
                     ?? "Working out the size\u{2026}")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle("Chat messages", isOn: $includeChat)
                    .help("The meeting chat saved beside the take.")
                Toggle("Audience questions, with names", isOn: $includeQuestions)
                    .help("Questions people sent in Stage mode, with the names they gave. Off unless you want them to have it.")
            }

            if let p = controller.problem {
                Label(p.message, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout).foregroundStyle(Brand.netText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("Cancel", action: done).keyboardShortcut(.cancelAction)
                Button("Share") {
                    controller.share(request, emails: parsed.valid, role: role, note: note, options: options)
                    done()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .tint(Brand.net)
                .disabled(!canShare || controller.job != nil)
                .help(controller.job != nil ? "Another share is uploading. Wait for it to finish." : "Upload and share with these people")
            }
        }
        .padding(20)
        .frame(width: 440)
        .task(id: options) {
            estimate = nil
            let folder = request.folder, o = options
            estimate = await Task.detached(priority: .utility) { ShareScanner.estimate(folder: folder, options: o) }.value
        }
        .onAppear {
            if let r = controller.record(for: request.folder.path) {
                role = r.role; includeChat = r.options.includeChat; includeQuestions = r.options.includeQuestions
            }
        }
    }

    @ViewBuilder private var signInBlock: some View {
        if controller.isSignedIn {
            if let a = controller.account {
                Text("Signed in to Zoho as \(a.name.isEmpty ? a.email : a.name)")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } else {
            HStack {
                Button {
                    Task { await controller.signInWithZoho() }
                } label: { Label("Sign in with Zoho", systemImage: "person.crop.circle.badge.checkmark") }
                .disabled(controller.signIn == .signingIn)
                if controller.signIn == .signingIn { ProgressView().controlSize(.small) }
            }
            if controller.cancelledSignIn {
                Text(ShareProblem.adminBlock.message.replacingOccurrences(of: "Your Zoho admin", with: "If Zoho said access is restricted, your Zoho admin"))
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Under the Share popover

/// "Share with a Greenroom user", or its status once shared.
struct ShareCardSection: View {
    let folderPath: String
    var openSheet: () -> Void
    @ObservedObject private var controller = ShareController.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider().padding(.vertical, 2)
            if let record = controller.record(for: folderPath) {
                managed(record)
            } else {
                Button(action: openSheet) {
                    Label("Share with a Greenroom user\u{2026}", systemImage: "person.2.fill").frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .help("Send the editable session through Zoho WorkDrive")
                Text("Leaves this Mac").font(.system(size: 11)).foregroundStyle(Brand.netText)
            }
        }
        .onAppear { controller.refreshChangeState(folderPath: folderPath) }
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
                Button("Add people\u{2026}", action: openSheet)
                Button("Stop sharing", role: .destructive) { controller.stopSharing(record) }
                    .help("Remove their access and delete the copy in WorkDrive. Copies already downloaded stay with them.")
            }
        }
        .controlSize(.small)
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
    var onSharedChanged: (String?) -> Void

    func body(content: Content) -> some View {
        content
            .onReceive(NotificationCenter.default.publisher(for: .sharedSessionsChanged)) { onSharedChanged($0.object as? String) }
            .sheet(item: $request) { r in ShareSheet(request: r, done: { request = nil }) }
    }
}
