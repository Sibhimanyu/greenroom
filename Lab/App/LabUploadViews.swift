//
//  LabUploadViews.swift
//
//  Uploading and sharing on screen (docs/specs/lab-web.md LW3, LW6): the line under a session's top bar, the sheet that
//  leads from a press on Upload to the upload, the Share sheet, and the questions asked first. The strip and the two
//  sheets' insides take plain values so they can be drawn off-screen.
//
import SwiftUI

// MARK: - The session page's line

struct LabUploadStrip: View {
    let state: LabUploadState
    let items: [LabCloudMenuItem]
    var available = true
    var perform: (LabCloudAction) -> Void = { _ in }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).labIcon(14, .semibold).foregroundStyle(tint).accessibilityHidden(true)
            Text(available ? LabCloudRules.line(state) : LabCloudRules.unavailableLine).font(.lab(.small, .semibold)).lineLimit(2)
                .foregroundStyle(isError ? LabColor.red : LabColor.ink)
                .fixedSize(horizontal: false, vertical: true)
                .layoutPriority(1)
            if let fraction { LabProgressBar(fraction: fraction).frame(maxWidth: 220) }
            Spacer(minLength: 8)
            ForEach(items, id: \.title) { item in
                Button(item.title) { perform(item.action) }
                    .buttonStyle(.labPill(kind(item.action), .small))
                    .unavailable(because: item.reason)
                    .fixedSize()
            }
        }
        .padding(.horizontal, LabSpace.page)
        .padding(.vertical, 8)
        .frame(minHeight: 50)
        .overlay(alignment: .bottom) { Rectangle().fill(LabColor.line).frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("WorkDrive")
    }

    private var isError: Bool { if case .failed = state { return true } else { return false } }

    private var fraction: Double? {
        switch state {
        case .preparing(let p): return p
        case .uploading(let done, let total): return ShareProgressRules.fraction(done: done, total: total)
        default: return nil
        }
    }

    private var symbol: String {
        switch state {
        case .none: return "laptopcomputer"
        case .uploaded(changed: false): return "checkmark.circle.fill"
        case .uploaded(changed: true): return "arrow.triangle.2.circlepath"
        case .failed: return "exclamationmark.triangle.fill"
        case .paused: return "pause.circle"
        case .waitingAccount, .waitingRecording, .queued: return "clock"
        case .preparing, .uploading: return "arrow.up.circle"
        }
    }

    private var tint: Color {
        switch state {
        case .uploaded(changed: false): return LabColor.liveText
        case .uploaded(changed: true): return LabColor.amber
        case .failed: return LabColor.red
        default: return LabColor.muted
        }
    }

    private func kind(_ action: LabCloudAction) -> LabPillStyle.Kind {
        switch action {
        case .upload, .uploadAgain, .tryAgain, .connect, .resume: return .main
        case .share: if case .uploaded(changed: false) = state { return .main } else { return .quiet }
        case .pause, .cancel, .openWeb: return .quiet
        }
    }
}

struct LabProgressBar: View {
    let fraction: Double

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(LabColor.quietDeep)
                Capsule().fill(LabColor.live).frame(width: max(6, g.size.width * min(1, max(0, fraction))))
            }
        }
        .frame(height: 6)
        .accessibilityElement()
        .accessibilityLabel("Upload progress")
        .accessibilityValue(LabCloudRules.percent(fraction))
    }
}

/// The session page's strip, wired to the cloud.
struct LabSessionCloudStrip: View {
    @ObservedObject var cloud: LabCloud
    let folder: URL
    let title: String
    let hasTakes: Bool

    var body: some View {
        let path = folder.path
        let state = cloud.uploads.state(path)
        LabUploadStrip(state: state,
                       items: LabCloudRules.actions(state, hasCopy: cloud.uploads.hasCopy(path),
                                                    recording: cloud.uploads.recording, hasTakes: hasTakes, available: cloud.available),
                       available: cloud.available) {
            cloud.perform($0, folder: folder, title: title)
        }
        // Looked at again now and then: notes and names change while the page is open.
        .task(id: cloud.uploads.record(path)?.lastUpdated) {
            while !Task.isCancelled {
                await cloud.uploads.checkChanged(path)
                try? await Task.sleep(nanoseconds: 10_000_000_000)
            }
        }
    }
}

// MARK: - Upload

struct LabUploadSheetBody: View {
    let title: String
    var bytes: Int64?
    let step: LabUploadStep
    var linking: LabLinking?
    var problem: String?
    var cancel: () -> Void = {}
    var go: () -> Void = {}
    var openAgain: () -> Void = {}
    var copyLink: () -> Void = {}

    var body: some View {
        LabDialog(title: "Upload to WorkDrive", message: title) {
            VStack(alignment: .leading, spacing: 12) {
                Text(LabUploadGate.sizeLine(bytes)).font(.lab(.body, .semibold)).fixedSize(horizontal: false, vertical: true)
                if step == .waitingBrowser {
                    if let linking { LabSignInWaiting(linking: linking, openAgain: openAgain, copyLink: copyLink) }
                    else { waiting("Opening your browser\u{2026}") }
                } else if step == .checking && problem == nil || step == .connecting {
                    waiting(LabUploadGate.line(step))
                } else if step != .checking {
                    Text(LabUploadGate.line(step)).font(.lab(.small)).foregroundStyle(LabColor.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let problem {
                    Text(problem).font(.lab(.small)).foregroundStyle(LabColor.red).fixedSize(horizontal: false, vertical: true)
                }
            }
        } buttons: {
            Spacer()
            Button("Cancel", action: cancel).buttonStyle(.labPill()).keyboardShortcut(.cancelAction)
            if let action = LabUploadGate.buttonTitle(step) ?? (step == .checking && problem != nil ? "Try again" : nil) {
                Button(action, action: go).buttonStyle(.labPill(.main)).keyboardShortcut(.defaultAction)
            }
        }
    }

    private func waiting(_ words: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            ProgressView().controlSize(.small)
            Text(words).font(.lab(.small)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// From a press on Upload to the upload: sign in, connect, go. Once the person has pressed, the steps lead on by themselves.
struct LabUploadSheet: View {
    @ObservedObject var cloud: LabCloud
    let request: LabUploadRequest
    @State private var bytes: Int64?
    @State private var going = false

    var body: some View {
        let step = cloud.uploadStep
        LabUploadSheetBody(title: request.title, bytes: bytes, step: step, linking: cloud.account.linking,
                           problem: cloud.account.problem ?? cloud.connections.problem,
                           cancel: cancel, go: go,
                           openAgain: { cloud.account.openAgain() }, copyLink: { cloud.account.copyLink() })
            .task {
                let folder = request.folder
                bytes = await Task.detached { ShareScanner.estimate(folder: folder, skip: Set(LabWebCopies.pathsNotToUpload(session: folder))) }.value
                await cloud.connections.refresh()
            }
            .onChange(of: step) { _, new in
                guard going else { return }
                if new == .ready { start() }
                else if new == .connect { cloud.connections.connect() }
            }
    }

    private func go() {
        switch cloud.uploadStep {
        case .ready: start()
        case .signIn: going = true; cloud.account.signIn()
        case .connect: going = true; cloud.connections.connect()
        case .checking: Task { await cloud.account.refresh(); await cloud.connections.refresh() }
        case .waitingBrowser, .connecting, .notSetUp: break
        }
    }

    private func start() {
        cloud.uploads.press(folder: request.folder, title: request.title)
        cloud.uploadRequest = nil
    }

    private func cancel() {
        if cloud.account.linking != nil || cloud.account.starting { cloud.account.cancelSignIn() }
        cloud.connections.cancelConnect()
        cloud.uploadRequest = nil
    }
}

// MARK: - Share

struct LabShareSheetBody: View {
    let title: String
    var people: [SharePerson]?
    var deliveries: [String: InviteDelivery] = [:]
    var busy = false
    var problem: String?
    var copied = false
    @Binding var typed: String
    @Binding var role: ShareRole
    var add: () -> Void = {}
    var setRole: (SharePerson, ShareRole) -> Void = { _, _ in }
    var remove: (SharePerson) -> Void = { _ in }
    var copyLink: () -> Void = {}
    var stop: () -> Void = {}
    var done: () -> Void = {}

    private static let roles: [(value: ShareRole, title: String)] = [ShareRole.viewer, .editor].map { ($0, $0.title) }

    var body: some View {
        LabDialog(title: "Share", message: title, width: 500) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    TextField("Add people by email", text: $typed)
                        .textFieldStyle(.lab(height: 38))
                        .onSubmit(add)
                        .accessibilityLabel("Email addresses")
                    LabPickButton(title: "Access", selection: $role, options: Self.roles, size: .medium)
                    Button("Share", action: add).buttonStyle(.labPill(.main, .medium))
                        .disabled(busy || typed.trimmingCharacters(in: .whitespaces).isEmpty)
                        .fixedSize()
                }
                if let problem {
                    Text(problem).font(.lab(.small)).foregroundStyle(LabColor.red).fixedSize(horizontal: false, vertical: true)
                }
                list
                Text(LabCloudRules.restrictedNote).font(.lab(.small)).foregroundStyle(LabColor.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } buttons: {
            Button(copied ? "Link copied" : "Copy link", action: copyLink).buttonStyle(.labPill())
            if people?.isEmpty == false {
                Button("Stop sharing\u{2026}", action: stop).buttonStyle(.labPill()).disabled(busy)
            }
            if busy { ProgressView().controlSize(.small) }
            Spacer()
            Button("Done", action: done).buttonStyle(.labPill(.main)).keyboardShortcut(.cancelAction)
        }
    }

    @ViewBuilder private var list: some View {
        if let people {
            if people.isEmpty {
                Text("Not shared with anyone yet.").font(.lab(.small)).foregroundStyle(LabColor.muted)
            } else if people.count > 4 {
                ScrollView { rows(people) }.frame(height: 264)
            } else {
                rows(people)
            }
        } else if problem == nil {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Loading\u{2026}").font(.lab(.small))
            }
        }
    }

    private func rows(_ people: [SharePerson]) -> some View {
        VStack(spacing: 6) {
            ForEach(people) { person in
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(person.email).font(.lab(.body, .medium)).lineLimit(1).truncationMode(.middle)
                        if let delivery = deliveries[person.email] {
                            let line = ShareConnectRules.deliveryLine(delivery)
                            Text(line.text).font(.lab(.caption)).foregroundStyle(line.tone == .ok ? LabColor.liveText : LabColor.red)
                                .fixedSize(horizontal: false, vertical: true)
                        } else if person.needsConnect {
                            Text("Needs to connect WorkDrive to edit").font(.lab(.caption)).foregroundStyle(LabColor.amber)
                        }
                    }
                    Spacer(minLength: 8)
                    LabPickButton(title: "Access for \(person.email)",
                                  selection: Binding(get: { person.role }, set: { setRole(person, $0) }), options: Self.roles)
                        .disabled(busy)
                    Button { remove(person) } label: { Image(systemName: "xmark").labIcon(12, .semibold) }
                        .buttonStyle(.labPill(.white, .small, round: true))
                        .disabled(busy)
                        .help("Remove \(person.email)")
                        .accessibilityLabel("Remove \(person.email)")
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .labCard(corner: LabRadius.note)
            }
        }
    }
}

struct LabShareSheet: View {
    @ObservedObject var cloud: LabCloud
    @StateObject private var model: LabShareModel
    private let request: LabShareRequest
    @State private var typed = ""
    @State private var role = ShareRole.viewer
    @State private var copied = false
    @State private var asking: Ask?

    private enum Ask: Identifiable {
        case remove(SharePerson), stop
        var id: String { if case .remove(let p) = self { return p.email } else { return "stop" } }
    }

    init(cloud: LabCloud, request: LabShareRequest) {
        self.cloud = cloud
        self.request = request
        _model = StateObject(wrappedValue: cloud.shareModel(request))
    }

    var body: some View {
        LabShareSheetBody(title: request.title, people: model.people, deliveries: model.deliveries, busy: model.busy,
                          problem: model.problem, copied: copied, typed: $typed, role: $role,
                          add: add,
                          setRole: { person, role in Task { await model.setRole(person, role) } },
                          remove: { asking = .remove($0) },
                          copyLink: copyLink,
                          stop: { asking = .stop },
                          done: { cloud.shareRequest = nil })
            .task { await model.load() }
            .sheet(item: $asking) { ask in
                switch ask {
                case .remove(let person):
                    LabAskDialog(title: "Remove this person?", message: "\(person.email) will no longer see this recording.",
                                 confirm: "Remove", destructive: true, cancel: { asking = nil }) {
                        asking = nil
                        Task { await model.remove(person) }
                    }
                case .stop:
                    LabAskDialog(title: "Stop sharing?",
                                 message: "Nobody else will see this recording. It stays in your WorkDrive.",
                                 confirm: "Stop sharing", destructive: true, cancel: { asking = nil }) {
                        asking = nil
                        Task { await model.stopSharing() }
                    }
                }
            }
    }

    private func add() {
        Task { if await model.add(typed, role: role) { typed = "" } }
    }

    private func copyLink() {
        guard let url = cloud.link(request.sessionID) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.absoluteString, forType: .string)
        copied = true
    }
}

// MARK: - Asked first

struct LabCloudConfirmDialog: View {
    let ask: LabCloudConfirm
    /// An upload is running, or a finished copy is already there (for a canceled update).
    var uploading = false
    var hasCopy = false
    var cancel: () -> Void = {}
    var confirm: () -> Void = {}

    var body: some View {
        switch ask {
        case .signOut:
            LabAskDialog(title: "Sign out of Greenroom Lab?",
                         message: uploading ? "The upload waits until you sign in again. Your recordings stay on this Mac."
                             : "Your recordings stay on this Mac, and uploads stay in your WorkDrive.",
                         confirm: "Sign out", cancel: cancel, action: confirm)
        case .disconnect:
            LabAskDialog(title: "Disconnect WorkDrive?",
                         message: "Greenroom uses the same connection, so it is disconnected there too. Uploads wait until you connect again.",
                         confirm: "Disconnect", destructive: true, cancel: cancel, action: confirm)
        case .cancelUpload(_, let title):
            LabDialog(title: "Cancel this upload?",
                      message: hasCopy ? "The copy of \u{201C}\(title)\u{201D} already in your WorkDrive stays as it was."
                          : "The part of \u{201C}\(title)\u{201D} already uploaded goes to your WorkDrive Trash. The recording stays on this Mac.") {
            } buttons: {
                Spacer()
                Button("Keep uploading", action: cancel).buttonStyle(.labPill()).keyboardShortcut(.cancelAction)
                Button("Cancel upload", action: confirm).buttonStyle(.labPill(.stop))
            }
        }
    }
}

extension View {
    /// The upload, share and confirm sheets, over the main window.
    func labCloudSheets(_ cloud: LabCloud) -> some View {
        modifier(LabCloudSheets(cloud: cloud))
    }
}

private struct LabCloudSheets: ViewModifier {
    @ObservedObject var cloud: LabCloud

    func body(content: Content) -> some View {
        content
            .background { Color.clear.sheet(item: $cloud.uploadRequest) { LabUploadSheet(cloud: cloud, request: $0) } }
            .background { Color.clear.sheet(item: $cloud.shareRequest) { LabShareSheet(cloud: cloud, request: $0) } }
            .background {
                Color.clear.sheet(item: $cloud.confirm) { ask in
                    var path = ""
                    if case .cancelUpload(let p, _) = ask { path = p }
                    return LabCloudConfirmDialog(ask: ask, uploading: cloud.uploads.active != nil,
                                                 hasCopy: cloud.uploads.hasCopy(path), cancel: { cloud.confirm = nil }) {
                        cloud.confirm = nil
                        switch ask {
                        case .signOut: cloud.account.signOut()
                        case .disconnect: Task { await cloud.connections.disconnect() }
                        case .cancelUpload(let p, _): cloud.uploads.cancel(p)
                        }
                    }
                }
            }
    }
}
