//
//  PhoneCameraFeed.swift
//  Greenroom
//
//  The paired phone as the rest of the app sees it (docs/specs/studio-recording.md, R42). `WifiCameraModel` says who
//  is connected (`setPhone`) and hands every decoded BGRA picture to `send`; `LocalDeviceResolver.availableCameras()`
//  lists the phone while it is connected, so every camera list (Devices, Home, the Stage's choice of main camera)
//  treats it like a USB camera. When the phone is the MAIN camera the Stage's phone-backed `CutoutPublisher` is the
//  receiver, so the picture goes through the same cutout, shape and background path as a Mac camera. Thread-safe:
//  `send` runs on the decoder's queue.
//

import CoreVideo
import Foundation

final class PhoneCameraFeed: @unchecked Sendable {
    static let shared = PhoneCameraFeed()

    private let lock = NSLock()
    private var name: String?
    private var stageReceiver: ((CVPixelBuffer) -> Void)?
    private var secondReceiver: ((CVPixelBuffer) -> Void)?
    private var _route = PhoneCameraRules.Route.nobody
    var route: PhoneCameraRules.Route { lock.lock(); defer { lock.unlock() }; return _route }

    /// The card name of the connected phone ("Sibhi's iPhone (Wi-Fi)"); nil when none is connected.
    var phoneName: String? { lock.lock(); defer { lock.unlock() }; return name }
    var isConnected: Bool { phoneName != nil }

    func setPhone(name: String?) { lock.lock(); self.name = name; lock.unlock() }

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
