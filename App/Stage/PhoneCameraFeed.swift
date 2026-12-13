//
//  PhoneCameraFeed.swift
//  Greenroom
//
//  The paired devices as the rest of the app sees them (docs/specs/studio-recording.md, R42, R47). `WifiCameraModel` says who
//  is paired and connected (`setRows`) and hands every decoded BGRA picture to `send`; `LocalDeviceResolver.availableCameras()`
//  lists the live device (the paired ones that are away are added by `cameraSources`, so they can be chosen too), so every camera list (Devices, Home, the Stage's choice of main camera)
//  treats it like a USB camera. When the phone is the MAIN camera the Stage's phone-backed `CutoutPublisher` is the
//  receiver, so the picture goes through the same cutout, shape and background path as a Mac camera. Thread-safe:
//  `send` runs on the decoder's queue.
//

import CoreVideo
import Foundation

final class PhoneCameraFeed: @unchecked Sendable {
    static let shared = PhoneCameraFeed()

    private let lock = NSLock()
    private var _rows: [WifiDeviceRow] = []
    private var stageReceiver: ((CVPixelBuffer) -> Void)?
    private var secondReceiver: ((CVPixelBuffer) -> Void)?
    private var _route = PhoneCameraRules.Route.nobody
    var route: PhoneCameraRules.Route { lock.lock(); defer { lock.unlock() }; return _route }

    /// R47: every paired device and its state. Set by `WifiCameraModel` BEFORE it publishes, so whoever is told and then
    /// reads this sees the new list (R47.2).
    var rows: [WifiDeviceRow] { lock.lock(); defer { lock.unlock() }; return _rows }
    func setRows(_ rows: [WifiDeviceRow]) { lock.lock(); _rows = rows; lock.unlock() }

    /// The device that has the live socket (Ready or Connected); only it can be a camera right now (R42.4).
    var live: WifiDeviceRow? { rows.first { $0.link != .notConnected } }
    var isConnected: Bool { live != nil }

    /// The Stage's phone camera takes pictures while the phone is the main camera.
    func setStageReceiver(_ receiver: ((CVPixelBuffer) -> Void)?) { lock.lock(); stageReceiver = receiver; lock.unlock() }
    /// The second-camera relay takes pictures while the phone is the second camera.
    func setSecondReceiver(_ receiver: ((CVPixelBuffer) -> Void)?) { lock.lock(); secondReceiver = receiver; lock.unlock() }
    func setRoute(_ route: PhoneCameraRules.Route) { lock.lock(); _route = route; lock.unlock() }

    /// A decoded picture, on the decoder's queue.
    func send(_ buffer: CVPixelBuffer) {
        lock.lock()
        let target: ((CVPixelBuffer) -> Void)?
        switch _route {
        case .stage: target = stageReceiver
        case .secondCamera: target = secondReceiver
        case .nobody: target = nil
        }
        lock.unlock()
        target?(buffer)
    }
}
