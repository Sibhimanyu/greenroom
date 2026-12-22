//
//  HelperCameraCapture.swift
//
//  The Mac's camera as BGRA pictures: a plain AVCaptureSession with a video data output, the shape Greenroom's
//  `CutoutPublisher` (App/Stage/CutoutPublisher.swift, the capture half) and `CameraProbe` use, minus everything
//  Greenroom does to the picture (background removal, look, mirroring): the lab wants the camera as it is.
//  `CutoutPublisher` itself cannot be compiled in (Vision cutout, Stage look, coordinator logging).
//
//  Never prompts from a background process without being asked: the first time, macOS shows its camera prompt for
//  this app; a refusal is reported as `.denied`.
//
import AVFoundation
import Foundation

final class HelperCameraCapture: NSObject, PictureSource, AVCaptureVideoDataOutputSampleBufferDelegate, InterruptibleSource {
    static let deniedMessage = "Camera access is off for Greenroom Lab Helper (System Settings \u{2192} Privacy & Security \u{2192} Camera)."

    var onInterrupt: ((CaptureInterruption, String) -> Void)?
    private var observers: [NSObjectProtocol] = []
    private var deviceID: String?
    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "greenroom.lab.helper.camera", qos: .userInitiated)
    private var onFrame: ((CVPixelBuffer, Double) -> Void)?
    private var onState: ((HelperCaptureStatus, String?) -> Void)?

    func start(maxDimension: Int?, fps: Int, onFrame: @escaping (CVPixelBuffer, Double) -> Void, onState: @escaping (HelperCaptureStatus, String?) -> Void) {
        queue.async { self.onFrame = onFrame; self.onState = onState }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: run(maxDimension: maxDimension, fps: fps)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] ok in
                if ok { self?.run(maxDimension: maxDimension, fps: fps) } else { onState(.denied, Self.deniedMessage) }
            }
        default: onState(.denied, Self.deniedMessage)
        }
    }

    private func run(maxDimension: Int?, fps: Int) {
        queue.async { [self] in
            guard let device = AVCaptureDevice.systemPreferredCamera ?? AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: device) else {
                onState?(.unavailable, "This Mac has no camera."); return
            }
            session.beginConfiguration()
            let wantsFull = (maxDimension ?? 1280) >= 1920
            session.sessionPreset = wantsFull && session.canSetSessionPreset(.hd1920x1080) ? .hd1920x1080 : (session.canSetSessionPreset(.hd1280x720) ? .hd1280x720 : .high)
            for i in session.inputs { session.removeInput(i) }
            if session.canAddInput(input) { session.addInput(input) }
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: queue)
            if !session.outputs.contains(output), session.canAddOutput(output) { session.addOutput(output) }
            session.commitConfiguration()
            deviceID = device.uniqueID
            observe()
            session.startRunning()
            onState?(session.isRunning ? .running : .unavailable, session.isRunning ? device.localizedName : "The camera did not start.")
        }
    }

    /// Errors, another app taking the camera, the camera going away.
    private func observe() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        let add = { [weak self] (name: NSNotification.Name, object: Any?, handler: @escaping (HelperCameraCapture, Notification) -> Void) in
            guard let self else { return }
            self.observers.append(center.addObserver(forName: name, object: object, queue: nil) { [weak self] note in
                if let self { handler(self, note) }
            })
        }
        add(.AVCaptureSessionRuntimeError, session) { me, note in
            let why = (note.userInfo?[AVCaptureSessionErrorKey] as? NSError)?.localizedDescription ?? "unknown error"
            me.onInterrupt?(.failed, "The camera stopped: \(why)")
        }
        add(.AVCaptureSessionWasInterrupted, session) { me, _ in me.onInterrupt?(.interrupted, "The camera was interrupted.") }
        add(.AVCaptureSessionInterruptionEnded, session) { me, _ in me.onInterrupt?(.interruptionEnded, "The camera is free again.") }
        add(.AVCaptureDeviceWasDisconnected, nil) { me, note in
            me.queue.async {
                if (note.object as? AVCaptureDevice)?.uniqueID == me.deviceID { me.onInterrupt?(.failed, "The camera was disconnected.") }
            }
        }
    }

    func stop() {
        queue.async { [self] in
            for o in observers { NotificationCenter.default.removeObserver(o) }
            observers = []
            onFrame = nil
            output.setSampleBufferDelegate(nil, queue: nil)
            if session.isRunning { session.stopRunning() }
            for i in session.inputs { session.removeInput(i) }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        onFrame?(buffer, CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds)
    }
}
