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
                Text("Network").foregroundStyle(.secondary)
                Spacer(minLength: 8)
                Text(LabNetworkRules.current(report)).multilineTextAlignment(.trailing)
            }
            .font(.system(size: 12))
            .accessibilityElement(children: .combine)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: LabNetworkRules.lockSymbol(report, now: now)).font(.system(size: 11))
                    .foregroundStyle(LabNetworkRules.isAllowed(report, now: now) ? Color.labAmber : Color.secondary)
                    .accessibilityHidden(true)
                Text(LabNetworkRules.lockLine(report, now: now)).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
            }
            if let ask = LabNetworkRules.lockRequest(report, now: now) {
                Button(ask.title) { send(ask.request) }.controlSize(.small).unavailable(because: blocked).help(blocked ?? ask.title)
            }
            let choices = LabNetworkRules.choices(report)
            if choices.isEmpty {
                Text("No other saved networks.").font(.system(size: 12)).foregroundStyle(.secondary)
            } else {
                Menu("Switch to") {
                    ForEach(choices, id: \.self) { ssid in Button(ssid) { pick(ssid) } }
                }
                .controlSize(.small).fixedSize().unavailable(because: blocked)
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
        VStack(spacing: 12) {
            Text(LabNetworkRules.switchTitle(machine: machine, ssid: ssid))
                .font(.system(size: 17, weight: .bold)).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Text(LabNetworkRules.switchMessage)
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button(LabNetworkRules.switchButton, action: confirm).buttonStyle(.borderedProminent).tint(Brand.buttonFill)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.top, 4)
        }
        .padding(22).frame(width: 420)
    }
}
