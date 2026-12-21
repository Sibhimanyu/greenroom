//
//  MeetingAudioClock.swift (shim)
//
//  SharedSoundRules (shared with Greenroom, needed by TakeVoices and crash
//  recovery for voice-file names) keeps one `MeetingAudioClock` per Zoom
//  sharer. The real type sits in App/Zoom/MeetingAudioRules.swift, and Lab
//  must not compile App/Zoom. This copy is the same small struct (the 48 kHz
//  rate is the one MeetingAudioPCM.sampleRate names there). Lab never feeds
//  it: it only has to exist for SharedSoundRules to compile.
//
import Foundation

struct MeetingAudioClock {
    static let tolerance = 0.1
    private var expected: Double?

    mutating func stamp(arrival: Double, frames: Int) -> Double {
        let length = Double(max(0, frames)) / 48_000
        guard arrival.isFinite else { return expected ?? 0 }
        let raw = arrival - length
        var start = raw
        if let expected, abs(raw - expected) <= Self.tolerance { start = expected }
        expected = start + length
        return start
    }

    mutating func reset() { expected = nil }
}
