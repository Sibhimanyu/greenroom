//
//  AccountSharedPage.swift
//  Greenroom
//
//  Sessions > "Shared in Greenroom" (docs/specs/accounts.md A5 to A7, docs/specs/workdrive-sharing.md W80 to W99): the sessions other
//  people shared with the signed-in account, one list. A row that carries the editable session says whether it is on this Mac and
//  offers "Open in editor" (it downloads first); every row opens a read-only look (video link, notes, questions, versions).
//  Nothing is downloaded until asked.
//
import AppKit
import SwiftUI

struct AccountSharedPage: View {
    @ObservedObject private var account = AccountStore.shared
    @ObservedObject private var library = LibraryClient.shared
    @ObservedObject private var share = ShareController.shared
    @State private var open: AccountRules.Row?
    private let tick = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    private func refresh(force: Bool = true) async {
        await library.refresh()
        await share.refreshShared(libraryRows: library.sharedRows, force: force)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let row = open {
                    AccountSharedDetail(row: row, back: { open = nil })
                } else {
                    header
                    content
                }
            }
            .padding(24)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .task { await refresh() }
        .onReceive(tick) { _ in Task { await refresh(force: false) } }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Shared in Greenroom").font(.title2.weight(.semibold))
                Text("Sessions other people shared with your Greenroom account").font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if share.isRefreshing { ProgressView().controlSize(.small) }
            Button { Task { await refresh() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
        }
    }

    @ViewBuilder private var content: some View {
        if !account.isSignedIn {
            VStack(alignment: .leading, spacing: 10) {
                Text("Sign in to Greenroom to see sessions other people shared with your email.").foregroundStyle(.secondary)
                if case .signingIn = account.state {
                    HStack { ProgressView().controlSize(.small); Text("Finish signing in in your browser\u{2026}") }
                } else {
                    Button { account.signIn() } label: { Label("Sign in to Greenroom", systemImage: "person.crop.circle.badge.checkmark") }
                }
                if let p = account.problem { Label(p, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Brand.netText) }
            }
        } else if let p = library.listProblem {
            Label(p, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Brand.netText)
        } else if let p = share.listProblem {
            Label(p.message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Brand.netText)
        }
        if account.isSignedIn, library.sharedRows.isEmpty, library.listProblem == nil {
            Text(library.loaded ? "Nothing has been shared with you yet. When someone shares a session with your email, it shows up here." : "Looking\u{2026}")
                .foregroundStyle(.secondary)
        }
        VStack(spacing: 0) {
            ForEach(library.sharedRows) { row in
                HStack(alignment: .center, spacing: 12) {
                    Button { open = row } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(row.title).font(.headline).lineLimit(1)
                                Text(AccountRules.rowLine(row)).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                                if row.hasPackage { packageLine(row) }
                            }
                            Spacer(minLength: 12)
                            if !row.youtubeID.isEmpty { Image(systemName: "play.rectangle").foregroundStyle(.secondary).help("Has a video") }
                            Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if row.hasPackage, let shared = share.row(for: row.id) { actions(shared) }
                }
                .padding(.vertical, 10)
                .contextMenu {
                    if let shared = share.row(for: row.id) {
                        if let folder = shared.localFolder {
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: folder)]) }
                        }
                        Button("Remove from this list") { share.removeFromShared(shared) }
                    }
                }
                if row.id != library.sharedRows.last?.id { Divider() }
            }
        }
    }

    @ViewBuilder private func packageLine(_ row: AccountRules.Row) -> some View {
        if let shared = share.row(for: row.id) {
            if shared.entry.needsNewerGreenroom {
                Text("Made by a newer Greenroom. Update Greenroom to open it.").font(.caption).foregroundStyle(Brand.netText)
            } else if case .downloading(let f) = shared.state {
                ProgressView(value: f).progressViewStyle(.linear).tint(Brand.net).frame(maxWidth: 220)
                Text(shared.state.label).font(.caption).foregroundStyle(.secondary)
            } else if case .failed = shared.state {
                Text(shared.state.label).font(.caption).foregroundStyle(Brand.netText)
            } else {
                Text(packageWords(shared, canEdit: row.canEdit)).font(.caption)
                    .foregroundStyle(shared.state == .updated ? Brand.netText : Color.secondary)
            }
        } else {
            Text("Editable session \u{B7} " + (row.canEdit ? "Can edit" : "Can view")).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func packageWords(_ r: SharedRow, canEdit: Bool) -> String {
        var parts = [canEdit ? "Can edit" : "Can view", r.state.label]
        if r.entry.sizeBytes > 0 { parts.append(ShareSizeRules.bytesLine(r.entry.sizeBytes)) }
        return parts.joined(separator: " \u{B7} ")
    }

    @ViewBuilder private func actions(_ r: SharedRow) -> some View {
        if r.entry.needsNewerGreenroom {
            EmptyView()
        } else {
            switch r.state {
            case .notDownloaded:
                Button("Open in editor") { share.openInEditor(r) }
            case .downloading:
                Button("Cancel") { share.cancelDownload(r.entry.sessionID) }
            case .ready:
                Button("Open in editor") { share.openInEditor(r) }.buttonStyle(.borderedProminent)
            case .updated:
                Button("Update") { share.download(r) }
                Button("Open in editor") { share.openInEditor(r) }
            case .failed:
                Button("Try again") { share.download(r) }
            }
        }
    }
}

private struct AccountSharedDetail: View {
    let row: AccountRules.Row
    let back: () -> Void
    @ObservedObject private var share = ShareController.shared
    @State private var detail: AccountRules.Detail?
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button(action: back) { Label("Shared in Greenroom", systemImage: "chevron.left") }.buttonStyle(.link)
            Text(row.title).font(.title2.weight(.semibold))
            Text(AccountRules.rowLine(row)).font(.callout).foregroundStyle(.secondary)
            if let d = detail {
                video(d)
                versions
                if !d.reactions.isEmpty {
                    Text("Audience reactions: " + AccountRules.reactionLine(d.reactions)).font(.callout)
                }
                if !d.crew.isEmpty {
                    Text("Crew: " + d.crew.map(\.name).joined(separator: ", ")).font(.callout).foregroundStyle(.secondary)
                }
                entries(d)
            } else if failed {
                Label("Couldn\u{2019}t open this session. Check your connection and try again.", systemImage: "exclamationmark.triangle.fill").foregroundStyle(Brand.netText)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task {
            detail = await LibraryClient.shared.detail(row.id)
            failed = detail == nil
        }
    }

    /// "Meera saved a new version" lines of the editable session; Open puts them in this Mac's copy and opens the editor.
    @ViewBuilder private var versions: some View {
        if row.hasPackage, let shared = share.row(for: row.id), let folder = shared.localFolder,
           let info = share.packageInfos[row.id], !info.versions.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("Saved versions").font(.callout.weight(.medium))
                SharedVersionsList(sessionID: row.id, folder: URL(fileURLWithPath: folder), info: info, controller: share)
            }
        }
    }

    @ViewBuilder private func video(_ d: AccountRules.Detail) -> some View {
        if let url = AccountRules.youtubeURL(d.youtubeID) {
            Button { NSWorkspace.shared.open(url) } label: { Label("Watch on YouTube", systemImage: "play.rectangle") }
        } else {
            Text("Video not uploaded yet.").font(.callout).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func entries(_ d: AccountRules.Detail) -> some View {
        if d.entries.isEmpty {
            Text("No notes or questions were saved for this session.").foregroundStyle(.secondary)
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
