//
//  LabTranscriptRules.swift
//
//  The pure parts of a take's transcript: what is saved in `Take N.transcript.json`, how spoken words become lines,
//  how the two sides are put in one time order, search, and the .txt and .srt exports. Times are the take clock's,
//  because every voice file starts at the take's first frame (`LabRecorder`). Tested (LabTranscriptRulesTests).
//
import Foundation

struct LabTranscriptSegment: Codable, Equatable {
    /// The tester's device name as it is in file names, or "Control room".
    var speaker: String
    var startMs: Int
    var endMs: Int
    var text: String
}

struct LabTranscript: Codable, Equatable {
    var version = 1
    /// The language it was written down in ("en_IN").
    var language: String
    var segments: [LabTranscriptSegment]
    /// Speakers whose track could not be read. The others are still here.
    var missed: [String] = []

    static func decode(_ data: Data) -> LabTranscript? { try? JSONDecoder().decode(LabTranscript.self, from: data) }

    static func load(from url: URL) -> LabTranscript? { (try? Data(contentsOf: url)).flatMap(decode) }

    func save(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}

/// One voice file to write down.
struct LabTranscriptTrack: Equatable {
    var speaker: String
    var file: URL
}

enum LabTranscriptRules {
    /// A silence this long starts a new line.
    static let pauseMs = 900
    static let maximumLineMs = 15_000
    static let maximumLineWords = 40

    /// The tracks worth writing down: each tester's microphone, then the control room. What a tester's Mac played
    /// ("<Device> sound") is left out on purpose.
    static func tracks(in contents: LabTakeContents) -> [LabTranscriptTrack] {
        var out = contents.devices.compactMap { d in d.micFile.map { LabTranscriptTrack(speaker: d.folderName, file: $0) } }
        if let control = contents.controlRoomVoice { out.append(.init(speaker: LabTakeFiles.controlRoomVoiceName, file: control)) }
        return out
    }

    /// Words of one speaker to lines: a new line after a pause, after the end of a sentence, or when a line runs long.
    static func segments(words: [ScreenroomSpokenWord], speaker: String) -> [LabTranscriptSegment] {
        var out: [LabTranscriptSegment] = []
        var line: [ScreenroomSpokenWord] = []
        func close() {
            guard let first = line.first, let last = line.last else { return }
            out.append(.init(speaker: speaker, startMs: first.atMs, endMs: max(first.atMs, last.endMs),
                             text: line.map(\.text).joined(separator: " ")))
            line = []
        }
        for word in words.sorted(by: { $0.atMs < $1.atMs }) {
            let text = word.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if let first = line.first, let last = line.last,
               word.atMs - last.endMs >= pauseMs || word.endMs - first.atMs > maximumLineMs || line.count >= maximumLineWords
                || last.text.last.map({ ".?!".contains($0) }) == true {
                close()
            }
            line.append(.init(text: text, atMs: word.atMs, durationMs: word.durationMs))
        }
        close()
        return out
    }

    /// Both sides in the order they started speaking; a tie goes by speaker so the order never changes between runs.
    static func merged(_ tracks: [[LabTranscriptSegment]]) -> [LabTranscriptSegment] {
        tracks.flatMap { $0 }.sorted { ($0.startMs, $0.speaker, $0.endMs) < ($1.startMs, $1.speaker, $1.endMs) }
    }

    /// The lines shown beside one tester's picture: theirs and the control room's.
    static func lines(_ segments: [LabTranscriptSegment], tester: String) -> [LabTranscriptSegment] {
        segments.filter { $0.speaker == tester || $0.speaker == LabTakeFiles.controlRoomVoiceName }
    }

    /// The line being said at `ms`: the latest one that has started and not been over for more than a second.
    static func currentIndex(in segments: [LabTranscriptSegment], atMs ms: Int) -> Int? {
        segments.lastIndex { $0.startMs <= ms && ms <= $0.endMs + 1000 }
    }

    // MARK: Search

    static func words(of query: String) -> [String] { query.split(whereSeparator: \.isWhitespace).map(String.init) }

    /// Every word typed is somewhere in the line, its speaker's name or its time, as the Moments list matches.
    static func matches(_ segment: LabTranscriptSegment, name: String, query: String) -> Bool {
        let hay = "\(segment.text) \(name) \(clock(segment.startMs))"
        return words(of: query).allSatisfy { hay.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }

    /// Where the typed words are in `text`, for highlighting.
    static func highlights(in text: String, query: String) -> [Range<String.Index>] {
        var out: [Range<String.Index>] = []
        for word in words(of: query) {
            var from = text.startIndex
            while let found = text.range(of: word, options: [.caseInsensitive, .diacriticInsensitive], range: from..<text.endIndex) {
                out.append(found)
                from = found.upperBound
            }
        }
        return out.sorted { $0.lowerBound < $1.lowerBound }
    }

    // MARK: Export

    /// "2:05", or "1:02:05" past an hour.
    static func clock(_ ms: Int) -> String {
        let s = max(0, ms) / 1000
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    static func text(_ segments: [LabTranscriptSegment], name: (String) -> String) -> String {
        segments.map { "\(clock($0.startMs))  \(name($0.speaker)): \($0.text)\n" }.joined()
    }

    static func srtTime(_ ms: Int) -> String {
        let t = max(0, ms)
        return String(format: "%02d:%02d:%02d,%03d", t / 3_600_000, t / 60_000 % 60, t / 1000 % 60, t % 1000)
    }

    static func srt(_ segments: [LabTranscriptSegment], name: (String) -> String) -> String {
        segments.enumerated().map { i, s in
            // A player skips a subtitle that lasts no time.
            "\(i + 1)\n\(srtTime(s.startMs)) --> \(srtTime(max(s.endMs, s.startMs + 500)))\n\(name(s.speaker)): \(s.text)\n"
        }.joined(separator: "\n")
    }
}
