//
//  HelperSoundRules.swift
//
//  What the Mac itself plays (PROTOCOL.md 8, stream `sound`): the ScreenCaptureKit settings and how its planar
//  buffers become interleaved stereo. The control room's talk-back is played by this process (`HelperSpeaker`), so
//  `excludesCurrentProcessAudio` is what keeps the observer's voice out of the recording of the tester's Mac.
//
import CoreMedia
import ScreenCaptureKit

enum HelperSoundRules {
    static let channels = 2
    static let sampleRate = 48_000
    static let bitRate = 96_000

    static func configuration() -> SCStreamConfiguration {
        let c = SCStreamConfiguration()
        c.capturesAudio = true
        c.excludesCurrentProcessAudio = true
        c.sampleRate = sampleRate
        c.channelCount = channels
        // A stream needs a picture; make it as small and rare as it can be (the frames are thrown away).
        c.width = 2
        c.height = 2
        c.minimumFrameInterval = CMTime(value: 10, timescale: 1)
        return c
    }

    /// Interleaved stereo from planar channels (a mono source is heard on both sides).
    static func interleaved(_ planes: [[Float]]) -> [Float] {
        guard let left = planes.first else { return [] }
        let right = planes.count > 1 ? planes[1] : left
        let frames = min(left.count, right.count)
        var out = [Float](repeating: 0, count: frames * 2)
        for i in 0..<frames { out[i * 2] = left[i]; out[i * 2 + 1] = right[i] }
        return out
    }
}
