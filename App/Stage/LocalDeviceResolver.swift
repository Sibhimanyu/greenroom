//
//  LocalDeviceResolver.swift
//  Greenroom
//
//  Which displays, cameras and microphones are attached right now, straight
//  from macOS, as the identifiers the rest of Greenroom stores and compares:
//  a display UUID, a camera or microphone uniqueID.
//
import Foundation
import CoreGraphics
// CGDisplayCreateUUIDFromDisplayID moved out of CoreGraphics and into
// ColorSync in the Xcode 27 SDK. DisplayResolver.swift gets it for free
// through AppKit; this file imports neither, so it needs it by name.
import ColorSync
import AVFoundation
import CoreAudio

enum LocalDeviceResolver {

    static var mainDisplayUUID: String? {
        uuid(for: CGMainDisplayID())
    }

    static func uuid(for displayID: CGDirectDisplayID) -> String? {
        guard let cfUUID = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else { return nil }
        return CFUUIDCreateString(kCFAllocatorDefault, cfUUID) as String
    }

    struct Display: Identifiable, Hashable {
        /// Stable across unplug/replug and reboot, unlike the display ID.
        let id: String
        let isMain: Bool
        let width: Int
        let height: Int

        var label: String { "\(width)\u{00D7}\(height)" + (isMain ? " \u{00B7} Main" : "") }
    }

    /// Every display attached RIGHT NOW, main first. Read through CoreGraphics
    /// rather than NSScreen because it must stay honest about what is physically
    /// present: "the display we captured last time" being absent is exactly
    /// the case that produced a black capture.
    static func activeDisplays() -> [Display] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        let main = CGMainDisplayID()
        return ids.compactMap { id -> Display? in
            guard let uuid = uuid(for: id) else { return nil }
            return Display(id: uuid,
                           isMain: id == main,
                           width: CGDisplayPixelsWide(id),
                           height: CGDisplayPixelsHigh(id))
        }
        .sorted { ($0.isMain ? 0 : 1) < ($1.isMain ? 0 : 1) }
    }

    static func isDisplayConnected(uuid: String) -> Bool {
        activeDisplays().contains { $0.id == uuid }
    }

    /// Which display the screen capture should point at: the explicit choice
    /// when it is actually plugged in, the main display otherwise. The second
    /// return value is true when a saved choice had to be abandoned, so the
    /// caller can say so instead of silently capturing the wrong screen.
    static func resolveCaptureDisplay(preferred: String) -> (uuid: String?, fellBack: Bool) {
        if !preferred.isEmpty {
            if isDisplayConnected(uuid: preferred) { return (preferred, false) }
            return (mainDisplayUUID, true)
        }
        return (mainDisplayUUID, false)
    }

    /// The camera the composite uses: the built-in one when there is one,
    /// otherwise whatever is attached, otherwise nil.
    ///
    /// There is deliberately no user choice here. A picker was built and
    /// removed: at the level a teacher works, "which camera" is not a decision
    /// they were making, and the real complaint behind asking for it turned out
    /// to be the black picture - which was the `device` key never being written
    /// to the capture source, nothing to do with which camera was selected.
    static func physicalCameraUID() -> String? {
        let cameras = availableCameras()
        return (cameras.first { $0.isBuiltIn } ?? cameras.first)?.id
    }

    struct Camera: Identifiable, Hashable {
        /// AVFoundation's uniqueID, which survives an unplug and replug.
        let id: String
        let name: String
        let isBuiltIn: Bool
        /// R36.1: what kind of camera source it is (the one list of camera sources).
        var kind: CameraSourceKind = .external
    }

    /// Every real camera attached RIGHT NOW, built-in first.
    ///
    static func availableCameras() -> [Camera] {
        let devices = attachedCameras.read()
        // Built-in first, the rest in the order found (an explicit stable order: `sorted` does not promise one).
        var cameras = devices.filter(\.isBuiltIn) + devices.filter { !$0.isBuiltIn }
        // R42: a connected phone (Settings > Devices > Add a phone) is one more camera, last in the list. It is a camera
        // like any other for the main and second slots; the Stage reads its pictures from `PhoneCameraFeed`.
        // R47: only the device that is live counts as available (the main-camera fallback and the Stage read this list); the
        // ones that are away are listed by `cameraSources` and `availableCamerasWithPaired`, so they can still be chosen.
        if let phone = PhoneCameraFeed.shared.live {
            cameras.append(Camera(id: phone.uid, name: phone.name, isBuiltIn: false, kind: .phoneOverWiFi))
        }
        return cameras
    }

    private static let attachedCameras = AttachedCameras()

    /// The Mac's own cameras, read from AVFoundation once and again only when the set of them changes. Asked from
    /// getters inside a room's beat, a new search and each device's name cost the main thread every time.
    private final class AttachedCameras: @unchecked Sendable {   // lock-guarded
        private let lock = NSLock()
        /// Kept: AVFoundation keeps its `devices` current, so asking it again costs nothing.
        private lazy var search: AVCaptureDevice.DiscoverySession = {
            var types: [AVCaptureDevice.DeviceType] = [.builtInWideAngleCamera]
            if #available(macOS 14.0, *) {
                types.append(.external)
            } else {
                types.append(.externalUnknown)
            }
            // R34.2: an iPhone through Continuity Camera is a camera too (macOS 14+).
            if #available(macOS 14.0, *) {
                types.append(.continuityCamera)
            }
            // R36.1: Desk View (the iPhone's overhead view of the desk) is a camera source too.
            if #available(macOS 13.0, *) {
                types.append(.deskViewCamera)
            }
            return AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: .unspecified)
        }()
        private var kept: (of: [String], cameras: [Camera])?

        func read() -> [Camera] {
            lock.lock(); defer { lock.unlock() }
            let found = search.devices
            let ids = found.map(\.uniqueID)
            if let kept, kept.of == ids { return kept.cameras }
            let cameras = found
                .filter { CameraDeviceFilterRules.isListable(uniqueID: $0.uniqueID, modelID: $0.modelID, name: $0.localizedName) }
                .map { Camera(id: $0.uniqueID,
                              name: $0.localizedName,
                              isBuiltIn: $0.deviceType == .builtInWideAngleCamera,
                              kind: CameraSourceRules.classify(deviceTypeRaw: $0.deviceType.rawValue, name: $0.localizedName)) }
            kept = (ids, cameras)
            return cameras
        }
    }

    struct Microphone: Identifiable, Hashable {
        /// AVFoundation's uniqueID, which is the CoreAudio device UID.
        let id: String
        let name: String
        let isBuiltIn: Bool
    }

    /// Every microphone attached right now, built-in first.
    static func availableMicrophones() -> [Microphone] {
        AVCaptureDevice.DiscoverySession(deviceTypes: [.microphone], mediaType: .audio, position: .unspecified)
            .devices
            .map { device in
                Microphone(id: device.uniqueID, name: device.localizedName,
                           isBuiltIn: device.transportType == Int32(bitPattern: kAudioDeviceTransportTypeBuiltIn))
            }
            .sorted { $0.isBuiltIn && !$1.isBuiltIn }
    }

    /// R36.1: the one list of camera sources: every video device (built-in, Continuity iPhone, USB, Desk View) and,
    /// once a provider exists, the phone over Wi-Fi (`providers` is empty today, so that kind stays hidden).
    static func cameraSources(providers: [CameraSourceProvider] = []) -> [CameraSource] {
        // R47.1: a paired device is listed by its provider (with its state, connected or not), so it is left out here.
        let devices = availableCameras().filter { !Camera2Rules.isWifiPhone($0.id) }.map { CameraSource(id: $0.id, name: $0.name, kind: $0.kind) }
        return CameraSourceRules.listed(devices + providers.flatMap { $0.sources() }, hasWiFiProvider: !providers.isEmpty)
    }

    static func cameraName(uid: String) -> String? {
        availableCameras().first { $0.id == uid }?.name ?? PhoneCameraFeed.shared.rows.first { $0.uid == uid }?.name
    }

    /// R47.1: every camera attached now, then every paired device that is away (Not connected), so Home's lists can offer it
    /// too. A device that is away can be chosen; until it connects the main camera falls back (R42.4).
    static func availableCamerasWithPaired() -> [Camera] {
        let now = availableCameras()
        let away = PhoneCameraFeed.shared.rows.filter { row in !now.contains { $0.id == row.uid } }
            .map { Camera(id: $0.uid, name: $0.name, isBuiltIn: false, kind: .phoneOverWiFi) }
        return now + away
    }
}
