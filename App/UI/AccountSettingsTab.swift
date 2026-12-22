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
    /// The browsers that can open a web page, for "Open in".
    static func browsers(for page: URL) -> [URL] {
        NSWorkspace.shared.urlsForApplications(toOpen: page).filter { !$0.path.contains("/Greenroom") }
    }

    var body: some View {
        Form {
            switch account.state {
            case .signedOut:
                Section("Account") {
                    Text("Sign in to keep your sessions and your connections (Zoom, YouTube, WorkDrive) in your Greenroom account, and to see sessions other people shared with you.")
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
                    LabeledContent {
                        Text(profile.name)
                    } label: {
                        HStack(spacing: 8) { PersonAvatar(name: profile.name, email: profile.email, size: 24, tint: .solid, letters: profile.initials); Text("Name") }
                    }
                    LabeledContent("Email", value: profile.email)
                    Button("Sign out") { account.signOut() }
                    if let problem = library.saveProblem {
                        Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Brand.netText)
                    }
                    Text("Sign out also removes this Mac from your account. Your other Macs are listed on the web.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Section("Colleague photos") {
                    ColleaguePhotosRow()
                }
                Section("Connections") {
                    Text("Zoom, YouTube and WorkDrive are kept with this account. Set them up, or change them, in Connections.")
                        .font(.callout).foregroundStyle(.secondary)
                    Button("Open Connections") { NotificationCenter.default.post(name: .showSettingsTab, object: ConnectionsRules.tabID) }
                }
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .task { await account.refresh() }
    }
}

// MARK: - Colleague photos

/// "Show photos" opens Zoho's own sign-in once; after that the photos load with that sign-in. "Sign out of Zoho photos" clears only
/// the Zoho cookies Greenroom's web view holds.
struct ColleaguePhotosRow: View {
    @ObservedObject private var photos = ProfilePhotoStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text("Colleague photos")
                Spacer()
                if photos.hasSession {
                    Label("Shown", systemImage: "checkmark.circle.fill").foregroundStyle(Brand.link)
                    Button("Sign out of Zoho photos") { Task { await photos.signOutOfZoho() } }
                } else {
                    Button("Show photos") { ZohoPhotoSession.shared.open() }
                }
            }
            Text("Shows your colleagues\u{2019} real pictures next to their names. You sign in to Zoho once, on Zoho\u{2019}s own page; Greenroom never sees your password.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .task { await photos.refreshSession() }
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
            PersonAvatar(name: profile.name, email: profile.email, size: 24, tint: .solid, letters: profile.initials)
        } else {
            Image(systemName: "person.crop.circle")
                .font(.title3)
                .foregroundStyle(.secondary)
                .frame(width: 24, height: 24)
        }
    }
}
