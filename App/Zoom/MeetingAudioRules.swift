//
//  MeetingAudioRules.swift
//  Greenroom
//
//  The pure parts of "Include the meeting's audio" (docs/specs/meeting-audio.md):
//  turning Zoom's raw buffer into floats, stamping it on the host clock, the
//  rule for when the feed runs and the sentences for when Zoom says no.
//  Foundation only; the tests compile this file as it is.
//

import Foundation

/// Zoom's raw audio buffer (signed 16-bit little-endian PCM, interleaved) as
/// the mixer's format: interleaved stereo Float32. 48 kHz only.
enum MeetingAudioPCM {
    enum Rejection: Error, Equatable {
        case empty
        case channels(UInt32)
        case rate(UInt32)
        case tooLong(Int)

        /// Plain words for the log sentence.
        var words: String {
            switch self {
            case .empty: return "it was empty"
            case .channels(let n): return "it had \(n) channels, not 1 or 2"
            case .rate(let hz): return "it arrived at \(hz) Hz, not 48000 Hz"
            case .tooLong(let bytes): return "one block was \(bytes) bytes"
            }
        }
    }

    static let sampleRate: UInt32 = 48_000
    /// Zoom sends 10 ms blocks. A block over a second is not audio from Zoom (a bad length would otherwise ask for gigabytes).
    static let maxFrames = 48_000

    static func floats(bytes: UnsafeRawBufferPointer, sampleRate rate: UInt32, channels: UInt32)
        -> Result<[Float], Rejection> {
        guard channels == 1 || channels == 2 else { return .failure(.channels(channels)) }
        guard rate == sampleRate else { return .failure(.rate(rate)) }
        let perFrame = Int(channels) * MemoryLayout<Int16>.size
        let frames = bytes.count / perFrame            // a trailing partial frame is dropped
        guard frames > 0, let base = bytes.baseAddress else { return .failure(.empty) }
        guard frames <= maxFrames else { return .failure(.tooLong(bytes.count)) }
        var out = [Float](repeating: 0, count: frames * 2)
        for f in 0..<frames {
            let left = Int16(littleEndian: base.loadUnaligned(fromByteOffset: f * perFrame, as: Int16.self))
            let right = channels == 2
                ? Int16(littleEndian: base.loadUnaligned(fromByteOffset: f * perFrame + 2, as: Int16.self))
                : left
            out[f * 2] = Float(left) / 32_768
            out[f * 2 + 1] = Float(right) / 32_768
        }
        return .success(out)
    }
}

/// Host-clock stamps for buffers that arrive on a steady 10 ms beat with jitter.
/// Not thread safe: one callback thread uses it (the feed guards it with a lock).
struct MeetingAudioClock {
    /// A stamp within this of where the last buffer ended is not a gap or an overlap.
    static let tolerance = 0.1

    private var expected: Double?

    /// The stamp of a buffer of `frames` (48 kHz) that arrived at `arrival` host seconds.
    mutating func stamp(arrival: Double, frames: Int) -> Double {
        let length = Double(max(0, frames)) / Double(MeetingAudioPCM.sampleRate)
        // A host time that is not a number would reach the mixer's frame maths and trap there: it never leaves here.
        guard arrival.isFinite else { return expected ?? 0 }
        let raw = arrival - length
        var start = raw
        if let expected, abs(raw - expected) <= Self.tolerance { start = expected }
        expected = start + length
        return start
    }

    mutating func reset() { expected = nil }
}

enum MeetingAudioRules {
    /// R2.1: the feed runs for a recording in a live meeting (not Record-only) with the setting on.
    static func shouldStart(meetingLive: Bool, recordOnly: Bool, settingOn: Bool, recording: Bool) -> Bool {
        meetingLive && !recordOnly && settingOn && recording
    }
}

/// Why the recording has no meeting audio, and the one sentence that says so.
enum MeetingAudioRefusal: Equatable {
    case notHost
    case notAllowed
    case wouldNotStart
    case badFormat(String)

    /// What `canStartRawRecording` failing means, as far as we can tell.
    static func whenZoomRefuses(isHost: Bool?) -> MeetingAudioRefusal {
        isHost == false ? .notHost : .notAllowed
    }

    var sentence: String {
        let lead = "Recording without the meeting\u{2019}s audio: "
        switch self {
        case .notHost: return lead + "only the host can record the meeting\u{2019}s audio."
        case .notAllowed: return lead + "Zoom didn\u{2019}t allow it. Turn on Record to computer files in Settings, Devices, Recording."
        case .wouldNotStart: return lead + "Zoom would not start sending it."
        case .badFormat(let why): return lead + "Zoom sent it in a format Greenroom cannot use (\(why))."
        }
    }
}
