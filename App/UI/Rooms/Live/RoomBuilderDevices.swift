//
//  RoomBuilderDevices.swift
//  Greenroom Rooms
//
//  What "Describe it" may offer of cameras and microphones: the lists Room settings shows.
//

import AppKit

extension CoordinatorController: RoomBuilderDeviceSource {
    var roomBuilderDevices: RoomBuilderDevices {
        let main = micDeviceUID
        return RoomBuilderDevices(
            cameras: recordCameraSources(from: LiveRoomDevices.shared.cameras).map { RoomDeviceChoice(id: $0.id, name: $0.name) },
            mics: LiveRoomDevices.shared.microphones.map { RoomDeviceChoice(id: $0.id, name: $0.name) },
            mainMic: main.isEmpty ? MicrophoneTap.systemDefaultUID : main,
            displays: Self.extraDisplays())
    }

    /// Every display but the one the window is on, which is never covered.
    private static func extraDisplays() -> [RoomSpokenDisplay] {
        let window = RoomsWindows.mains.first { $0.isVisible }?.screen ?? NSScreen.main
        return NSScreen.screens.compactMap { screen in
            guard screen != window, let id = DisplayResolver.displayID(of: screen),
                  CGDisplayIsInMirrorSet(id) == 0, let uuid = DisplayResolver.uuidString(for: id) else { return nil }
            return RoomSpokenDisplay(identity: ScreenIdentity(
                uuid: uuid, name: screen.localizedName, vendor: CGDisplayVendorNumber(id), model: CGDisplayModelNumber(id),
                serial: CGDisplaySerialNumber(id)), x: screen.frame.minX, width: screen.frame.width, height: screen.frame.height)
        }
    }
}
