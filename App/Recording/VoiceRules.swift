//
//  VoiceRules.swift
//  Greenroom
//
//  The pure parts of "Save each person's voice separately"
//  (docs/specs/recording-voices-and-chat.md): which settings let it run, how a
//  file is named, where each block of audio lands so every voice file lines up
//  with the take's first frame, which voices were silent, and the small JSON
//  list kept beside the files. Foundation only; the tests compile this file as
//  it is.
//

import Foundation

enum VoiceRules {
    /// R3.3: voice files per take, the owner's included.
    static let maxVoices = 16
    /// R3.4: a block whose loudest sample is under this counts as silence (about -60 dBFS).
    static let silencePeak: Float = 0.001
    static let sampleRate = 48_000
    /// crash-safe-recording R1: a voice file is written in pieces this long. Half the take's 2 s: a quiet voice
    /// is only padded to a second behind the take, so its last piece would otherwise trail by up to 4 s.
    static let fragmentSeconds: Double = RecordingSafety.voiceFragmentSeconds
    /// How often each voice is padded with silence up to just behind the take's position.
    static let padTickSeconds: Double = 0.5
    /// R5.3, R5.4: a difference this small (1 ms) is the same instant, not a gap or an overlap.
    static let toleranceFrames = 48

    /// R1.4: the voices toggle shows only while the meeting's audio is included.
    static func showsVoiceToggle(includeMeetingAudio: Bool) -> Bool { includeMeetingAudio }

    /// R2.1: voices need the meeting's audio feed to be wanted and both settings on.
    static func wantsVoices(meetingAudioWanted: Bool, saveEachVoice: Bool) -> Bool {
        meetingAudioWanted && saveEachVoice
    }

    // MARK: Names (R4)

    /// R4.2: safe as a file name, 40 characters at most, "Guest" when nothing is left.
    static func safeName(_ raw: String, fallback: String = "Guest") -> String {
        let unsafe = CharacterSet(charactersIn: "/:\\").union(.controlCharacters).union(.newlines)
        let replaced = raw.unicodeScalars.map { unsafe.contains($0) ? "-" : String($0) }.joined()
        let collapsed = replaced.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let trimmed = String(collapsed.prefix(40))
            .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".")))
        return trimmed.isEmpty ? fallback : trimmed
    }

    /// R5.1 and R5.3 in frames: where a block of `frames` whose file time is
    /// `seconds` (the take's first frame is 0) sits on the 48 kHz grid.
    static func frame(at seconds: Double) -> Int { SoundGuards.clampedInt((seconds * Double(sampleRate)).rounded()) }
}

/// R4.3: hands out unique file names for one take.
struct VoiceNamer {
    private var used: Set<String> = []

    /// "Priya.m4a", then "Priya (2).m4a". The owner's name gets " (you)".
    mutating func claim(displayName: String, isOwner: Bool) -> String {
        let base = VoiceRules.safeName(displayName, fallback: isOwner ? "Me" : "Guest")
        let stem = isOwner ? "\(base) (you)" : base
        var candidate = stem
        var counter = 2
        while used.contains(candidate.lowercased()) {
            candidate = "\(stem) (\(counter))"
            counter += 1
        }
        used.insert(candidate.lowercased())
        return "\(candidate).m4a"
    }
}

/// R5: one voice's place on the take's timeline. Counts the frames written so
/// far and says how much silence to write before a block, or how much of its
/// start to cut off, so the file stays on the take's clock.
struct VoiceTrack: Equatable {
    struct Placement: Equatable {
        /// Frames of silence to write first.
        var silence: Int
        /// Frames to cut off the start of the block.
        var skip: Int
        /// Frames of the block to write (zero when all of it is cut).
        var keep: Int
    }

    private(set) var written = 0

    /// A block of `frames` that starts `fileSeconds` into the take.
    /// Updates the count as if the placement was written.
    mutating func place(fileSeconds: Double, frames: Int) -> Placement {
        let target = VoiceRules.frame(at: fileSeconds)
        var silence = 0, skip = 0
        let difference = target - written
        if difference > VoiceRules.toleranceFrames {
            silence = difference
        } else if difference < -VoiceRules.toleranceFrames {
            skip = -difference
        }
        // Before the first frame (R5.5) the same rule cuts the start: the
        // track begins at 0, so a negative target is an overlap with nothing.
        let kept = max(0, frames - skip)
        written += silence + kept
        return Placement(silence: silence, skip: min(skip, frames), keep: kept)
    }

    /// A placement could only be written in part (the writer was not ready):
    /// the track is what really reached the file, so the next block refills the gap.
    mutating func confirm(written frames: Int) { written = frames }

    /// R5.7: frames of silence that bring the file up to `seconds`. Zero when already there.
    mutating func pad(toSeconds seconds: Double) -> Int {
        let missing = max(0, VoiceRules.frame(at: seconds) - written)
        written += missing
        return missing
    }
}

/// R3.4 and R7.1: how much real sound a voice had, counted block by block.
struct VoiceActivity: Equatable {
    private(set) var peak: Float = 0
    private(set) var heardFrames = 0
    /// File frame of the first block above silence.
    private(set) var firstHeardFrame: Int?

    /// `samples` mono, starting at file frame `frame`.
    mutating func observe(_ samples: [Float], atFrame frame: Int) {
        var top: Float = 0
        for s in samples { top = max(top, abs(s)) }
        peak = max(peak, top)
        guard top >= VoiceRules.silencePeak else { return }
        heardFrames += samples.count
        if firstHeardFrame == nil { firstHeardFrame = frame }
    }

    var wasSilent: Bool { peak < VoiceRules.silencePeak }
    var secondsHeard: Double { Double(heardFrames) / Double(VoiceRules.sampleRate) }
    var firstHeardMs: Int { Int(Double(firstHeardFrame ?? 0) / Double(VoiceRules.sampleRate) * 1000) }
}

/// R7: one line of `voices.json`.
struct VoiceEntry: Codable, Equatable, Identifiable {
    var name: String
    var userID: UInt32
    var file: String
    var firstHeardMs: Int
    var secondsHeard: Double
    /// R122: nil for a person's voice. True for the Wi-Fi phone's microphone: its sound is not in the recording's mix, so the
    /// editor plays it beside the recording's own sound (muted until turned on) instead of replacing it.
    var beside: Bool? = nil
    /// A room's microphones beside the Main one (extra ones and phones) are in the recording's mix too, so their files
    /// are never played on top of it, and are part of the sound when the voices replace it.
    var inMix: Bool? = nil
    /// In the live list of a room take only, for recovery: your own file, kept only if somebody else's voice is.
    var ifJoined: Bool? = nil
    /// In the live list only: somebody else's voice.
    var guest: Bool? = nil

    var id: String { file }
}

/// Where a take's voices live and the list that names them.
enum VoiceStore {
    static let listName = "voices.json"
    /// While a take runs: the files opened so far (crash recovery reads it; a normal end removes it). Not a voice list.
    static let liveName = "voices-live.json"

    static func saveLive(_ entries: [VoiceEntry], in folder: URL) {
        try? encode(entries)?.write(to: folder.appendingPathComponent(liveName), options: .atomic)
    }

    static func loadLive(in folder: URL) -> [VoiceEntry] {
        (try? Data(contentsOf: folder.appendingPathComponent(liveName))).flatMap(decode) ?? []
    }

    static func removeLive(in folder: URL) { try? FileManager.default.removeItem(at: folder.appendingPathComponent(liveName)) }

    /// `Take.mp4` -> `Take voices/`, beside it.
    static func folder(for recording: URL) -> URL {
        TakeFiles.voicesFolder(for: recording)
    }

    static func listURL(in folder: URL) -> URL { folder.appendingPathComponent(listName) }

    static func encode(_ entries: [VoiceEntry]) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? encoder.encode(entries)
    }

    static func decode(_ data: Data) -> [VoiceEntry]? { try? JSONDecoder().decode([VoiceEntry].self, from: data) }

    @discardableResult
    static func save(_ entries: [VoiceEntry], in folder: URL) -> Bool {
        guard let data = encode(entries) else { return false }
        return (try? data.write(to: listURL(in: folder), options: .atomic)) != nil
    }

    /// The take's voices whose files are still there; empty when it has none.
    static func load(for recording: URL, fileManager: FileManager = .default) -> [VoiceEntry] {
        let dir = folder(for: recording)
        guard let data = try? Data(contentsOf: listURL(in: dir)), let all = decode(data) else { return [] }
        return all.filter { fileManager.fileExists(atPath: dir.appendingPathComponent($0.file).path) }
    }
}
