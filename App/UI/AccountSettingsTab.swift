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
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .task { await account.refresh() }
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
