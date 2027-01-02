//
//  MicrophoneTap.swift
//  Greenroom
//
//  The microphone, read for the recorder.
//
//  The meeting opens the same microphone through the Zoom SDK. CoreAudio lets
//  several readers share one input, so this takes nothing from it. An empty uid
//  means the system's input, and a chosen microphone is its CoreAudio uid, which is
//  what AVFoundation calls `uniqueID`.
//
//  Buffers come out as 48 kHz stereo float PCM whatever the device is, so a
//  mono headset and a six-channel interface both feed the AAC encoder the same
//  shape. Timestamps are on the host clock, the same clock as the stage
//  frames (checked by the recorder's harness).
//
//  No app-only dependencies, so the recorder can be compiled and measured on
//  its own.
//

import AVFoundation
import CoreAudio
import Foundation

final class MicrophoneTap: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    typealias StartResult = MicStartOutcome

    /// Things that happen to a running tap. Delivered on the tap's control queue.
    enum Event {
        case defaultInputChanged      // the system's input device moved
        case deviceLost(String)       // unplugged, or the session hit a runtime error
    }

    /// Set once before `start`.
    var onEvent: ((Event) -> Void)?

    /// Called on the tap's own queue for every buffer. Must return quickly.
    var onSamples: ((CMSampleBuffer) -> Void)?

    private let session = AVCaptureSession()
    private let output = AVCaptureAudioDataOutput()
    private let sampleQueue = DispatchQueue(label: "greenroom.recorder.mic.samples", qos: .userInitiated)
    private let controlQueue = DispatchQueue(label: "greenroom.recorder.mic.control")
    private var configuredUID: String?
    private var watchedDevice: AVCaptureDevice?
    /// Identifies the current watch; a notification from an earlier one is ignored (control queue).
    private var watchToken = 0
    private var observers: [NSObjectProtocol] = []
    private var defaultListener: AudioObjectPropertyListenerBlock?
    private let stateLock = NSLock()
    private var _activeDeviceUID: String?

    /// The uid of the device the tap is reading now (nil when stopped).
    var activeDeviceUID: String? { stateLock.withLock { _activeDeviceUID } }

    /// Today's system input, by uid.
    static var systemDefaultUID: String? { AVCaptureDevice.default(for: .audio)?.uniqueID }

    static var isAuthorized: Bool { AVCaptureDevice.authorizationStatus(for: .audio) == .authorized }

    /// Starts reading. Never prompts: asking for permission is the app's
    /// job (the meeting already does), and a recorder that pops a dialog
    /// mid-class is worse than one that records silence and says so.
    func start(uid: String, completion: @escaping (StartResult) -> Void) {
        controlQueue.async { [self] in
            guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
                completion(.denied); return
            }
            let device = (uid.isEmpty ? nil : AVCaptureDevice(uniqueID: uid)) ?? AVCaptureDevice.default(for: .audio)
            guard let device else { completion(.noDevice); return }
            if session.isRunning { session.stopRunning() }
            if let why = configure(device) { completion(.failed(why)); return }
            session.startRunning()
            configuredUID = uid
            if session.isRunning {
                stateLock.withLock { _activeDeviceUID = device.uniqueID }
                watch(device)
                completion(.running(device.localizedName))
            } else {
                completion(.failed("session did not start"))
            }
        }
    }

    /// Lab (CR50): the session set up and not started, so that `start` is quicker. Nothing is read and no light comes on.
    func prepare(uid: String = "") {
        controlQueue.async { [self] in
            guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized, !session.isRunning,
                  let device = (uid.isEmpty ? nil : AVCaptureDevice(uniqueID: uid)) ?? AVCaptureDevice.default(for: .audio) else { return }
            _ = configure(device)
        }
    }

    /// Why it could not, or nil (control queue).
    private func configure(_ device: AVCaptureDevice) -> String? {
            let ready = (session.inputs.first as? AVCaptureDeviceInput)?.device.uniqueID == device.uniqueID && session.outputs.contains(output)
            if !ready { for input in session.inputs { session.removeInput(input) } }
            session.beginConfiguration()
            if !ready {
                do {
                    let input = try AVCaptureDeviceInput(device: device)
                    guard session.canAddInput(input) else { session.commitConfiguration(); return "cannot add input" }
                    session.addInput(input)
                } catch {
                    session.commitConfiguration(); return error.localizedDescription
                }
            }
            if !session.outputs.contains(output) {
                guard session.canAddOutput(output) else { session.commitConfiguration(); return "cannot add output" }
                session.addOutput(output)
            }
            output.audioSettings = [
                AVFormatIDKey: kAudioFormatLinearPCM,
                AVSampleRateKey: 48_000,
                AVNumberOfChannelsKey: 2,
                AVLinearPCMBitDepthKey: 32,
                AVLinearPCMIsFloatKey: true,
                AVLinearPCMIsBigEndianKey: false,
                AVLinearPCMIsNonInterleaved: false,
            ]
            output.setSampleBufferDelegate(self, queue: sampleQueue)
            session.commitConfiguration()
            return nil
    }

    func stop() {
        controlQueue.async { [self] in
            unwatch()
            stateLock.withLock { _activeDeviceUID = nil }
            output.setSampleBufferDelegate(nil, queue: nil)
            if session.isRunning { session.stopRunning() }
            for input in session.inputs { session.removeInput(input) }
        }
    }

    // MARK: Watching (control queue)

    private func watch(_ device: AVCaptureDevice) {
        unwatch()
        watchedDevice = device
        let token = watchToken
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVCaptureDevice.wasDisconnectedNotification,
                                            object: device, queue: nil) { [weak self] _ in
            self?.controlQueue.async { self?.lost("\(device.localizedName) was unplugged", token: token) }
        })
        observers.append(center.addObserver(forName: AVCaptureSession.runtimeErrorNotification,
                                            object: session, queue: nil) { [weak self] note in
            let why = (note.userInfo?[AVCaptureSessionErrorKey] as? NSError)?.localizedDescription ?? "capture error"
            self?.controlQueue.async { self?.lost(why, token: token) }
        })
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            self.controlQueue.async { self.onEvent?(.defaultInputChanged) }
        }
        defaultListener = block
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, controlQueue, block)
    }

    private func unwatch() {
        watchToken += 1
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers = []
        watchedDevice = nil
        if let block = defaultListener {
            var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                     mScope: kAudioObjectPropertyScopeGlobal,
                                                     mElement: kAudioObjectPropertyElementMain)
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, controlQueue, block)
            defaultListener = nil
        }
    }

    private func lost(_ why: String, token: Int) {
        guard token == watchToken, watchedDevice != nil else { return }
        unwatch()      // one loss, one event: the second notification for the same loss finds nothing watched
        stateLock.withLock { _activeDeviceUID = nil }
        onEvent?(.deviceLost(why))
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        onSamples?(sampleBuffer)
    }
}
