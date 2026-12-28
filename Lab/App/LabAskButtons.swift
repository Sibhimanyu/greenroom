//
//  LabAskButtons.swift
//
//  The "Ask on <machine>" button, faded with the reason for a machine whose agent cannot ask.
//
import SwiftUI

struct LabAskButton: View {
    let machine: String
    let permission: SetupPermission
    /// nil: it can be asked now.
    let why: String?
    let ask: () -> Void

    var body: some View {
        Button(LabAskRules.title(machine: machine), action: ask)
            .buttonStyle(.labPill(.quiet, .mini)).lineLimit(1)
            .unavailable(because: why)
            .help(why ?? "Shows a prompt for \(permission.name) on \(machine)")
            .accessibilityLabel("Ask on \(machine) for \(permission.name)")
    }
}

/// The card's Setting up state, when the agent can ask: one button for the one thing missing, or a menu naming each.
struct LabAskMenu: View {
    let machine: String
    let missing: [SetupPermission]
    let ask: (SetupPermission) -> Void

    var body: some View {
        if missing.count == 1 {
            Button { ask(missing[0]) } label: { LabCardButtonLabel(title: LabAskRules.title(machine: machine), prominent: true) }
                .buttonStyle(.plain).help("Shows a prompt for \(missing[0].name) on \(machine)")
                .accessibilityLabel("Ask on \(machine) for \(missing[0].name)")
        } else if missing.count > 1 {
            Menu {
                ForEach(missing, id: \.self) { p in Button(p.name) { ask(p) } }
            } label: {
                LabCardButtonLabel(title: "\(LabAskRules.title(machine: machine)) \u{25BE}", prominent: true)
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .help("Shows a prompt on \(machine)")
        }
    }
}
