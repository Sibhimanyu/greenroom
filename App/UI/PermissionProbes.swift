//
//  PermissionProbes.swift
//  Greenroom
//
//  The setup guide's live proofs: real samples from the microphone, a real frame from the
//  camera, a real picture of the screen. Each is only started while its guide step is on
//  screen and stopped when the person leaves it. None of them touches a meeting.
//
import AppKit
import AVFoundation
import CoreImage
import ScreenCaptureKit

/// The microphone, read the way the recorder reads it (MicrophoneTap) so the proof is for the same path.
final class SetupMicProbe {
    private let tap = MicrophoneTap()
    /// (peak 0...1) for each buffer, on the tap's queue.
    var onLevel: ((Float) -> Void)?

    func start(uid: String, completion: @escaping (MicStartOutcome) -> Void) {
        tap.onSamples = { [weak self] buffer in
            guard let self else { return }
            self.onLevel?(Self.peak(of: buffer))
        }
        tap.start(uid: uid, completion: completion)
    }

    func stop() {
        tap.onSamples = nil
        tap.stop()
    }

    /// Peak of 32-bit float PCM (the tap's fixed output). 0 when unreadable, which still counts as a buffer.
    private static func peak(of buffer: CMSampleBuffer) -> Float {
        guard let block = CMSampleBufferGetDataBuffer(buffer) else { return 0 }
        var length = 0
        var pointer: UnsafeMutablePointer<Int8>?
        guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length,
                                          dataPointerOut: &pointer) == kCMBlockBufferNoErr, let pointer else { return 0 }
        let count = length / MemoryLayout<Float>.size
        return pointer.withMemoryRebound(to: Float.self, capacity: count) { floats in
            var peak: Float = 0
            for i in 0..<count { peak = max(peak, abs(floats[i])) }
            return peak
        }
    }
}

/// The camera: frames to a small thumbnail, a few a second.
final class SetupCameraProbe: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "greenroom.setup.camera", qos: .userInitiated)
    private let context = CIContext()
    private var lastFrame = Date.distantPast
    /// A small picture and the camera's name, on the probe's queue.
    var onFrame: ((NSImage) -> Void)?

    /// The camera's name, or nil when there is none.
    func start() -> String? {
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device) else { return nil }
        session.beginConfiguration()
        session.sessionPreset = .low
        if session.canAddInput(input) { session.addInput(input) }
        let output = AVCaptureVideoDataOutput()
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
        if session.canAddOutput(output) { session.addOutput(output) }
        session.commitConfiguration()
        queue.async { [session] in session.startRunning() }
        return device.localizedName
    }

    func stop() {
        onFrame = nil
        queue.async { [session] in
            if session.isRunning { session.stopRunning() }
            for input in session.inputs { session.removeInput(input) }
            for output in session.outputs { session.removeOutput(output) }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        let now = Date()
        guard now.timeIntervalSince(lastFrame) > 0.2, let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lastFrame = now
        let image = CIImage(cvPixelBuffer: pixels)
        guard let cg = context.createCGImage(image, from: image.extent) else { return }
        onFrame?(NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height)))
    }
}

enum SetupScreenProbe {
    /// One real picture of the main display, or nil when ScreenCaptureKit gives none.
    static func grab() async -> NSImage? {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first else { return nil }
            let config = SCStreamConfiguration()
            config.width = 640
            config.height = max(1, Int(640 * Double(display.height) / Double(max(display.width, 1))))
            config.showsCursor = false
            let image = try await SCScreenshotManager.captureImage(
                contentFilter: SCContentFilter(display: display, excludingWindows: []), configuration: config)
            return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        } catch {
            return nil
        }
    }
}

enum SetupBrowserProbe {
    enum Answer: Equatable { case allowed, notAsked, denied, notRunning }

    /// What macOS says about Greenroom controlling `bundleID`. Never prompts unless `ask`; a prompt needs the
    /// browser to be running (macOS cannot ask about an app that is not open).
    static func answer(bundleID: String, ask: Bool) -> Answer {
        guard !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty else { return .notRunning }
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
        let status = AEDeterminePermissionToAutomateTarget(target.aeDesc, typeWildCard, typeWildCard, ask)
        switch status {
        case noErr: return .allowed
        case OSStatus(errAEEventWouldRequireUserConsent): return .notAsked
        case OSStatus(errAEEventNotPermitted): return .denied
        default: return .notRunning
        }
    }
}
