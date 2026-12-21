//
//  LabMacCapture.swift
//
//  This Mac's own screen, camera and microphone, as decoded pictures and audio blocks: what the FakeAgent
//  streams (docs/specs/lab.md R20). One capture is shared by every fake device, so the demo can show up to four
//  tiles with no extra cost.
//
//  Reuse: the microphone is Greenroom's `MicrophoneTap` (with `AudioMixer.floats(from:)` and `TakeVoices.mono`).
//  The screen stream is a small copy of `StageScreenSource` (App/Stage/StageScreenSource.swift), which cannot be
//  compiled into Lab: it logs through `CoordinatorController` and leans on Stage's share-window rules. This one
//  keeps its core (one display, BGRA, 30 fps, complete frames only, the app's own windows left out) and drops
//  the rest. The camera is a plain `AVCaptureSession`, the shape `CameraProbe` uses.
//
//  Never prompts for the microphone from inside the tap (it never does); permission is asked here, once, in words.
//
import AVFoundation
import AppKit
import CoreMedia
import Foundation
import ScreenCaptureKit

final class LabMacCapture: NSObject {
    typealias PictureHandler = (CVPixelBuffer, Double) -> Void
    typealias AudioHandler = ([Float], Double) -> Void

    static let shared = LabMacCapture()

    private let lock = NSLock()
    private var subscribers: [UUID: Subscriber] = [:]
    private var screen: LabScreenCapture?
    private var camera: LabCameraCapture?
    private var mic: LabMicCapture?
    private var problems: [String: String] = [:]

    struct Subscriber {
        var onScreen: PictureHandler
        var onCamera: PictureHandler
        var onAudio: AudioHandler
        var onProblem: (String) -> Void
    }

    /// Starts (when it is the first subscriber) and returns a token for `unsubscribe`.
    @discardableResult
    func subscribe(_ s: Subscriber) -> UUID {
        let id = UUID()
        lock.lock()
        subscribers[id] = s
        let first = subscribers.count == 1
        let known = problems.values.sorted()
        lock.unlock()
        known.forEach(s.onProblem)
        if first { start() }
        return id
    }

    func unsubscribe(_ id: UUID) {
        lock.lock()
        subscribers[id] = nil
        let empty = subscribers.isEmpty
        lock.unlock()
        if empty { stop() }
    }

    private func current() -> [Subscriber] { lock.lock(); defer { lock.unlock() }; return Array(subscribers.values) }

    private func report(_ key: String, _ text: String?) {
        lock.lock()
        if let text { problems[key] = text } else { problems[key] = nil }
        lock.unlock()
        if let text { current().forEach { $0.onProblem(text) } }
    }

    private func start() {
        let screen = LabScreenCapture()
        screen.onFrame = { [weak self] buffer, time in self?.current().forEach { $0.onScreen(buffer, time) } }
        screen.onProblem = { [weak self] text in self?.report("screen", text) }
        let camera = LabCameraCapture()
        camera.onFrame = { [weak self] buffer, time in self?.current().forEach { $0.onCamera(buffer, time) } }
        camera.onProblem = { [weak self] text in self?.report("camera", text) }
        let mic = LabMicCapture()
        mic.onBlock = { [weak self] samples, time in self?.current().forEach { $0.onAudio(samples, time) } }
        mic.onProblem = { [weak self] text in self?.report("mic", text) }
        self.screen = screen; self.camera = camera; self.mic = mic
        Task { await screen.start() }
        camera.start()
        mic.start()
    }

    private func stop() {
        let screen = self.screen, camera = self.camera, mic = self.mic
        self.screen = nil; self.camera = nil; self.mic = nil
        lock.lock(); problems = [:]; lock.unlock()
        Task { await screen?.stop() }
        camera?.stop()
        mic?.stop()
    }
}

// MARK: Screen (copied core of StageScreenSource)

final class LabScreenCapture: NSObject, SCStreamOutput, SCStreamDelegate {
    var onFrame: ((CVPixelBuffer, Double) -> Void)?
    var onProblem: ((String) -> Void)?
    /// The long edge of the picture the lab keeps: a 5K display is not streamed at 5K.
    static let maxLongEdge: CGFloat = 1920
    static let permissionMessage = "Screen Recording is off for Greenroom Lab. Allow it in System Settings \u{2192} Privacy & Security \u{2192} Screen & System Audio Recording, then reopen the app."

    private var stream: SCStream?
    private let queue = DispatchQueue(label: "greenroom.lab.screen", qos: .userInteractive)
    private let lock = NSLock()
    private var wanted = true

    func start() async {
        lock.lock(); wanted = true; lock.unlock()
        let content: SCShareableContent
        do { content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) }
        catch { onProblem?(Self.permissionMessage); return }
        guard let display = content.displays.first(where: { $0.displayID == CGMainDisplayID() }) ?? content.displays.first else {
            onProblem?("No screen was found to show."); return
        }
        // The Lab's own windows are left out, so the demo screen is not a hall of mirrors.
        let own = content.applications.filter { $0.bundleIdentifier == Bundle.main.bundleIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
        let configuration = SCStreamConfiguration()
        let scale = max(1, CGFloat(filter.pointPixelScale))
        let nativeW = filter.contentRect.width * scale, nativeH = filter.contentRect.height * scale
        let fit = min(1, Self.maxLongEdge / max(nativeW, nativeH, 1))
        configuration.width = max(2, Int((nativeW * fit).rounded()) & ~1)
        configuration.height = max(2, Int((nativeH * fit).rounded()) & ~1)
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 30)
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.showsCursor = true
        configuration.queueDepth = 4
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        do {
            try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)
            try await stream.startCapture()
        } catch {
            onProblem?(CGPreflightScreenCaptureAccess() ? "The screen could not be captured: \(error.localizedDescription)" : Self.permissionMessage)
            return
        }
        lock.lock()
        let stillWanted = wanted
        if stillWanted { self.stream = stream }
        lock.unlock()
        if !stillWanted { try? await stream.stopCapture() }
    }

    func stop() async {
        lock.lock(); wanted = false; let s = stream; stream = nil; lock.unlock()
        try? await s?.stopCapture()
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let raw = attachments.first?[.status] as? Int, SCFrameStatus(rawValue: raw) == .complete,
              let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        onFrame?(buffer, CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        onProblem?("The screen capture stopped: \(error.localizedDescription)")
    }
}

// MARK: Camera

final class LabCameraCapture: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    var onFrame: ((CVPixelBuffer, Double) -> Void)?
    var onProblem: ((String) -> Void)?

    private let session = AVCaptureSession()
    private let output = AVCaptureVideoDataOutput()
    private let queue = DispatchQueue(label: "greenroom.lab.camera", qos: .userInitiated)

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: run()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] ok in
                if ok { self?.run() } else { self?.onProblem?("Camera access is off for Greenroom Lab (System Settings \u{2192} Privacy & Security \u{2192} Camera).") }
            }
        default: onProblem?("Camera access is off for Greenroom Lab (System Settings \u{2192} Privacy & Security \u{2192} Camera).")
        }
    }

    private func run() {
        queue.async { [self] in
            guard let device = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: device) else {
                onProblem?("This Mac has no camera to show."); return
            }
            session.beginConfiguration()
            if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }
            if session.canAddInput(input) { session.addInput(input) }
            output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: queue)
            if session.canAddOutput(output) { session.addOutput(output) }
            session.commitConfiguration()
            session.startRunning()
        }
    }

    func stop() {
        queue.async { [self] in
            output.setSampleBufferDelegate(nil, queue: nil)
            if session.isRunning { session.stopRunning() }
            for i in session.inputs { session.removeInput(i) }
            for o in session.outputs { session.removeOutput(o) }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        onFrame?(buffer, CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds)
    }
}

// MARK: Microphone (Greenroom's MicrophoneTap)

final class LabMicCapture {
    var onBlock: (([Float], Double) -> Void)?
    var onProblem: ((String) -> Void)?
    private let tap = MicrophoneTap()

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: run()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] ok in
                if ok { self?.run() } else { self?.onProblem?(Self.deniedMessage) }
            }
        default: onProblem?(Self.deniedMessage)
        }
    }

    static let deniedMessage = "Microphone access is off for Greenroom Lab (System Settings \u{2192} Privacy & Security \u{2192} Microphone)."

    private func run() {
        tap.onSamples = { [weak self] buffer in
            guard let self, let block = AudioMixer.floats(from: buffer) else { return }
            self.onBlock?(TakeVoices.mono(block.samples), block.time)
        }
        tap.start(uid: "") { [weak self] outcome in
            switch outcome {
            case .running: break
            case .denied: self?.onProblem?(Self.deniedMessage)
            case .noDevice: self?.onProblem?("This Mac has no microphone to listen to.")
            case .failed(let why): self?.onProblem?("The microphone could not start: \(why)")
            }
        }
    }

    func stop() { tap.stop() }
}
