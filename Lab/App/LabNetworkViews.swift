//
//  LabNetworkViews.swift
//
//  The machine's Wi-Fi as views: the inspector's section, the card's ⋯ menu items and the switch confirm sheet. Words and
//  what is offered come from `LabNetworkRules`.
//
import SwiftUI

/// Inside the inspector's "Wi-Fi" section.
struct LabWifiSection: View {
    let machine: String
    let report: LabNetworkReport
    /// Why nothing can be asked now, nil when it can.
    var blocked: String?
    var now = Date()
    let send: (LabNetworkRequest) -> Void
    let pick: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("Network").foregroundStyle(LabColor.muted)
                Spacer(minLength: 8)
                Text(LabNetworkRules.current(report)).font(.lab(.small, .semibold)).multilineTextAlignment(.trailing)
            }
            .font(.lab(.small))
            .accessibilityElement(children: .combine)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: LabNetworkRules.lockSymbol(report, now: now)).labIcon(12)
                    .foregroundStyle(LabNetworkRules.isAllowed(report, now: now) ? LabColor.amber : LabColor.muted)
                    .accessibilityHidden(true)
                Text(LabNetworkRules.lockLine(report, now: now)).font(.lab(.small)).fixedSize(horizontal: false, vertical: true)
            }
            if let ask = LabNetworkRules.lockRequest(report, now: now) {
                Button(ask.title) { send(ask.request) }.buttonStyle(.labPill(.quiet, .small)).unavailable(because: blocked).help(blocked ?? ask.title)
            }
            let choices = LabNetworkRules.choices(report)
            if choices.isEmpty {
                Text("No other saved networks.").font(.lab(.small)).foregroundStyle(LabColor.muted)
            } else {
                Menu {
                    ForEach(choices, id: \.self) { ssid in Button(ssid) { pick(ssid) } }
                } label: { LabMenuLabel(title: "Switch to") }
                .labPillMenu().unavailable(because: blocked)
                .help(blocked ?? "Saved networks on \(machine)")
            }
        }
    }
}

/// The card's ⋯ > Wi-Fi.
struct LabWifiMenuItems: View {
    let report: LabNetworkReport
    var now = Date()
    let send: (LabNetworkRequest) -> Void
    let pick: (String) -> Void

    var body: some View {
        Text("On \(LabNetworkRules.current(report))")
        Text(LabNetworkRules.lockLine(report, now: now))
        Divider()
        if let ask = LabNetworkRules.lockRequest(report, now: now) {
            Button(ask.title) { send(ask.request) }
        }
        let choices = LabNetworkRules.choices(report)
        Menu("Switch to") {
            ForEach(choices, id: \.self) { ssid in Button(ssid) { pick(ssid) } }
        }
        .disabled(choices.isEmpty)
    }
}

/// The network picked from "Switch to", waiting for a yes.
struct LabSwitchPick: Identifiable, Equatable {
    var ssid: String
    var id: String { ssid }
}

struct LabSwitchSheet: View {
    let machine: String
    let ssid: String
    let cancel: () -> Void
    let confirm: () -> Void

    var body: some View {
        LabDialog(title: LabNetworkRules.switchTitle(machine: machine, ssid: ssid), message: LabNetworkRules.switchMessage) {
        } buttons: {
            Spacer()
            Button("Cancel", action: cancel).buttonStyle(.labPill()).keyboardShortcut(.cancelAction)
            Button(LabNetworkRules.switchButton, action: confirm).buttonStyle(.labPill(.main)).keyboardShortcut(.defaultAction)
        }
    }
}
