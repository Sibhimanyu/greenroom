//
//  RoomsPhonePairing.swift
//  Greenroom Rooms
//
//  "Use a phone" as a rooms card over the room: one code, and the phone that scans it is the second camera. With the
//  room's own link it is the room's page (no certificate warning); without it, the camera's own page. It keeps the
//  camera's server listening while it shows and closes by itself when the phone is in (R47.1).
//

import Combine
import SwiftUI

extension View {
    func roomsPhonePairing(isPresented: Binding<Bool>, coordinator: CoordinatorController) -> some View {
        roomsBehind(isPresented.wrappedValue).overlay {
            if isPresented.wrappedValue {
                RoomsPhonePairing(coordinator: coordinator, model: coordinator.wifiCamera) {
                    isPresented.wrappedValue = false
                }
            }
        }
    }
}

private struct RoomsPhonePairing: View {
    let coordinator: CoordinatorController
    @ObservedObject var model: WifiCameraModel
    let done: () -> Void
    @State private var idsAtOpen: Set<String> = []
    @State private var peopleAtOpen: Set<String> = []
    /// The room's page for one phone, once the service has its code.
    @State private var link: String?
    /// The room's page could not be asked for one: the camera's own code.
    @State private var cameraOnly = false
    @State private var round = 0

    var body: some View {
        ZStack {
            Color.black.opacity(0.28).contentShape(Rectangle()).onTapGesture(perform: done).accessibilityHidden(true)
            card.accessibilityAddTraits(.isModal)
        }
        .onAppear {
            idsAtOpen = Set(model.state.devices.map(\.id))
            peopleAtOpen = coordinator.roomHerePhones
            model.pairing = true
            coordinator.syncWifiCamera()
            model.recheckFirewall()
            model.acknowledgeAddressChange()
        }
        .onDisappear { model.pairing = false; coordinator.syncWifiCamera() }
        .task(id: "\(model.state.address?.url ?? "") \(round)") { await makeCodes() }
        .onReceive(coordinator.objectWillChange) { _ in
            DispatchQueue.main.async { if !coordinator.roomHerePhones.subtracting(peopleAtOpen).isEmpty { done() } }
        }
        .onReceive(model.$state.map { $0.devices.map(\.id) }.removeDuplicates()) { ids in
            if WifiDeviceRules.addedWhileOpen(idsAtOpen: idsAtOpen, idsNow: ids) { done() }
        }
    }

    /// One code at a time, renewed before it gets old.
    private func makeCodes() async {
        repeat {
            let made = coordinator.roomPhoneLinkPossible
                ? await coordinator.roomPhoneLink(camera: model.state.address?.url) : nil
            if Task.isCancelled { return }
            link = made
            cameraOnly = made == nil
            try? await Task.sleep(nanoseconds: UInt64((GuestLinkRules.phoneCodeSeconds - 20) * 1_000_000_000))
        } while !Task.isCancelled
    }

    private var status: ScanStatus {
        ScanToJoinRules.phoneStatus(
            problem: model.state.problem,
            firewallLine: model.firewallInTheWay ? WifiCamWire.firewallLine(model.state.firewall) : nil,
            phoneName: model.state.liveHello?.device, sending: model.state.sending,
            everConnected: model.state.everConnected)
    }

    private var statusLine: String {
        switch status {
        case .problem(let words), .waiting(let words): return words
        case .connected(let name): return "\(name) connected"
        }
    }

    private var help: String {
        link != nil ? "Same Wi-Fi as this Mac. Point its camera at the code. Each code lets one phone in."
            : "\(ScanToJoinRules.phoneHelpScan) \(ScanToJoinRules.phoneHelpWarning) \(ScanToJoinRules.phoneFootnote)"
    }

    /// "Cancel" until a phone is in. A phone already in when the card opened leaves nothing to cancel.
    private var closeTitle: String {
        if case .connected = status { return ScanToJoinRules.done }
        return "Cancel"
    }

    private var card: some View {
        RoomsPhoneCard(url: link ?? (cameraOnly ? model.state.address?.url : nil), isRoomPage: link != nil,
                       status: statusLine, help: help, closeTitle: closeTitle, newCodeTitle: ScanToJoinRules.newCode,
                       firewallInTheWay: model.firewallInTheWay, done: done,
                       newCode: { if link == nil { model.newCode() }; round += 1 },
                       openFirewall: { model.openFirewallSettings() })
    }
}
