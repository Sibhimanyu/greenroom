//
//  HelperMicCapture.swift
//
//  The microphone through Greenroom's own `MicrophoneTap` (App/Recording/MicrophoneTap.swift, compiled in place):
//  48 kHz Float32 buffers on the host-time clock, device-loss and default-device-change handling included. Buffers
//  go through `AudioMixer.floats(from:)` (also compiled in place) to plain floats and are averaged to mono the way
//  `TakeVoices.mono` does (App/Recording/TakeVoices.swift; a three-line copy, since that file brings the take files).
//
//  Permission: the tap never prompts. This asks once, in words, before it starts.
//
import AVFoundation
import Foundation

final class HelperMicCapture: MicSource, InterruptibleSource {
    static let deniedMessage = "Microphone access is off for Greenroom Lab Helper (System Settings \u{2192} Privacy & Security \u{2192} Microphone)."

    var onInterrupt: ((CaptureInterruption, String) -> Void)?
    private let tap = MicrophoneTap()
    private var onState: ((HelperCaptureStatus, String?) -> Void)?

    func start(onSamples: @escaping ([Float], Double) -> Void, onState: @escaping (HelperCaptureStatus, String?) -> Void) {
        self.onState = onState
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: run(onSamples)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] ok in
                if ok { self?.run(onSamples) } else { onState(.denied, Self.deniedMessage) }
            }
        default: onState(.denied, Self.deniedMessage)
        }
    }

    private func run(_ onSamples: @escaping ([Float], Double) -> Void) {
        tap.onSamples = { buffer in
            guard let block = AudioMixer.floats(from: buffer) else { return }
            onSamples(Self.mono(block.samples), block.time)
        }
        tap.onEvent = { [weak self] event in
            switch event {
            case .defaultInputChanged: break          // MicrophoneTap keeps reading the device it opened
            case .deviceLost(let why):
                if let onInterrupt = self?.onInterrupt { onInterrupt(.failed, why) } else { self?.onState?(.unavailable, why) }
            }
        }
        tap.start(uid: "") { [weak self] outcome in
            switch outcome {
            case .running(let name): self?.onState?(.running, name)
            case .denied: self?.onState?(.denied, Self.deniedMessage)
            case .noDevice: self?.onState?(.unavailable, "This Mac has no microphone.")
            case .failed(let why): self?.onState?(.unavailable, "The microphone could not start: \(why)")
            }
        }
    }

    func stop() { tap.stop() }

    /// Stereo interleaved to mono: `TakeVoices.mono`.
    static func mono(_ stereo: [Float]) -> [Float] {
        let frames = stereo.count / 2
        var out = [Float](repeating: 0, count: frames)
        for i in 0..<frames { out[i] = (stereo[i * 2] + stereo[i * 2 + 1]) * 0.5 }
        return out
    }
}
