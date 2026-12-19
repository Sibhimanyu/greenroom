//
//  AccountSettingsTab.swift
//  Greenroom
//
//  Settings -> Account: the Greenroom sign-in (docs/specs/accounts.md A3). "Sign in to Greenroom" opens the browser to link this
//  Mac; signed in shows the name and email and Sign out. Also the sidebar chip that opens this tab.
//
import SwiftUI

struct AccountSettingsTab: View {
    @ObservedObject private var account = AccountStore.shared
    @ObservedObject private var library = LibraryClient.shared
    @ObservedObject private var share = ShareController.shared
    #if DEBUG
    @State private var testLines: [String] = []
    @State private var testing = false
    #endif

    /// The browsers that can open a web page, for "Open in".
    static func browsers(for page: URL) -> [URL] {
        NSWorkspace.shared.urlsForApplications(toOpen: page).filter { !$0.path.contains("/Greenroom") }
    }

    var body: some View {
        Form {
            switch account.state {
            case .signedOut:
                Section("Account") {
                    Text("Sign in to keep your sessions in your Greenroom account and to see sessions other people shared with you.")
                        .foregroundStyle(.secondary)
                    Button("Sign in to Greenroom") { account.signIn() }
                        .buttonStyle(.borderedProminent)
                    if let problem = account.problem {
                        Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Brand.netText)
                    }
                }
            case .signingIn(let code):
                Section("Account") {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("Finish signing in in your browser\u{2026}")
                        Spacer()
                        Button("Cancel") { account.cancel() }
                    }
                    if !code.isEmpty {
                        Text("The page shows the code \(code).").font(.callout).foregroundStyle(.secondary)
                    }
                    if let page = account.linkPage {
                        // The browser didn't come up? Open the same page again, in a browser of your choice, or copy it.
                        HStack(spacing: 8) {
                            Text("Nothing opened?").font(.callout).foregroundStyle(.secondary)
                            Button("Open again") { NSWorkspace.shared.open(page) }
                            Menu("Open in") {
                                ForEach(Self.browsers(for: page), id: \.self) { app in
                                    Button(FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")) {
                                        NSWorkspace.shared.open([page], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
                                    }
                                }
                            }
                            .fixedSize()
                            Button("Copy link") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(page.absoluteString, forType: .string)
                            }
                        }
                        .controlSize(.small)
                    }
                }
            case .signedIn(let profile):
                Section("Account") {
                    LabeledContent("Name", value: profile.name)
                    LabeledContent("Email", value: profile.email)
                    Button("Sign out") { account.signOut() }
                    if let problem = library.saveProblem {
                        Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Brand.netText)
                    }
                    Text("Sign out also removes this Mac from your account. Your other Macs are listed on the web.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                ConnectionsSection()
                workDriveSection
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .task { await account.refresh(); await share.refreshConnection() }
    }

    /// Where sharing keeps the sessions: the account's own Zoho WorkDrive, connected once. People shared with never see it.
    @ViewBuilder private var workDriveSection: some View {
        Section("WorkDrive") {
            Text("Sessions you save to the cloud or share are stored in your own Zoho WorkDrive, so recordings go straight there and never through Greenroom\u{2019}s servers. Connect it once. The people you share with only need a Greenroom sign-in.")
                .font(.callout).foregroundStyle(.secondary)
            switch share.connection {
            case .connected(let region):
                LabeledContent("Status", value: region.map { "Connected (\($0.label))" } ?? "Connected")
                Button("Disconnect WorkDrive") { Task { await share.disconnectWorkDrive() } }
                    .help("Forgets the connection on the Greenroom service. Sessions already shared stop opening until you connect again.")
            case .connecting:
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Finish in your browser\u{2026}")
                    Spacer()
                    Button("Cancel") { share.cancelConnecting() }
                }
            case .notSetUp:
                Label(ShareProblem.notSetUp.message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Brand.netText)
            case .unknown, .notConnected:
                Button { share.connectWorkDrive() } label: { Label("Connect WorkDrive", systemImage: "externaldrive.badge.icloud") }
            }
            if let p = share.problem {
                Label(p.message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Brand.netText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            CloudAutoSaveToggle()
            #if DEBUG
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
            #endif
        }
    }
}

// MARK: - Sidebar chip

struct AccountChip: View {
    @ObservedObject private var account = AccountStore.shared
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button {
            openSettings()
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .showSettingsTab, object: "account")
            }
        } label: {
            HStack(spacing: 8) {
                avatar
                Text(label).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(account.profile == nil ? "Sign in to Greenroom." : "Account settings.")
    }

    private var label: String { account.profile.map { $0.name } ?? "Sign in" }

    @ViewBuilder private var avatar: some View {
        if let profile = account.profile {
            Text(profile.initials)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Brand.green, in: Circle())
        } else {
            Image(systemName: "person.crop.circle")
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
        }
    }
}
