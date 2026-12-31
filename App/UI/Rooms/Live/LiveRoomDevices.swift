//
//  LiveRoomDevices.swift
//  Greenroom Rooms
//
//  One list of this Mac's cameras and microphones for the rooms screens, read again when one comes or goes.
//  Asking macOS each time a room redraws is slow.
//

import AVFoundation

@MainActor final class LiveRoomDevices {
    static let shared = LiveRoomDevices()

    private var attached: [LocalDeviceResolver.Camera]?
    private var mics: [LocalDeviceResolver.Microphone]?
    private var outputs: [RoomSpeaker.Output]?

    private init() {
        for name in [AVCaptureDevice.wasConnectedNotification, AVCaptureDevice.wasDisconnectedNotification] {
            // At once, so whoever hears the same notice later reads the new list.
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { _ in
                DispatchQueue.main.async { MainActor.assumeIsolated { LiveRoomDevices.shared.forget() } }
            }
        }
    }

    func forget() { attached = nil; mics = nil; outputs = nil }

    /// Attached cameras, then paired phones that are away (`availableCamerasWithPaired`, with the attached ones kept).
    var cameras: [LocalDeviceResolver.Camera] {
        let now = attached ?? LocalDeviceResolver.availableCameras()
        attached = now
        let away = PhoneCameraFeed.shared.rows.filter { row in !now.contains { $0.id == row.uid } }
            .map { LocalDeviceResolver.Camera(id: $0.uid, name: $0.name, isBuiltIn: false, kind: .phoneOverWiFi) }
        return now + away
    }

    var microphones: [LocalDeviceResolver.Microphone] {
        let now = mics ?? LocalDeviceResolver.availableMicrophones().filter { RoomMicList.isListed(uid: $0.id, name: $0.name) }
        mics = now
        return now
    }

    var speakers: [RoomDeviceChoice] {
        let now = outputs ?? RoomSpeaker.outputs().filter { RoomSpeakerRules.isListed(uid: $0.uid, name: $0.name) }
        outputs = now
        return now.map { RoomDeviceChoice(id: $0.uid, name: $0.name) }
    }

    /// Why the room's camera can't be used, or nil. Asking macOS for nothing: with the camera not yet asked for,
    /// only whether there is one is known.
    func trouble(_ room: SavedRoom) -> RoomCameraTrouble? {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        var busy: String?
        // Allowed, so opening it to look turns no light on; a phone is not a capture device and is never "in use".
        if status == .authorized, let device = room.cameraUID.flatMap(AVCaptureDevice.init(uniqueID:))
            ?? (room.cameraUID == nil ? AVCaptureDevice.default(for: .video) : nil),
           (try? AVCaptureDeviceInput(device: device)) == nil {
            busy = device.localizedName
        }
        return RoomCameraTrouble.now(hasCamera: !cameras.isEmpty,
                                     refused: status == .denied || status == .restricted, busy: busy)
    }
}
