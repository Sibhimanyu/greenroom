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
            .controlSize(.small).lineLimit(1)
            .unavailable(because: why)
            .help(why ?? "Shows a prompt for \(permission.name) on \(machine)")
            .accessibilityLabel("Ask on \(machine) for \(permission.name)")
    }
}

/// The card's Setting up state: one button for the one thing missing, or a menu naming each.
struct LabAskMenu: View {
    let machine: String
    let missing: [SetupPermission]
    let why: String?
    let ask: (SetupPermission) -> Void

    var body: some View {
        if missing.count == 1 {
            LabAskButton(machine: machine, permission: missing[0], why: why) { ask(missing[0]) }
        } else if missing.count > 1 {
            Menu(LabAskRules.title(machine: machine)) {
                ForEach(missing, id: \.self) { p in Button(p.name) { ask(p) } }
            }
            .menuStyle(.button).controlSize(.small).fixedSize()
            .disabled(why != nil).help(why ?? "Shows a prompt on \(machine)")
        }
    }
}
