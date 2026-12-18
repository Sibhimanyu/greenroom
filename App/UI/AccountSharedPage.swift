//
//  AccountSharedPage.swift
//  Greenroom
//
//  Sessions > "Shared in Greenroom" (docs/specs/accounts.md A5 to A7, minimum): the sessions other people shared with the signed-in
//  account, and a read-only look at one. Nothing is downloaded until a row is opened; the video opens in the browser.
//
import AppKit
import SwiftUI

struct AccountSharedPage: View {
    @ObservedObject private var account = AccountStore.shared
    @ObservedObject private var library = LibraryClient.shared
    @State private var open: AccountRules.Row?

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
        .task { await library.refresh() }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Shared with me").font(.title2.weight(.semibold))
                Text("Sessions other people shared with your Greenroom account").font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Button { Task { await library.refresh() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
        }
    }

    @ViewBuilder private var content: some View {
        if let p = library.listProblem {
            Label(p, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Brand.netText)
        }
        if library.sharedRows.isEmpty, library.listProblem == nil {
            Text(library.loaded ? "Nothing has been shared with you yet. When someone shares a session with your email, it shows up here." : "Looking\u{2026}")
                .foregroundStyle(.secondary)
        }
        VStack(spacing: 0) {
            ForEach(library.sharedRows) { row in
                Button { open = row } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(row.title).font(.headline).lineLimit(1)
                            Text(AccountRules.rowLine(row)).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 12)
                        if !row.youtubeID.isEmpty { Image(systemName: "play.rectangle").foregroundStyle(.secondary).help("Has a video") }
                        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if row.id != library.sharedRows.last?.id { Divider() }
            }
        }
    }
}

private struct AccountSharedDetail: View {
    let row: AccountRules.Row
    let back: () -> Void
    @State private var detail: AccountRules.Detail?
    @State private var failed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button(action: back) { Label("Shared with me", systemImage: "chevron.left") }.buttonStyle(.link)
            Text(row.title).font(.title2.weight(.semibold))
            Text(AccountRules.rowLine(row)).font(.callout).foregroundStyle(.secondary)
            if let d = detail {
                video(d)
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
