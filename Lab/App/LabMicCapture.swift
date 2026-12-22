//
//  LabMicCapture.swift
//
//  This Mac's microphone as 48 kHz mono float blocks, for the control room's talk-back voice (`LabAudioIO`).
//  Reuse: Greenroom's `MicrophoneTap` (with `AudioMixer.floats(from:)` and `TakeVoices.mono`).
//  Never prompts for the microphone from inside the tap (it never does); permission is asked here, once, in words.
//
import AVFoundation
import Foundation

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

    static let deniedMessage = "Microphone access is off for Greenroom Lab. Allow it in System Settings \u{2192} Privacy & Security \u{2192} Microphone."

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
