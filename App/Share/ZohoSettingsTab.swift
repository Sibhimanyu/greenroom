//
//  ZohoSettingsTab.swift
//  Greenroom
//
//  Settings > WorkDrive (docs/specs/workdrive-sharing.md W60): the signed-in Zoho account, its data centre, Sign out
//  (which revokes) and, when it applies, the admin-block message. In a Debug build a "Test WorkDrive" row runs the
//  live check once the admin has approved the app.
//
import SwiftUI

struct ZohoSettingsTab: View {
    @ObservedObject private var controller = ShareController.shared
    #if DEBUG
    @State private var testLines: [String] = []
    @State private var testing = false
    #endif

    var body: some View {
        Form {
            Section("Zoho WorkDrive") {
                Text("Share a session with another Greenroom user through Zoho WorkDrive. Your sign-in stays in the Keychain on this Mac.")
                    .font(.callout).foregroundStyle(.secondary)
                if controller.isSignedIn, let a = controller.account {
                    LabeledContent("Account", value: a.name.isEmpty ? "Signed in" : a.name)
                    if !a.email.isEmpty { LabeledContent("Email", value: a.email) }
                    LabeledContent("Data centre", value: a.tokens.region.label)
                    Button("Sign out") { Task { await controller.signOut() } }
                        .help("Tells Zoho to forget this sign-in")
                } else {
                    HStack {
                        Button { Task { await controller.signInWithZoho() } } label: {
                            Label("Sign in with Zoho", systemImage: "person.crop.circle.badge.checkmark")
                        }
                        .disabled(controller.signIn == .signingIn)
                        if controller.signIn == .signingIn { ProgressView().controlSize(.small) }
                    }
                }
                if let p = controller.problem {
                    Label(p.message, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Brand.netText)
                        .fixedSize(horizontal: false, vertical: true)
                } else if controller.cancelledSignIn {
                    Text("If Zoho said access is restricted, your Zoho admin hasn't allowed Greenroom yet. Ask them to allow it, then try again.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            #if DEBUG
            Section("Developer") {
                Button(testing ? "Testing\u{2026}" : "Test WorkDrive") {
                    testing = true
                    testLines = []
                    Task {
                        testLines = await WorkDriveDebugTest.run(client: controller.client, signedIn: controller.isSignedIn)
                        testing = false
                    }
                }
                .disabled(testing || !controller.isSignedIn)
                .help("Lists your teams, makes a test folder, uploads a small made-up file, downloads it back and deletes the folder")
                ForEach(Array(testLines.enumerated()), id: \.offset) { _, line in
                    Text(line).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                }
            }
            #endif
        }
        .formStyle(.grouped)
        .task { await controller.refreshAccount() }
    }
}
