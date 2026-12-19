//
//  ConnectionsSection.swift
//  Greenroom
//
//  Settings -> Account -> Connections (docs/specs/connections.md, phase 1): Zoom, YouTube and WorkDrive as the Greenroom account
//  holds them. Zoom's own app is the way in while Greenroom's own Zoom sign-in waits for Zoom's review
//  (`ZoomSignInAvailability`). Zoom and YouTube show this Mac's own state plus what the account holds; their sign-ins stay on
//  this Mac for now. WorkDrive's Connect and Disconnect are the existing ShareController paths (its own section below).
//
import SwiftUI

struct ConnectionsSection: View {
    @ObservedObject private var store = ConnectionsStore.shared
    private typealias R = ConnectionsRules

    var body: some View {
        Section("Connections") {
            Text("Connect once and every Mac signed in to this Greenroom account uses the same connections. Disconnecting on the web or on a Mac disconnects them everywhere.")
                .font(.callout).foregroundStyle(.secondary)
            ForEach(store.conflicts, id: \.self) { conflict($0) }
            zoomRow
            youtubeRow
            workDriveRow
            if let p = store.problem {
                Label(p, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Brand.netText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .task { await store.refresh() }
    }

    private func conflict(_ s: R.Service) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(R.conflictText(s), systemImage: "exclamationmark.triangle.fill").foregroundStyle(Brand.netText)
            HStack {
                Button(R.useAccountButton) { store.useAccount(s) }
                Button(R.keepThisMacButton) { store.keepThisMac(s) }
            }
            .controlSize(.small)
        }
        .padding(.vertical, 4)
    }

    private var zoomRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            LabeledContent("Zoom", value: R.statusLine(.zoom, row: store.listing?.row(.zoom), localSet: store.localSet(.zoom)))
            HStack(spacing: 10) {
                Button("Set up your own Zoom app") { CoordinatorController.shared?.openZoomSetupGuide(at: .zoomStep) }
                Button("Sign in with Zoom") { CoordinatorController.shared?.signInWithZoom() }
                    .unavailable(because: ZoomSignInAvailability.isComingSoon ? "Coming soon: waiting for Zoom\u{2019}s review. Until then, set up your own Zoom app." : nil)
                if ZoomSignInAvailability.isComingSoon {
                    Text("Coming soon: waiting for Zoom\u{2019}s review").font(.callout).foregroundStyle(.secondary)
                }
            }
            .controlSize(.small)
        }
    }

    private var youtubeRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            LabeledContent("YouTube", value: R.statusLine(.youtube, row: store.listing?.row(.youtube), localSet: store.localSet(.youtube)))
            Text(R.comingSoonNote).font(.callout).foregroundStyle(.secondary)
        }
    }

    private var workDriveRow: some View {
        LabeledContent("WorkDrive", value: R.statusLine(.workdrive, row: store.listing?.row(.workdrive), localSet: false))
    }
}
