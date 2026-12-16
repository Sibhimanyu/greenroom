//
//  PhonePairingSheet.swift
//
//  "Add a phone camera" (R39.3, R42.1): `ScanToJoinSheet` fed by the Wi-Fi camera model, and the ONE presenter every door
//  uses (Settings > Devices, Home's Camera pop-out, the Stage console's "+ Add camera"): `.phonePairingSheet(isPresented:)`.
//  It keeps the server listening while the sheet is open and closes the sheet by itself when a phone is added (R47.1).
//

import Combine
import SwiftUI

/// R39.3, R42.1: the pairing sheet's content from the model's live state. One phone at a time (R42.4).
struct PhonePairingSheet: View {
    @ObservedObject var model: WifiCameraModel
    let done: () -> Void

    var body: some View {
        let url = model.state.address?.url
        ScanToJoinSheet(
            title: ScanToJoinRules.addPhoneTitle,
            qrPayload: url,
            status: ScanToJoinRules.phoneStatus(
                problem: model.state.problem,
                firewallLine: model.firewallInTheWay ? WifiCamWire.firewallLine(model.state.firewall) : nil,
                phoneName: model.state.liveHello?.device, sending: model.state.sending, everConnected: model.state.everConnected),
            help: [ScanToJoinRules.phoneHelpScan, ScanToJoinRules.phoneHelpWarning],
            footnote: ScanToJoinRules.phoneFootnote,
            link: url,
            secondary: secondary,
            done: done)
        .onAppear { model.recheckFirewall(); model.acknowledgeAddressChange() }
    }

    private var secondary: [ScanToJoinAction] {
        var actions = [ScanToJoinAction(title: ScanToJoinRules.newCode, help: "Makes a new code. Phones and browsers already added keep working.") { model.newCode() }]
        if model.firewallInTheWay { actions.append(ScanToJoinAction(title: "Open Firewall settings") { model.openFirewallSettings() }) }
        return actions
    }
}

private struct PhonePairingPresenter: ViewModifier {
    @Binding var isPresented: Bool
    let coordinator: CoordinatorController
    @State private var idsAtOpen: Set<String> = []

    func body(content: Content) -> some View {
        content.sheet(isPresented: $isPresented) {
            PhonePairingSheet(model: coordinator.wifiCamera) { isPresented = false }
                .onAppear {
                    idsAtOpen = Set(coordinator.wifiCamera.state.devices.map(\.id))
                    coordinator.wifiCamera.pairing = true
                    coordinator.syncWifiCamera()
                }
                .onDisappear { coordinator.wifiCamera.pairing = false; coordinator.syncWifiCamera() }
                .onReceive(coordinator.wifiCamera.$state.map { $0.devices.map(\.id) }.removeDuplicates()) { ids in
                    if WifiDeviceRules.addedWhileOpen(idsAtOpen: idsAtOpen, idsNow: ids) { isPresented = false }
                }
        }
    }
}

extension View {
    /// The one way to present "Add a phone camera".
    func phonePairingSheet(isPresented: Binding<Bool>, coordinator: CoordinatorController) -> some View {
        modifier(PhonePairingPresenter(isPresented: isPresented, coordinator: coordinator))
    }
}
