//
//  CloudParts.swift
//  Greenroom
//
//  The drawn pieces of the cloud on the Sessions pages, with plain values in and closures out, so the off-screen render
//  (scripts/render/sessions-cloud.sh) draws the real thing: the status symbol, the Cloud card and the Versions list.
//  CloudViews.swift feeds them from the controllers. Amber marks what leaves the Mac (DESIGN.md).
//
import SwiftUI

// MARK: - Words and marks shared by the views

/// The status symbol with its words as help and as the accessibility label.
struct CloudSymbol: View {
    let status: CloudStatus

    var body: some View {
        Image(systemName: status.symbol)
            .foregroundStyle(status.presence == .onMacOnly ? AnyShapeStyle(.secondary) : AnyShapeStyle(Brand.net))
            .help(status.label)
            .accessibilityLabel(status.label)
    }
}

/// "Save to cloud" and friends as buttons, each off with its reason.
struct CloudCardView: View {
    let status: CloudStatus
    let actions: [CloudActionState]
    var run: (CloudAction) -> Void = { _ in }
    var cancelUpload: () -> Void = {}
    var needsSignIn = false
    var needsConnect = false
    var signIn: () -> Void = {}
    var connect: () -> Void = {}

    var body: some View {
        let s = status
        VStack(alignment: .leading, spacing: 8) {
            Divider().padding(.vertical, 2)
            HStack(spacing: 8) {
                CloudSymbol(status: s)
                Text(s.label).font(.callout)
                Spacer(minLength: 0)
                if let v = s.versionsLabel { Text(v).font(.caption).foregroundStyle(.secondary) }
            }
            if s.isShared {
                Label(s.sharedLabel, systemImage: s.sharedSymbol).font(.caption).foregroundStyle(.secondary)
            }
            if let f = s.uploading {
                ProgressView(value: f).progressViewStyle(.linear).tint(Brand.net)
                Button("Cancel upload", action: cancelUpload).controlSize(.small)
            } else if let problem = s.problem, !s.inCloud {
                Text(problem).font(.callout).foregroundStyle(Brand.netText).fixedSize(horizontal: false, vertical: true)
            } else if let line = s.attemptLine {
                Text(line).font(.callout).foregroundStyle(s.remote.isStopped ? Brand.netText : .secondary).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 6) {
                ForEach(actions) { a in
                    Button(role: a.action.isDestructive ? .destructive : nil) { run(a.action) } label: {
                        Label(a.action.rawValue, systemImage: a.action.symbol)
                    }
                    .unavailable(because: a.reason)
                }
            }
            if let reason = actions.first(where: { $0.action == .saveToCloud && !$0.enabled })?.reason {
                Text(reason).font(.caption).foregroundStyle(ShareInk.body).fixedSize(horizontal: false, vertical: true)
                if needsConnect {
                    Button(action: connect) { Label("Connect WorkDrive", systemImage: "externaldrive.badge.icloud") }
                } else if needsSignIn {
                    Button(action: signIn) { Label("Sign in to Greenroom", systemImage: "person.crop.circle.badge.checkmark") }
                }
            }
        }
    }
}

/// The Versions section: who saved each, when, where it is kept, which is the latest and which Watch is showing.
struct VersionsListView: View {
    let rows: [VersionRow]
    /// Why some of this Mac's versions are not in the cloud yet ("Your versions will be sent when you connect WorkDrive."), or the
    /// person's own edit-access line.
    var note: String?
    var fetching: String?
    var you = ""
    var now: Date?
    var open: (VersionRow) -> Void = { _ in }
    @State private var showAll = false

    var body: some View {
        if !rows.isEmpty || note != nil {
            VStack(alignment: .leading, spacing: 6) {
                Divider().padding(.vertical, 2)
                Text("Versions").font(.callout.weight(.medium))
                if let note {
                    Label(note, systemImage: "clock").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if let now { list(now) } else {
                    TimelineView(.periodic(from: .now, by: 60)) { context in list(context.date) }
                }
                if rows.count > 4 {
                    Button(showAll ? "Show fewer" : "Show all \(rows.count)") { showAll.toggle() }
                        .buttonStyle(.link).font(.caption)
                }
            }
        }
    }

    private func list(_ date: Date) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(showAll ? rows : Array(rows.prefix(4))) { row in line(row, now: date) }
        }
    }

    private func line(_ row: VersionRow, now: Date) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: row.place.symbol)
                .foregroundStyle(row.place == .thisMac ? AnyShapeStyle(.secondary) : AnyShapeStyle(Brand.net))
                .frame(width: 16)
                .help(row.place.rawValue)
                .accessibilityLabel(row.place.rawValue)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(row.name ?? "Saved version").font(.callout).lineLimit(1)
                    if row.isLatest { tag("Latest") }
                    if row.isOpen { tag("Showing now") }
                }
                Text(VersionRows.line(row, now: now, you: you)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button(fetching == row.id ? "Opening\u{2026}" : "Open") { open(row) }
                .controlSize(.small)
                .unavailable(because: fetching != nil ? "Another version is opening." : nil)
        }
    }

    private func tag(_ text: String) -> some View {
        Text(text).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
            .padding(.horizontal, 6).padding(.vertical, 1).background(Capsule().fill(Color.secondary.opacity(0.14)))
    }
}

/// The Renders list: videos people sent to the session from their exports, and which one plays on the web and goes to YouTube.
/// Choosing is for the owner and people who can edit.
struct RendersListView: View {
    let rows: [DirectEditRules.RenderRow]
    var canChoose = true
    var use: (DirectEditRules.RenderRow) -> Void = { _ in }

    var body: some View {
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Divider().padding(.vertical, 2)
                Text("Renders").font(.callout.weight(.medium))
                ForEach(rows) { row in
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: row.isSending ? "arrow.up.circle" : "film")
                            .foregroundStyle(Brand.net).frame(width: 16)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(row.name).font(.callout).lineLimit(1).truncationMode(.middle)
                            Text(row.line).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        if row.isUsed {
                            Text(DirectEditRules.usedRenderTitle).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                                .padding(.horizontal, 6).padding(.vertical, 1).background(Capsule().fill(Color.secondary.opacity(0.14)))
                        } else if canChoose && !row.isSending {
                            Button(DirectEditRules.useRenderTitle) { use(row) }.controlSize(.small)
                        }
                    }
                }
            }
        }
    }
}
