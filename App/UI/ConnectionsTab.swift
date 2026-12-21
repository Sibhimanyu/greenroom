//
//  ConnectionsTab.swift
//  Greenroom
//
//  Settings -> Connections (docs/specs/connections-ux.md): Zoom, YouTube and WorkDrive as connectors. One list on the left with
//  each connector's live status; the right shows the chosen connector's page. Every page has the same skeleton: a header
//  (neutral icon, name, status, who it is connected as, one primary action), "your own app", then that service's own
//  behaviour settings. Zoom's and YouTube's pages are the old Zoom and YouTube tabs (`ZoomPageContent`,
//  `YouTubePageContent`) with the header on top; WorkDrive's is the old Account > WorkDrive section.
//
//  Signed out of Greenroom the connectors still work, on this Mac only. Zoom's own sign-in is Coming soon
//  (`ZoomSignInAvailability`); the own Zoom app is the way in until then (docs/specs/connections.md).
//  Pure words and states are in `ConnectionsRules`; the pieces that take plain values are in `ConnectionsPieces.swift`.
//
import AppKit
import SwiftUI

/// Which connector's page the Connections tab shows. A deep link ("zoom", "youtube", "workdrive") sets it before the tab opens.
@MainActor
final class ConnectionsNav: ObservableObject {
    static let shared = ConnectionsNav()
    @Published var selected: ConnectionsRules.Service = .zoom
}

struct ConnectionsTab: View {
    @EnvironmentObject private var coordinator: CoordinatorController
    @ObservedObject private var nav = ConnectionsNav.shared
    @ObservedObject private var store = ConnectionsStore.shared
    @ObservedObject private var account = AccountStore.shared
    @ObservedObject private var share = ShareController.shared
    private typealias R = ConnectionsRules

    private var accountAvailable: Bool { SettingsTabs.buildHasAccount }
    private var signedIn: Bool { account.isSignedIn }

    private func state(_ s: R.Service) -> R.ConnectorState {
        R.connectorState(ready: ready(s), signedIn: signedIn, accountAvailable: accountAvailable)
    }

    private func ready(_ s: R.Service) -> Bool {
        switch s {
        case .zoom: return coordinator.zoomRouteChoice.tone == .good
        case .youtube: return coordinator.youtubePage.readyToUpload
        case .workdrive: return share.isConnected
        }
    }

    private var items: [ConnectorRowItem] {
        R.listed(accountAvailable: accountAvailable).map { ConnectorRowItem(service: $0, state: accountHeld($0)) }
    }

    /// WorkDrive and YouTube are held by the account: with nobody signed in they are "Set up needed" (sign in first),
    /// never "On this Mac only".
    private func accountHeld(_ s: R.Service) -> R.ConnectorState {
        (s == .workdrive && !signedIn) || (s == .youtube && !signedIn && !ready(s)) ? .setUpNeeded : state(s)
    }
    private var youtubeAware: R.ConnectorState { accountHeld(.youtube) }

    var body: some View {
        ConnectionsShell(items: items,
                         selected: $nav.selected,
                         showsSignedOutLine: accountAvailable && !signedIn,
                         onSignIn: { coordinator.openSettings(tab: "account") }) {
            VStack(spacing: 0) {
                if !store.conflicts.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(store.conflicts, id: \.self) { conflict($0) }
                    }
                    .padding(.horizontal, 20).padding(.top, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if signedIn && nav.selected.hasOwnApp {
                    Picker("App keys", selection: Binding(
                        get: { store.keySharing(nav.selected) ?? .macOnly },
                        set: { store.setKeySharing($0, for: nav.selected) })) {
                        Text("Keep on this Mac only").tag(ConnectionsRules.KeySharing.macOnly)
                        Text("Save to account").tag(ConnectionsRules.KeySharing.account)
                    }.pickerStyle(.menu).padding(.horizontal, 20).padding(.top, 12)
                }
                page
            }
        }
        .task {
            guard accountAvailable else { return }
            await store.refresh(); await account.refresh(); await share.refreshConnection()
            // Looked at again every 30 s while Settings is open, so a change made on the web shows here (CM19).
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: UInt64(ShareConnectRules.refreshEvery * 1_000_000_000))
                if Task.isCancelled { break }
                await share.refreshConnectionIfDue(); await store.refresh()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            guard accountAvailable else { return }
            Task { await share.refreshConnectionIfDue(activated: true); await store.refresh() }
        }
    }

    @ViewBuilder private var page: some View {
        switch nav.selected {
        case .zoom: ZoomSettingsTab(header: zoomHeader)
        case .youtube: YouTubeSettingsTab(header: youtubeHeader)
        case .workdrive: WorkDriveConnectorPage(share: share, header: workDriveHeader)
        }
    }

    // MARK: Headers

    private var zoomHeader: AnyView {
        let choice = coordinator.zoomRouteChoice
        let entry = coordinator.zoomSetupEntry
        return AnyView(ConnectorHeader(service: .zoom, state: state(.zoom), line: "\(choice.selected.title) \u{00B7} \(choice.status)",
                                       note: choice.signInComingSoon ? R.zoomSignInSoon : nil) {
            Button(entry.title) { coordinator.openZoomSetupGuide(at: entry.spot) }
                .buttonStyle(.borderedProminent).tint(Brand.buttonFill)
                .help("Opens the setup guide\u{2019}s Zoom step, where the keys, scopes and the step-by-step setup live.")
        })
    }

    private var youtubeHeader: AnyView {
        let page = coordinator.youtubePage
        return AnyView(ConnectorHeader(service: .youtube, state: youtubeAware, line: page.status) { EmptyView() })
    }

    private var workDriveHeader: AnyView {
        AnyView(ConnectorHeader(service: .workdrive, state: accountHeld(.workdrive), line: WorkDriveConnectorPage.line(share, signedIn: signedIn)) {
            WorkDriveConnectorPage.primary(share, signedIn: signedIn)
        })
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
    }
}

// MARK: - WorkDrive

/// Where sharing keeps the sessions: the account's own Zoho WorkDrive, connected once. Server-held, so Connect and Disconnect are
/// `ShareController`'s existing paths. People shared with never see it.
struct WorkDriveConnectorPage: View {
    @ObservedObject var share: ShareController
    var header: AnyView
    #if DEBUG
    @State private var testLines: [String] = []
    @State private var testing = false
    #endif

    static func line(_ share: ShareController, signedIn: Bool) -> String {
        guard signedIn else { return "Sign in to Greenroom first: WorkDrive is kept in your account." }
        switch share.connection {
        case .connected(let region): return region.map { "Zoho WorkDrive \u{00B7} \($0.label)" } ?? "Zoho WorkDrive"
        case .connecting: return "Finish in your browser\u{2026}"
        case .notSetUp: return ShareProblem.notSetUp.message
        case .unknown, .notConnected: return "Not connected"
        }
    }

    @ViewBuilder static func primary(_ share: ShareController, signedIn: Bool) -> some View {
        if signedIn {
            switch share.connection {
            case .connected:
                Button("Disconnect") { Task { await share.disconnectWorkDrive() } }
                    .help("Forgets the connection on the Greenroom service. Sessions already shared stop opening until you connect again.")
            case .connecting:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Button("Cancel") { share.cancelConnecting() }
                }
            case .notSetUp:
                EmptyView()
            case .unknown, .notConnected:
                Button("Connect WorkDrive") { share.connectWorkDrive() }
                    .buttonStyle(.borderedProminent).tint(Brand.buttonFill)
            }
        }
    }

    var body: some View {
        WorkDriveContent(header: header, problem: share.problem?.message, extra: extra)
    }

    private var extra: AnyView? {
        #if DEBUG
        return AnyView(VStack(alignment: .leading, spacing: 6) {
            Button(testing ? "Testing\u{2026}" : "Test WorkDrive") {
                testing = true
                testLines = []
                Task {
                    testLines = await WorkDriveDebugTest.run(client: share.client, signedIn: share.isConnected)
                    testing = false
                }
            }
            .disabled(testing || !share.isConnected)
            .help("Developer: makes a test folder in your WorkDrive, uploads a made-up file, downloads it back and deletes the folder")
            ForEach(Array(testLines.enumerated()), id: \.offset) { _, line in
                Text(line).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            }
        })
        #else
        return nil
        #endif
    }
}
