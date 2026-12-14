//
//  SecondCameraCapture.swift
//  Greenroom
//
//  The app's side of `SecondCamera`'s seam (docs/specs/studio-recording.md, R66.2): the real Mac camera, opened as the
//  coordinator's own `CutoutPublisher` (background removal off, so no Vision runs), and the two compositors that draw the
//  second camera's picture.
//

import AVFoundation
import Foundation

/// An open `CutoutPublisher` as a `SecondCameraCapture`.
private final class DeviceSecondCameraCapture: SecondCameraCapture {
    private let publisher: CutoutPublisher
    init(_ publisher: CutoutPublisher) { self.publisher = publisher }

    var onFrame: ((CVPixelBuffer, CVPixelBuffer?) -> Void)? {
        didSet {
            if let onFrame { publisher.onFrame = { frame in onFrame(frame.raw, frame.personMask) } }
            else { publisher.onFrame = nil }
        }
    }
    func setWantsPersonMask(_ on: Bool) { publisher.setWantsPersonMask(on) }
    func start() { publisher.start() }
    /// The stop blocks on the capture session, so it runs off the main thread.
    func stop() {
        let publisher = publisher
        DispatchQueue.global(qos: .userInitiated).async { publisher.stop() }
    }
}

/// Opens a Mac camera for the second camera, saying why in one line when it cannot.
struct DeviceSecondCameraOpener: SecondCameraOpener {
    func open(uid: String, wantsPersonMask: Bool) -> SecondCameraOpening {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .denied, .restricted:
            return .failed("Camera access is off for Greenroom, so the second camera can\u{2019}t open. System Settings \u{2192} Privacy & Security \u{2192} Camera.")
        default: break
        }
        guard let publisher = CutoutPublisher(uid: uid, slot: 0) else {
            let name = LocalDeviceResolver.cameraName(uid: uid) ?? "The second camera"
            return .failed("Couldn\u{2019}t open \u{201C}\(name)\u{201D} as the second camera. It may be unplugged or in use by another app.")
        }
        publisher.setWantsPersonMask(wantsPersonMask)   // R60.3
        return .opened(DeviceSecondCameraCapture(publisher))
    }
}

// R36.2: the program takes the mask (R60); the meeting's and Home's preview's camera pictures take the picture alone.
extension ProgramCompositor: SecondCameraTarget {
    func offerSecondCamera(_ buffer: CVPixelBuffer, mask: CVPixelBuffer?) { offerCamera2(buffer, mask: mask) }
    func clearSecondCamera() { clearCamera2() }
}

extension ChannelCompositor: SecondCameraTarget {
    func offerSecondCamera(_ buffer: CVPixelBuffer, mask: CVPixelBuffer?) { offerCamera2(buffer) }
    func clearSecondCamera() { clearCamera2() }
}
