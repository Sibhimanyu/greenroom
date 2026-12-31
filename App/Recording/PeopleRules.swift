//
//  PeopleRules.swift
//  Greenroom
//
//  The pure parts of studio recording (docs/specs/studio-recording.md): when it
//  runs, how each person's file is named, which Zoom size to ask for, the
//  bitrate, the per-track decision between a real frame, a held frame and a
//  name card, the camera-on and share spans, and the `people.json` list with
//  its live twin `people.jsonl`. Foundation only; the tests compile this file
//  as it is.
//

import Foundation

enum PeopleRules {
    /// R3.3: person tracks per take (starting value; P0 confirms it).
    static let maxPeople = 8
    /// R4.4: a gap in frames longer than this, camera still on, holds the last frame.
    static let holdSeconds: Double = 1.0
    /// R4.3, R7.1: a name card is written at most this often.
    static let cardIntervalSeconds: Double = 1.0
    /// R9.1: fragment = keyframe = this long.
    static let fragmentSeconds = Int(RecordingSafety.fragmentSeconds)
    /// R6.3: a refused subscribe is retried this many times, this far apart.
    static let retryLimit = 3
    static let retryWaitSeconds = 8
    /// R7: the share's file name.
    static let shareFileName = "share.mp4"
    static let shareTier: PeopleTier = .p1080

    private static let baseBitrate = 2_500_000.0
    private static let basePixels = 1280.0 * 720.0
    private static let minBitrate = 500_000
    private static let maxBitrate = 10_000_000

    static func countText(_ n: Int) -> String { n == 1 ? "1 person's video was" : "\(n) people's video was" }

    /// R1.2: the toggle shows only while the meeting's audio is included.
    static func showsToggle(includeMeetingAudio: Bool) -> Bool { includeMeetingAudio }

    /// R2.1: needs the meeting audio feed, the setting, and a live meeting.
    static func wantsPeople(meetingAudioWanted: Bool, saveEachPersonVideo: Bool, inMeeting: Bool) -> Bool {
        meetingAudioWanted && saveEachPersonVideo && inMeeting
    }

    /// R6.1: what to ask Zoom for, per person.
    static func tier(count: Int) -> PeopleTier { count <= 4 ? .p720 : .p360 }

    /// R5.1: 2.5 Mbps at 1280x720, scaled by pixel count, 0.5 Mbps floor, capped at 4x the base.
    static func bitrate(width: Int, height: Int) -> Int {
        let scaled = baseBitrate * Double(max(0, width) * max(0, height)) / basePixels
        return min(maxBitrate, max(minBitrate, Int(scaled.rounded())))
    }

    /// `Take.mp4` -> `Take people/`, beside it.
    static func folder(for recording: URL) -> URL {
        let base = recording.deletingPathExtension().lastPathComponent
        return recording.deletingLastPathComponent().appendingPathComponent("\(base) people", isDirectory: true)
    }
}

/// The size asked of Zoom for one video source, smallest first.
enum PeopleTier: Int, Comparable, CaseIterable {
    case p90 = 90, p180 = 180, p360 = 360, p720 = 720, p1080 = 1080

    static func < (a: PeopleTier, b: PeopleTier) -> Bool { a.rawValue < b.rawValue }

    /// The next size down, if any.
    var lower: PeopleTier? { Self.allCases.last { $0 < self } }
}

/// R3.4: unique file names for one take's person tracks. Reuses the voices'
/// rules; "share" is reserved for the share track.
struct PeopleNamer {
    private var voices = VoiceNamer()

    init() {
        _ = voices.claim(displayName: "share", isOwner: false)
    }

    /// "Priya.mp4", then "Priya (2).mp4".
    mutating func claim(displayName: String) -> String {
        let voiceName = voices.claim(displayName: displayName, isOwner: false)
        return String(voiceName.dropLast(".m4a".count)) + ".mp4"
    }
}

/// R4: what one track writes for a frame or a clock tick. Times are seconds on
/// the take's file clock (0 = the take's first frame). The caller moves times
/// by the take's pauses (`PauseClock`) and drops frames inside a pause.
struct PeopleFrameGate: Equatable {
    enum Decision: Equatable {
        /// Nothing to write, and the frame is not wanted.
        case drop
        /// Nothing to write yet.
        case idle
        /// A real frame at this file time.
        case write(at: Double)
        /// Repeat the last frame at this file time.
        case hold(at: Double)
        /// Write the name card at this file time.
        case card(at: Double)
    }

    let takeStart: Double
    private var lastOutput: Double?
    private var hasFrame = false

    init(takeStart: Double) { self.takeStart = takeStart }

    /// R4.5: a frame stamped `time` on the same clock as `takeStart`.
    mutating func frame(at time: Double) -> Decision {
        let file = time - takeStart
        guard file >= 0 else { return .drop }
        // A held frame or card may already be ahead of a late frame: the file
        // never goes backwards.
        if let last = lastOutput, file < last { return .drop }
        lastOutput = file
        hasFrame = true
        return .write(at: file)
    }

    /// R4.3, R4.4: the clock tick, with whether the camera is on right now.
    mutating func tick(now: Double, cameraOn: Bool) -> Decision {
        let file = now - takeStart
        guard file >= 0 else { return .drop }
        let since = lastOutput.map { file - $0 }
        if cameraOn, hasFrame {
            guard let since, since > PeopleRules.holdSeconds else { return .idle }
            lastOutput = file
            return .hold(at: file)
        }
        // Camera off, left, or not seen yet.
        if let since, since < PeopleRules.cardIntervalSeconds { return .idle }
        lastOutput = file
        hasFrame = false
        return .card(at: file)
    }
}

// MARK: The list (R8)

struct PeopleSpan: Codable, Equatable {
    var startMs: Int
    var endMs: Int
}

struct ShareSpan: Codable, Equatable {
    var userID: UInt32
    var name: String
    var startMs: Int
    var endMs: Int
}

struct PeopleEntry: Codable, Equatable, Identifiable {
    var name: String
    var userID: UInt32
    var file: String
    var voiceFile: String?
    var firstSeenMs: Int
    var cameraOn: [PeopleSpan]

    var id: String { file }
}

struct PeopleShare: Codable, Equatable {
    var file: String
    var spans: [ShareSpan]
}

/// R8.1: `people.json`.
struct PeopleDocument: Codable, Equatable {
    var people: [PeopleEntry]
    var share: PeopleShare
}

/// R8.2: one line of `people.jsonl`.
enum PeopleEvent: Codable, Equatable {
    case appeared(userID: UInt32, name: String, file: String, voiceFile: String?, atMs: Int)
    case cameraOn(userID: UInt32, atMs: Int)
    case cameraOff(userID: UInt32, atMs: Int)
    case shareStarted(userID: UInt32, name: String, atMs: Int)
    case shareEnded(atMs: Int)
}

/// R7.3: camera-on spans per person and share spans. An open span closes at
/// the take's end.
struct PeopleTimeline: Equatable {
    private struct Person: Equatable {
        var name: String
        var file: String
        var voiceFile: String?
        var firstSeenMs: Int
        var spans: [PeopleSpan] = []
        var openFrom: Int?
    }

    private var order: [UInt32] = []
    private var persons: [UInt32: Person] = [:]
    private var shares: [ShareSpan] = []
    private var openShare: (userID: UInt32, name: String, startMs: Int)?

    static func == (a: PeopleTimeline, b: PeopleTimeline) -> Bool {
        a.document(totalMs: Int.max) == b.document(totalMs: Int.max)
    }

    mutating func personAppeared(userID: UInt32, name: String, file: String, voiceFile: String?, atMs: Int) {
        guard persons[userID] == nil else { return }
        order.append(userID)
        persons[userID] = Person(name: name, file: file, voiceFile: voiceFile, firstSeenMs: atMs)
    }

    /// Ignored for a person who has not appeared, and when already on.
    mutating func cameraOn(userID: UInt32, atMs: Int) {
        guard var p = persons[userID], p.openFrom == nil else { return }
        p.openFrom = atMs
        persons[userID] = p
    }

    mutating func cameraOff(userID: UInt32, atMs: Int) {
        guard var p = persons[userID], let from = p.openFrom else { return }
        p.spans.append(PeopleSpan(startMs: from, endMs: max(from, atMs)))
        p.openFrom = nil
        persons[userID] = p
    }

    /// A new sharer closes the previous span (R7.2).
    mutating func shareStarted(userID: UInt32, name: String, atMs: Int) {
        shareEnded(atMs: atMs)
        openShare = (userID, name, atMs)
    }

    mutating func shareEnded(atMs: Int) {
        guard let open = openShare else { return }
        shares.append(ShareSpan(userID: open.userID, name: open.name, startMs: open.startMs, endMs: max(open.startMs, atMs)))
        openShare = nil
    }

    mutating func apply(_ event: PeopleEvent) {
        switch event {
        case let .appeared(userID, name, file, voiceFile, atMs):
            personAppeared(userID: userID, name: name, file: file, voiceFile: voiceFile, atMs: atMs)
        case let .cameraOn(userID, atMs): cameraOn(userID: userID, atMs: atMs)
        case let .cameraOff(userID, atMs): cameraOff(userID: userID, atMs: atMs)
        case let .shareStarted(userID, name, atMs): shareStarted(userID: userID, name: name, atMs: atMs)
        case let .shareEnded(atMs): shareEnded(atMs: atMs)
        }
    }

    /// The list as it stands, open spans closed at `totalMs`.
    func document(totalMs: Int) -> PeopleDocument {
        var copy = self
        for id in order { copy.cameraOff(userID: id, atMs: totalMs) }
        copy.shareEnded(atMs: totalMs)
        let people = order.compactMap { id -> PeopleEntry? in
            guard let p = copy.persons[id] else { return nil }
            return PeopleEntry(name: p.name, userID: id, file: p.file, voiceFile: p.voiceFile,
                               firstSeenMs: p.firstSeenMs, cameraOn: p.spans)
        }
        return PeopleDocument(people: people, share: PeopleShare(file: PeopleRules.shareFileName, spans: copy.shares))
    }
}

/// Where a take's people live, `people.json` and its live twin.
enum PeopleStore {
    static let documentName = "people.json"
    static let liveName = "people.jsonl"

    static func documentURL(in folder: URL) -> URL { folder.appendingPathComponent(documentName) }
    static func liveURL(in folder: URL) -> URL { folder.appendingPathComponent(liveName) }

    static func encode(_ document: PeopleDocument) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? encoder.encode(document)
    }

    static func decode(_ data: Data) -> PeopleDocument? { try? JSONDecoder().decode(PeopleDocument.self, from: data) }

    @discardableResult
    static func save(_ document: PeopleDocument, in folder: URL) -> Bool {
        guard let data = encode(document) else { return false }
        return (try? data.write(to: documentURL(in: folder), options: .atomic)) != nil
    }

    static func load(in folder: URL) -> PeopleDocument? {
        guard let data = try? Data(contentsOf: documentURL(in: folder)) else { return nil }
        return decode(data)
    }

    /// One event as one line, appended as it happens. False when it could not be written.
    @discardableResult
    static func appendLine(_ event: PeopleEvent, to url: URL) -> Bool {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard var line = try? encoder.encode(event) else { return false }
        line.append(0x0A)
        if !FileManager.default.fileExists(atPath: url.path) {
            guard FileManager.default.createFile(atPath: url.path, contents: nil) else { return false }
        }
        guard let handle = try? FileHandle(forWritingTo: url) else { return false }
        defer { try? handle.close() }
        do { try handle.seekToEnd(); try handle.write(contentsOf: line) } catch { return false }
        return true
    }

    static func readLines(at url: URL) -> [String] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(whereSeparator: \.isNewline).map(String.init)
    }

    /// R9.2: the document a take would have written, from its live lines.
    /// Lines that do not decode (a torn last line) are skipped; nil when no
    /// line decodes.
    static func rebuild(fromLiveLines lines: [String], totalMs: Int) -> PeopleDocument? {
        var timeline = PeopleTimeline()
        var any = false
        for line in lines {
            guard let data = line.data(using: .utf8), let event = try? JSONDecoder().decode(PeopleEvent.self, from: data) else { continue }
            timeline.apply(event)
            any = true
        }
        return any ? timeline.document(totalMs: totalMs) : nil
    }
}
