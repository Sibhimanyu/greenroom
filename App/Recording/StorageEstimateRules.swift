//
//  StorageEstimateRules.swift
//  Greenroom
//
//  "About 14 hours of recording left": the free space on the save folder's volume, less a safety reserve, divided by
//  what an hour of a take costs with the CURRENT settings. Pure Foundation; the tests compile this file as it is.
//
//  The cost of an hour is MEASURED when there are takes to measure (the newest sessions' folder bytes over their
//  video seconds, for the same kind of take), and otherwise worked out from what the recorder is configured to write:
//  the flat copy (`StageEncoderRules`), the layers a take saves (`LayerEncoderRules`, `TakeLayerPolicy`; a meeting's
//  other people and shared screen too, R148), a second camera, and the per-person voices (`VoiceRules`). Spec: studio-recording R125.
//
import CoreGraphics
import Foundation

enum StorageEstimateRules {
    /// Kept free so the estimate never says "all of it": the system and the take's own tail need room.
    static let reserveBytes: Int64 = 2_000_000_000
    /// Under this many minutes the line turns to the warning tone.
    static let warnMinutes = 10.0
    /// How many of the newest sessions are measured.
    static let measuredSessions = 5
    /// A session shorter than this says nothing about a rate (a test tap of the Record button).
    static let minimumSampleSeconds = 60.0

    /// The kind of take whose cost is being asked for: the Home tab's mode. Stage and Record write the same files today,
    /// but each keeps its own average because their pictures differ.
    enum Kind: String, Equatable, CaseIterable {
        case meeting, record, stage
        var word: String { rawValue.capitalized }

        /// A session's mode: what session.json says (`mode`), else its `kind` (Record wrote "recording" before `mode`
        /// existed), else a meeting.
        static func of(mode: String?, kind: String?) -> Kind {
            if let mode, let k = Kind(rawValue: mode) { return k }
            return kind == "recording" ? .record : .meeting
        }
    }

    /// What the current settings write, as plain facts.
    struct Settings: Equatable {
        var kind: Kind
        /// A take saves the owner's screen as its own file (when one is shared).
        var savesScreenLayer = true
        var cameras = 1
        /// Meeting only: one file per person, as `VoiceRules` writes them; `voices` is a guess at how many people talk.
        var savesEachVoice = false
        var voices = 4
        /// Meeting only (R148): a guess at how many others have their camera on, and whether someone shares a screen.
        var people = 4
        var canvas = CGSize(width: 1920, height: 1080)
    }

    /// One finished session: all its bytes over the seconds of its video.
    struct Sample: Equatable {
        var kind: Kind
        var bytes: Int64
        var seconds: Double
        var bytesPerSecond: Double { seconds > 0 ? Double(bytes) / seconds : 0 }
    }

    enum Basis: Equatable {
        /// Average of this many recent sessions of the same kind.
        case measured(sessions: Int)
        case configured
    }

    struct Rate: Equatable {
        var bytesPerSecond: Double
        var basis: Basis
        var bytesPerHour: Double { bytesPerSecond * 3600 }
    }

    /// From the encoder's configured bitrates; the real files are usually a little smaller.
    static func configuredBytesPerSecond(_ s: Settings) -> Double {
        var bits = Double(StageEncoderRules.averageBitrate(for: s.canvas) + StageEncoderRules.audioBitrate)
        if s.savesScreenLayer { bits += Double(LayerEncoderRules.screen.averageBitrate) }
        bits += Double(max(0, s.cameras) * LayerEncoderRules.camera.averageBitrate)
        if s.kind == .meeting {
            bits += Double(max(0, s.people) * LayerEncoderRules.personBitrate)
            if s.savesEachVoice { bits += Double(max(0, s.voices) * 64_000) }
        }
        return bits / 8
    }

    /// The newest samples of this kind win; with none, the configuration speaks.
    static func rate(settings: Settings, samples: [Sample]) -> Rate {
        let usable = samples.filter { $0.kind == settings.kind && $0.seconds >= minimumSampleSeconds && $0.bytes > 0 }
            .prefix(measuredSessions)
        guard !usable.isEmpty else { return Rate(bytesPerSecond: configuredBytesPerSecond(settings), basis: .configured) }
        let bytes = usable.reduce(0.0) { $0 + Double($1.bytes) }
        let seconds = usable.reduce(0.0) { $0 + $1.seconds }
        return Rate(bytesPerSecond: bytes / seconds, basis: .measured(sessions: usable.count))
    }

    /// Rooms warns when a recording has about this long before it stops itself.
    static let roomWarnMinutes = 15

    /// Whole minutes until a rolling recording fills the disk, at the rate it has been writing. Nil before there is
    /// enough of it to say.
    static func minutesUntilStop(freeBytes: Int64, stopsAt: Int64, recordedBytes: Int64, recordedSeconds: Double) -> Int? {
        guard recordedSeconds >= 20, recordedBytes > 0 else { return nil }
        let rate = Double(recordedBytes) / recordedSeconds
        return Int(Double(max(0, freeBytes - stopsAt)) / rate / 60)
    }

    static func secondsLeft(freeBytes: Int64, rate: Rate) -> Double {
        guard rate.bytesPerSecond > 0 else { return 0 }
        return Double(max(0, freeBytes - reserveBytes)) / rate.bytesPerSecond
    }

    struct Line: Equatable {
        var text: String
        var help: String
        var warning: Bool
    }

    /// The rate of every kind: measured where that kind has takes, configured where it has none.
    static func rates(settings: Settings, samples: [Sample]) -> [Kind: Rate] {
        var out: [Kind: Rate] = [:]
        for kind in Kind.allCases {
            var s = settings
            s.kind = kind
            out[kind] = rate(settings: s, samples: samples)
        }
        return out
    }

    /// `current` is the Home tab's mode: the line is about it; the help lists all three.
    static func line(freeBytes: Int64, current: Kind, rates: [Kind: Rate], volumeName: String?) -> Line {
        let rate = rates[current] ?? Rate(bytesPerSecond: 0, basis: .configured)
        let seconds = secondsLeft(freeBytes: freeBytes, rate: rate)
        let minutes = seconds / 60
        let on = volumeName.map { " on \($0)" } ?? ""
        let text: String
        if minutes < 1 {
            text = "Less than a minute of recording left\(on)"
        } else if minutes < 60 {
            text = "About \(roundedMinutes(minutes)) minutes of recording left\(on)"
        } else {
            text = "About \(hoursText(minutes / 60)) of recording left\(on)"
        }
        let parts = Kind.allCases.compactMap { kind -> String? in
            guard let r = rates[kind] else { return nil }
            let size = String(format: "%.1f", r.bytesPerHour / 1_000_000_000)
            return "\(kind.word) about \(size) GB an hour" + (r.basis == .configured ? " (estimate)" : "")
        }
        let help = parts.joined(separator: " \u{00B7} ")
            + ". Counts everything a take writes, the editing files too, from your recent sessions where there are some, from your settings where there are none. Saving an edit makes a new copy. Keeps 2 GB free."
        return Line(text: text, help: help, warning: minutes < warnMinutes)
    }

    private static func roundedMinutes(_ m: Double) -> Int {
        m < 10 ? max(1, Int(m.rounded())) : Int((m / 5).rounded()) * 5
    }

    private static func hoursText(_ h: Double) -> String {
        if h < 10 {
            let half = (h * 2).rounded() / 2
            let t = half.truncatingRemainder(dividingBy: 1) == 0 ? "\(Int(half))" : String(format: "%.1f", half)
            return half == 1 ? "1 hour" : "\(t) hours"
        }
        return "\(Int(h.rounded())) hours"
    }
}
