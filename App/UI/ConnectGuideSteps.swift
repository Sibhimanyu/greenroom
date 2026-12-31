//
//  ConnectGuideSteps.swift
//  Greenroom
//
//  The setup guide's two new steps (docs/specs/connections-ux.md), both plain values and closures so they render off screen
//  (scripts/render/connections.sh):
//  - `AccountGuideStep`: "Sign in to Greenroom", optional and skippable, with why.
//  - `ConnectGuideStep`: "Connect your services", one card per connector with its status and one button, and Skip. Zoom's
//    button leads to the Zoom step (the own-app guide), YouTube's to the YouTube step, WorkDrive's connects.
//  The cards' words are `ConnectionsRules.guideCards`.
//
import SwiftUI

struct AccountGuideStep: View {
    var profileName: String? = nil
    var profileEmail: String? = nil
    var signingIn = false
    var code = ""
    var problem: String? = nil
    var onSignIn: () -> Void = {}
    var onCancel: () -> Void = {}
    var onSignOut: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text(ConnectionsRules.guideAccountTitle).font(.title.bold())
                Text(ConnectionsRules.guideAccountWhy).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 14) {
                why("externaldrive.badge.icloud", "Your connections follow you", "Connect Zoom, YouTube and WorkDrive once. Every Mac you sign in on uses them.")
                why("icloud", "Sessions in the cloud", "Save sessions to your own WorkDrive and share them with other Greenroom accounts.")
                why("lock", "Nothing is lost if you skip", "Everything works on this Mac without an account. You can sign in later from Settings \u{2192} Account.")
            }
            Divider()
            if let name = profileName {
                HStack(spacing: 12) {
                    StatusBadge(text: "Signed in as \(name)\(profileEmail.map { " (\($0))" } ?? "")", tone: .good)
                    Spacer(minLength: 8)
                    Button("Sign out", action: onSignOut)
                }
            } else if signingIn {
                HStack(spacing: 10) {
                    ProgressView().controlSize(.small)
                    Text("Finish signing in in your browser\u{2026}")
                    Spacer(minLength: 8)
                    Button("Cancel", action: onCancel)
                }
                if !code.isEmpty {
                    Text("The page shows the code \(code).").font(.callout).foregroundStyle(.secondary)
                }
            } else {
                HStack(spacing: 14) {
                    Button(ConnectionsRules.signedOutButton, action: onSignIn)
                        .buttonStyle(.borderedProminent).tint(Brand.buttonFill)
                    Text("Opens your browser.").font(.caption).foregroundStyle(.secondary)
                }
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Brand.netText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func why(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.title3).frame(width: 24).foregroundStyle(Brand.text).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct ConnectGuideStep: View {
    let cards: [ConnectionsRules.GuideCard]
    var onPrimary: (ConnectionsRules.Service) -> Void = { _ in }
    var onSkip: (ConnectionsRules.Service) -> Void = { _ in }
    var onUndoSkip: (ConnectionsRules.Service) -> Void = { _ in }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 4) {
                Text(ConnectionsRules.guideConnectTitle).font(.title.bold())
                Text(ConnectionsRules.guideConnectWhy).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 10) {
                ForEach(cards) { card in cardView(card) }
            }
        }
    }

    private func cardView(_ card: ConnectionsRules.GuideCard) -> some View {
        HStack(alignment: .center, spacing: 14) {
            ConnectorIcon(service: card.service, size: 44)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 10) {
                    Text(card.service.title).font(.headline)
                    if card.skipped {
                        Text("Skipped for now").font(.caption).foregroundStyle(.secondary)
                    } else {
                        ConnectorDot(state: card.state)
                    }
                }
                Text(card.line).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if card.skipped {
                Button("Undo") { onUndoSkip(card.service) }
            } else {
                if card.state == .setUpNeeded {
                    Button("Skip") { onSkip(card.service) }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                }
                Button(card.primary) { onPrimary(card.service) }
                    .unavailable(because: card.primaryReason)
                    .modifier(PrimaryIfNeeded(prominent: card.state == .setUpNeeded && card.primaryReason == nil))
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.secondary.opacity(0.2)))
        .accessibilityElement(children: .contain)
    }
}

private struct PrimaryIfNeeded: ViewModifier {
    let prominent: Bool
    func body(content: Content) -> some View {
        if prominent { content.buttonStyle(.borderedProminent).tint(Brand.buttonFill) } else { content }
    }
}
