//
//  SharedPage.swift
//  Greenroom
//
//  The Shared page (docs/specs/workdrive-sharing.md W40 to W47): sessions other people shared with me through WorkDrive.
//  It stands in the Sessions page's place when "Shared" is picked in the sidebar. Thin: states and words come from
//  SharedListRules, problems from ShareProblem.
//
import AppKit
import SwiftUI

struct SharedPage: View {
    @ObservedObject private var controller = ShareController.shared
    private let tick = Timer.publish(every: 60, on: .main, in: .common).autoconnect()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                content
            }
            .padding(24)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .task { await controller.refreshShared(force: true) }
        .onReceive(tick) { _ in Task { await controller.refreshShared() } }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Shared with me").font(.title2.weight(.semibold))
                Text(controller.lastRefresh.map { "Checked \(ShareAgoRules.line($0, now: Date()))" } ?? "Sessions other people shared through Zoho WorkDrive")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if controller.isRefreshing { ProgressView().controlSize(.small) }
            Button {
                Task { await controller.refreshShared(force: true) }
            } label: { Label("Refresh", systemImage: "arrow.clockwise") }
            .disabled(!controller.isSignedIn || controller.isRefreshing)
            .help("Look for new shares now")
        }
    }

    @ViewBuilder private var content: some View {
        if !controller.isSignedIn {
            VStack(alignment: .leading, spacing: 10) {
                if let p = controller.problem {
                    Label(p.message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Brand.netText)
                } else {
                    Text("Sign in with Zoho to see sessions shared with you.").foregroundStyle(.secondary)
                }
                Button { Task { await controller.signInWithZoho() } } label: {
                    Label("Sign in with Zoho", systemImage: "person.crop.circle.badge.checkmark")
                }
                .disabled(controller.signIn == .signingIn)
            }
        } else {
            if let p = controller.listProblem {
                Label(p.message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Brand.netText)
            }
            if controller.rows.isEmpty, controller.listProblem == nil {
                Text(controller.lastRefresh == nil ? "Looking\u{2026}" : "Nothing has been shared with you yet. When someone shares a session, it shows up here.")
                    .foregroundStyle(.secondary)
            }
            VStack(spacing: 0) {
                ForEach(controller.rows) { row in
                    SharedRowView(row: row, controller: controller)
                    if row.id != controller.rows.last?.id { Divider() }
                }
            }
        }
    }
}

private struct SharedRowView: View {
    let row: SharedRow
    @ObservedObject var controller: ShareController

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(row.entry.title).font(.headline).lineLimit(1)
                Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                stateLine
            }
            Spacer(minLength: 12)
            actions
        }
        .padding(.vertical, 10)
        .contentShape(Rectangle())
        .contextMenu {
            if let folder = row.localFolder {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: folder)]) }
            }
            Button("Remove from Shared") { controller.removeFromShared(row) }
        }
    }

    private var detail: String {
        var parts = ["from \(row.entry.fromName.isEmpty ? "someone" : row.entry.fromName)"]
        if let d = row.entry.sharedAt { parts.append(ShareAgoRules.line(d, now: Date())) }
        if let s = row.entry.lengthSeconds, s > 0 { parts.append(TimeFormatting.clock(s)) }
        if row.entry.sizeBytes > 0 { parts.append(ShareSizeRules.bytesLine(row.entry.sizeBytes)) }
        return parts.joined(separator: " \u{B7} ")
    }

    @ViewBuilder private var stateLine: some View {
        if row.entry.needsNewerGreenroom {
            Text("Made by a newer Greenroom. Update Greenroom to open it.").font(.caption).foregroundStyle(Brand.netText)
        } else if row.gone {
            Text("On this Mac. No longer shared with you in WorkDrive.").font(.caption).foregroundStyle(.secondary)
        } else if case .downloading(let f) = row.state {
            ProgressView(value: f).progressViewStyle(.linear).tint(Brand.net).frame(maxWidth: 220)
            Text(row.state.label).font(.caption).foregroundStyle(.secondary)
        } else if case .failed = row.state {
            Text(row.state.label).font(.caption).foregroundStyle(Brand.netText)
        } else {
            Text(row.state.label).font(.caption).foregroundStyle(row.state == .updated ? Brand.netText : Color.secondary)
        }
    }

    @ViewBuilder private var actions: some View {
        if row.entry.needsNewerGreenroom {
            EmptyView()
        } else {
            switch row.state {
            case .inWorkDrive:
                Button("Download and open") { controller.open(row) }
            case .downloading:
                Button("Cancel") { controller.cancelDownload(row.entry.remoteFolderID) }
            case .ready:
                Button("Open") { controller.open(row) }.buttonStyle(.borderedProminent)
            case .updated:
                Button("Update") { controller.download(row) }
                Button("Open") { controller.open(row) }
            case .failed:
                Button("Try again") { controller.download(row) }
            }
        }
    }
}
