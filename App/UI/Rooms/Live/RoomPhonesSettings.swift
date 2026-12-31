//
//  RoomPhonesSettings.swift
//  Greenroom Rooms
//
//  The remembered phones on the engine, for Settings' card. App only.
//

import SwiftUI

extension View {
    func roomsRememberedPhones(_ coordinator: CoordinatorController) -> some View {
        modifier(RoomPhonesSettings(coordinator: coordinator, model: coordinator.wifiCamera))
    }
}

private struct RoomPhonesSettings: ViewModifier {
    let coordinator: CoordinatorController
    @ObservedObject var model: WifiCameraModel

    func body(content: Content) -> some View {
        content.environment(\.roomsPhones, RoomsPhones(list: RoomRememberedPhone.list(model.paired)) { phone in
            guard phone.forgetPrompt.run() == 0 else { return }
            coordinator.forgetWifiPhone(uid: phone.id)
        })
    }
}
