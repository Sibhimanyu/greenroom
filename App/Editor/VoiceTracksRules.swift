//
//  VoiceTracksRules.swift
//  Greenroom
//
//  The editor's voices as pure rules (docs/specs/editor-voice-tracks.md):
//  Mute, Solo and volume become one volume per track; a kept piece of the
//  video becomes a range of each voice file; the settings saved with the take;
//  the one-line fallback; the waveform buckets. Foundation only, so the test
//  target compiles it directly.
//

import Foundation

// MARK: - Mute, Solo and volume (R2)

struct VoiceLaneSetting: Codable, Equatable {
    var mute = false
    var solo = false
    /// A factor: 1 is the voice as recorded, 2 is double.
    var volume = 1.0

    static let maxVolume = 2.0
}

/// What the editor remembers about a take's voices (R5): the switch and one
/// setting per person, keyed by the voice file's name.
struct VoiceMixSettings: Codable, Equatable {
    var useSeparate = true
    var lanes: [String: VoiceLaneSetting] = [:]
    /// Several microphones (docs/specs/multiple-mics.md E3): the track made Main for the whole take, by file name. Nil: the
    /// take's own Main (the recording's sound, or the owner's voice).
    var mainFile: String?

    func lane(_ file: String) -> VoiceLaneSetting { lanes[file] ?? VoiceLaneSetting() }

    mutating func setMute(_ on: Bool, for file: String) {
        var lane = lane(file)
        lane.mute = on
        if on { lane.solo = false }   // R2.5
        lanes[file] = lane
    }

    mutating func setSolo(_ on: Bool, for file: String) {
        var lane = lane(file)
        lane.solo = on
        if on { lane.mute = false }   // R2.5
        lanes[file] = lane
    }

    mutating func setVolume(_ value: Double, for file: String) {
        var lane = lane(file)
        lane.volume = Self.clamp(value)
        lanes[file] = lane
    }

    /// R5.2: people who are no longer in the take's list are dropped.
    mutating func prune(to files: [String]) {
        let keep = Set(files)
        lanes = lanes.filter { keep.contains($0.key) }
        if let main = mainFile, !keep.contains(main) { mainFile = nil }
    }

    /// One volume per file, in the order given. R2.2 mute is silent; R2.3 with
    /// any solo, everyone not soloed is silent; R2.4 mute beats solo.
    func volumes(for files: [String]) -> [Float] {
        let anySolo = files.contains { lane($0).solo }
        return files.map { file in
            let lane = lane(file)
            if lane.mute { return 0 }
            if anySolo && !lane.solo { return 0 }
            return Float(Self.clamp(lane.volume))
        }
    }

    private static func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return 1 }
        return min(max(value, 0), VoiceLaneSetting.maxVolume)
    }
}

/// R5: the settings file inside the take's voices folder.
enum VoiceMixStore {
    static let fileName = "editor-mix.json"

    static func url(in folder: URL) -> URL { folder.appendingPathComponent(fileName) }

    static func encode(_ settings: VoiceMixSettings) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? encoder.encode(settings)
    }

    static func decode(_ data: Data) -> VoiceMixSettings? { try? JSONDecoder().decode(VoiceMixSettings.self, from: data) }

    @discardableResult
    static func save(_ settings: VoiceMixSettings, in folder: URL) -> Bool {
        guard let data = encode(settings) else { return false }
        return (try? data.write(to: url(in: folder), options: .atomic)) != nil
    }

    /// R5.3: a missing or corrupt file is the defaults.
    static func load(in folder: URL) -> VoiceMixSettings {
        guard let data = try? Data(contentsOf: url(in: folder)), let found = decode(data) else { return VoiceMixSettings() }
        return found
    }
}

// MARK: - Order (R1.3)

enum VoiceLaneOrder {
    /// The owner (named "... (you)") first, everyone else in their saved order.
    static func sorted(_ entries: [VoiceEntry]) -> [VoiceEntry] {
        entries.filter { $0.name.hasSuffix(" (you)") } + entries.filter { !$0.name.hasSuffix(" (you)") }
    }
}

extension VoiceLaneOrder {
    /// R122: when every voice is one that was never in the recording's mix (the phone's microphone), the edit keeps the
    /// recording's own sound and plays them beside it; with people's voices in the list they carry the whole meeting as before.
    static func besideRecordingSound(_ entries: [VoiceEntry]) -> Bool {
        !entries.isEmpty && entries.allSatisfy { $0.beside == true }
    }

    /// R122: a beside voice with no saved setting starts muted (it hears the room the main microphone already hears).
    static func startsMuted(_ entry: VoiceEntry) -> Bool { entry.beside == true && entry.inMix != true }

    /// Already heard: the recording's own sound plays, and this microphone is in it.
    static func isDoubled(_ entry: VoiceEntry, among entries: [VoiceEntry]) -> Bool {
        entry.inMix == true && besideRecordingSound(entries)
    }

    /// The volumes a render plays, one for each entry: silent for a file whose sound is already there.
    static func playing(_ volumes: [Float], of entries: [VoiceEntry]) -> [Float] {
        zip(entries, volumes).map { isDoubled($0, among: entries) ? 0 : $1 }
    }
}

// MARK: - Alignment (R4)

/// Where one kept piece reads a voice file and where it lands in the piece.
struct VoiceInsert: Equatable {
    /// Silence at the start of the piece, seconds (the voice file had not begun yet).
    var lead: Double
    /// Where to read in the voice file, seconds.
    var sourceStart: Double
    var duration: Double
}

enum VoiceAlignment {
    /// A voice file's time 0 is the take's first video frame, which sits at
    /// `videoStart` on the MP4's own timeline (0 unless it has an edit list or
    /// an offset). A piece starting at asset time `pieceStart` therefore reads
    /// the voice from `pieceStart - videoStart`. Nil: nothing of the voice falls in the piece.
    static func plan(pieceStart: Double, pieceDuration: Double, videoStart: Double,
                     voiceDuration: Double) -> VoiceInsert? {
        guard pieceDuration > 0, voiceDuration > 0 else { return nil }
        var source = pieceStart - videoStart
        var lead = 0.0
        var length = pieceDuration
        if source < 0 {
            lead = -source
            length -= lead
            source = 0
        }
        length = min(length, voiceDuration - source)
        guard length > 0.001 else { return nil }
        return VoiceInsert(lead: lead, sourceStart: source, duration: length)
    }
}

// MARK: - Missing or partial voices (R7)

enum VoiceAvailability: Equatable {
    /// The take has no voices list: no section.
    case none
    case usable
    /// One line for the section; the recording's own sound is used.
    case fallback(String)

    var isUsable: Bool { self == .usable }

    static func decide(listed: Int, missing: Int, unreadable: Int) -> VoiceAvailability {
        guard listed > 0 else { return .none }
        let bad = missing + unreadable
        guard bad > 0 else { return .usable }
        let subject = bad == 1 ? "One voice file" : "\(bad) voice files"
        let phrase: String
        switch (missing > 0, unreadable > 0) {
        case (true, true): phrase = "are missing or cannot be read"
        case (true, false): phrase = bad == 1 ? "is missing" : "are missing"
        default: phrase = "cannot be read"
        }
        return .fallback("\(subject) \(phrase), so the recording's own sound is used.")
    }
}

// MARK: - Waveform (R1.4)

/// Streams a mono file's samples into a fixed number of peak buckets.
struct WaveformBuckets {
    let totalFrames: Int
    let buckets: Int
    private(set) var peaks: [Float]
    private var frame = 0

    init(totalFrames: Int, buckets: Int) {
        self.totalFrames = max(0, totalFrames)
        self.buckets = max(1, buckets)
        peaks = [Float](repeating: 0, count: max(1, buckets))
    }

    mutating func add(_ samples: [Float]) {
        for sample in samples {
            guard frame < totalFrames else { return }
            let bucket = min(buckets - 1, frame * buckets / totalFrames)
            peaks[bucket] = max(peaks[bucket], abs(sample))
            frame += 1
        }
    }

    /// Scaled so the loudest bucket is 1; a file with no sound above -60 dBFS stays flat.
    static func normalised(_ peaks: [Float]) -> [Float] {
        guard let top = peaks.max(), top >= 0.001 else { return peaks.map { _ in 0 } }
        return peaks.map { $0 / top }
    }
}
