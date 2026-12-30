//
//  CrashRecoveryRules.swift
//  Greenroom
//
//  The pure parts of crash-safe recording (docs/specs/crash-safe-recording.md): the marker a
//  running take leaves in its folder, which takes need recovery at the next launch, the layers'
//  layout and the voices list rebuilt from what a crash left, and the sentences. Foundation
//  only (plus the layer and voice value types); the tests compile this file as it is.
//  `CrashRecovery` is the thin runner that reads files and calls these.
//

import Foundation

// MARK: The marker (R2)

/// `take-in-progress.json`: written before any media, removed once the take is fully closed.
struct TakeMarker: Codable, Equatable {
    var file: String
    var startedAt: Date
    var pid: Int32
}

enum TakeMarkerStore {
    static let fileName = TakeFiles.markerName

    static func url(in folder: URL) -> URL { folder.appendingPathComponent(fileName) }

    @discardableResult
    static func write(_ marker: TakeMarker, in folder: URL) -> Bool {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        guard let data = try? e.encode(marker) else { return false }
        return (try? data.write(to: url(in: folder), options: .atomic)) != nil
    }

    static func read(in folder: URL) -> TakeMarker? {
        guard let data = try? Data(contentsOf: url(in: folder)) else { return nil }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return try? d.decode(TakeMarker.self, from: data)
    }

    static func remove(in folder: URL) { try? FileManager.default.removeItem(at: url(in: folder)) }
}

// MARK: Which takes need recovery (R5)

/// What the runner saw beside one take.
struct RecoveryFacts: Equatable {
    var hasMarker = false
    var markerOwnerRuns = false
    var chatLines = false
    var chatFinal = false
    var layersLive = false
    var layersFinal = false
    var voiceFiles = false
    var voicesList = false
    /// The overlays' layout timeline and the reactions log: live `.jsonl` and the final `.json` (R5, R8).
    var layoutLines = false
    var layoutFinal = false
    var reactionsLines = false
    var reactionsFinal = false
    /// The question log (stage-questions Q2).
    var questionsLines = false
    var questionsFinal = false
}

enum CrashRecoveryRules {
    static let recoveredNote = "Recovered after the app stopped unexpectedly"
    /// R4: how often a running take saves its clicks and keys.
    static let eventsFlushSeconds: Double = 5
    /// R10: the only files recovery ever removes, each after what it held is safe in its final file.
    static let removableAfterRecovery = [TakeMarkerStore.fileName, LayerStore.liveName, "chat.jsonl", "pending-clips.json"]

    /// A drive plugged in after launch: which recordings folders are on it, to be finished as at launch. None while
    /// something records, since a take of this app\u{2019}s own carries its number and reads as left behind.
    static func roots(_ roots: [URL], cameBackWith volume: URL, recording: Bool) -> [URL] {
        guard !recording else { return [] }
        let drive = volume.standardizedFileURL.pathComponents
        return roots.filter { $0.standardizedFileURL.pathComponents.starts(with: drive) }
    }

    /// R2: a marker whose process is running belongs to a take being recorded right now. A process that started after
    /// the take did only has the recorder's old number (`startedAt` is kept to the second, hence the second of room).
    static func isOwnedByLiveProcess(markerPID: Int32, selfPID: Int32, startedAt: Date, isRunning: (Int32) -> Bool,
                                     processStart: (Int32) -> Date?) -> Bool {
        guard markerPID != selfPID, isRunning(markerPID) else { return false }
        guard let began = processStart(markerPID) else { return true }
        return began <= startedAt.addingTimeInterval(1)
    }

    static func needsRecovery(_ f: RecoveryFacts) -> Bool {
        if f.hasMarker && f.markerOwnerRuns { return false }
        return f.hasMarker
            || (f.chatLines && !f.chatFinal)
            || (f.layersLive && !f.layersFinal)
            || (f.voiceFiles && !f.voicesList)
            || (f.layoutLines && !f.layoutFinal)
            || (f.reactionsLines && !f.reactionsFinal)
            || (f.questionsLines && !f.questionsFinal)
    }

    static func shouldFlushEvents(changed: Bool, secondsSinceLast: Double) -> Bool {
        changed && secondsSinceLast >= eventsFlushSeconds
    }

    static func logSentence(take: String, seconds: Double?) -> String {
        guard let seconds else {
            return "\(recoveredNote): \(take) (the video could not be read; it is left as it is)."
        }
        return "\(recoveredNote): \(take) (about \(Int(seconds.rounded())) s kept)."
    }
}

// MARK: The steps one take needs (R5 to R8)

enum TakeRecoveryStep: Equatable {
    /// Chat `.jsonl` to its final files.
    case finishChat
    /// The marks pressed while the take ran become the take's clips.
    case adoptPendingClips
    case rebuildLayers
    case rebuildVoices
    /// `.layout.jsonl` to `.layout.json` (the overlays' timeline).
    case finishLayout
    /// `.reactions.jsonl` to `.reactions.json`.
    case finishReactions
    /// `.questions.jsonl` to `.questions.json`.
    case finishQuestions
}

enum TakeRecoveryPlan {
    /// The steps a crashed take needs, from what sits beside it. Empty when nothing is to be done.
    static func steps(_ f: RecoveryFacts) -> [TakeRecoveryStep] {
        guard CrashRecoveryRules.needsRecovery(f) else { return [] }
        var out: [TakeRecoveryStep] = []
        if f.chatLines { out.append(.finishChat) }
        if f.hasMarker { out.append(.adoptPendingClips) }
        if f.layersLive, !f.layersFinal { out.append(.rebuildLayers) }
        if f.voiceFiles, !f.voicesList { out.append(.rebuildVoices) }
        if f.layoutLines, !f.layoutFinal { out.append(.finishLayout) }
        if f.reactionsLines, !f.reactionsFinal { out.append(.finishReactions) }
        if f.questionsLines, !f.questionsFinal { out.append(.finishQuestions) }
        return out
    }
}

// MARK: The layers' layout (R3, R6)

struct LayerFileFact: Equatable {
    var name: String
    /// Nil when the file could not be read.
    var seconds: Double?
    /// The picture's size, asked only for the meeting's files (R148), whose sizes differ from the canvas.
    var size: LayerSize? = nil
}

enum LayerRecovery {
    /// A crash loses at most a fragment or two; a layer shorter than the take by more than this stopped earlier.
    static let shortBySeconds = 5.0

    struct Parts: Equatable {
        var canvas: LayerSize?
        var frameRate: Int?
        var firstFramePTS: Double?
        var events: [LayerEvent]
    }

    /// Takes the header and first-frame lines out; the rest are the timeline's events.
    static func split(_ lines: [LayerEvent]) -> Parts {
        var parts = Parts(events: [])
        for line in lines {
            switch line.type {
            case "header":
                if case .number(let w)? = line.fields["canvasWidth"], case .number(let h)? = line.fields["canvasHeight"] {
                    parts.canvas = LayerSize(width: w, height: h)
                }
                if case .number(let r)? = line.fields["frameRate"] { parts.frameRate = Int(r) }
            case "first":
                if case .number(let t)? = line.fields["pts"] { parts.firstFramePTS = t }
            default:
                parts.events.append(line)
            }
        }
        return parts
    }

    /// R148: `person-<id>.mp4` -> id.
    static func personID(file: String) -> UInt32? {
        guard file.hasPrefix("person-"), file.hasSuffix(".mp4") else { return nil }
        return UInt32(file.dropFirst("person-".count).dropLast(".mp4".count))
    }

    /// R148: the people whose files are there, in the order their first `on` event came (then by id), named by the
    /// last `personName` event for them. A file with no readable picture is listed as failed and kept.
    private static func people(files: [LayerFileFact], events: [LayerEvent],
                               info: (LayerFileFact) -> LayerTrackInfo) -> [PersonLayerTrack] {
        var names: [UInt32: String] = [:], order: [UInt32: Int] = [:]
        for event in events {
            guard case .number(let n)? = event.fields["id"], let id = UInt32(exactly: n) else { continue }
            if event.type == MeetingLayerEvents.personName, case .string(let name)? = event.fields["name"] { names[id] = name }
            if event.type == MeetingLayerEvents.person, order[id] == nil { order[id] = order.count }
        }
        return files.compactMap { file in personID(file: file.name).map { (id: $0, file: file) } }
            .sorted { (order[$0.id] ?? .max, $0.id) < (order[$1.id] ?? .max, $1.id) }
            .map { PersonLayerTrack(id: $0.id, name: names[$0.id] ?? "", info: info($0.file)) }
    }

    /// The same document a normal end writes, from the live lines and what the files show.
    /// Nil when there is no canvas size to be had: the live file is then left as it is.
    static func document(take: String, lines: [LayerEvent], files: [LayerFileFact],
                         fallbackCanvas: LayerSize?, fallbackFrameRate: Int?, takeSeconds: Double? = nil) -> LayerDocument? {
        let parts = split(lines)
        guard let canvas = parts.canvas ?? fallbackCanvas else { return nil }
        var doc = LayerDocument(take: take, canvas: canvas, frameRate: parts.frameRate ?? fallbackFrameRate ?? 30,
                                firstFramePTS: parts.firstFramePTS ?? 0)
        // Time order, equal times keep their order, the snapshot stays first (as `LayerTimeline.insert`).
        let ordered = parts.events.enumerated().sorted {
            if $0.element.type == "snapshot" || $1.element.type == "snapshot" {
                if $0.element.type == $1.element.type { return $0.offset < $1.offset }
                return $0.element.type == "snapshot"
            }
            return $0.element.t != $1.element.t ? $0.element.t < $1.element.t : $0.offset < $1.offset
        }.map(\.element)
        doc.events = ordered

        func fact(_ name: String) -> LayerFileFact? { files.first { $0.name == name } }
        func info(_ f: LayerFileFact, codec: String, alpha: Bool?, mask: String?) -> LayerTrackInfo {
            let ok = (f.seconds ?? 0) > 0
            // A layer the app had stopped part way (low disk) reads fine but ends well before the take.
            let short = ok && takeSeconds.map { (f.seconds ?? 0) < $0 - shortBySeconds } ?? false
            return LayerTrackInfo(file: f.name, codec: codec, alpha: alpha, size: f.size ?? canvas,
                                  status: short ? "short" : (ok ? "ok" : "failed"),
                                  reason: ok ? nil : "the app stopped before this file could be read",
                                  maskFile: mask, seconds: f.seconds)
        }
        if let screen = fact(LayerStore.screenName) {
            doc.tracks.screen = info(screen, codec: LayerEncoderRules.screen.codec.rawValue, alpha: nil, mask: nil)
        }
        if let alpha = fact(LayerStore.cameraAlphaName) {
            doc.tracks.camera = info(alpha, codec: LayerEncoderRules.camera.codec.rawValue, alpha: true, mask: nil)
        } else if let plain = fact(LayerStore.cameraName) {
            doc.tracks.camera = info(plain, codec: LayerEncoderRules.cameraPlain.codec.rawValue, alpha: false,
                                     mask: LayerStore.maskName)
        }
        if let alpha = fact(LayerStore.camera2AlphaName) {
            doc.tracks.camera2 = info(alpha, codec: LayerEncoderRules.camera.codec.rawValue, alpha: true, mask: nil)
        } else if let plain = fact(LayerStore.camera2Name) {
            doc.tracks.camera2 = info(plain, codec: LayerEncoderRules.cameraPlain.codec.rawValue, alpha: false,
                                      mask: LayerStore.mask2Name)
        }
        let people = people(files: files, events: ordered) {
            var f = $0
            f.size = f.size ?? MeetingLayerEvents.personSize
            return info(f, codec: LayerEncoderRules.person(0).codec.rawValue, alpha: nil, mask: nil)
        }
        if !people.isEmpty { doc.tracks.people = people }
        if let share = fact(MeetingLayerEvents.shareFile) {
            doc.tracks.share = info(share, codec: LayerEncoderRules.share.codec.rawValue, alpha: nil, mask: nil)
        }
        return doc
    }
}

// MARK: The voices list (R7)

struct VoiceFileFact: Equatable {
    var file: String
    /// Nil when the file could not be read.
    var seconds: Double?
}

enum VoiceRecovery {
    /// A listed voice per readable file. An entry already in `voices.json` wins, then what the take's live list
    /// said about the file (its name and `beside`); entries whose file is gone or unreadable are dropped. The owner
    /// first, then by name. A take from before the live list is named from its files.
    static func entries(files: [VoiceFileFact], existing: [VoiceEntry], live: [VoiceEntry] = []) -> [VoiceEntry] {
        var out: [VoiceEntry] = []
        for f in files {
            guard let seconds = f.seconds, seconds > 0 else { continue }
            if let known = existing.first(where: { $0.file == f.file }) { out.append(known); continue }
            if var opened = live.first(where: { $0.file == f.file }) { opened.secondsHeard = seconds; out.append(opened); continue }
            let stem = (f.file as NSString).deletingPathExtension
            out.append(VoiceEntry(name: name(fromStem: stem), userID: 0, file: f.file, firstHeardMs: 0, secondsHeard: seconds))
        }
        // A room take's own file is not listed when nobody else's is (the file stays on disk).
        if !live.contains(where: { l in l.guest == true && out.contains { $0.file == l.file } }) {
            out.removeAll { entry in live.contains { $0.file == entry.file && $0.ifJoined == true } }
        }
        out = out.map { var e = $0; e.ifJoined = nil; e.guest = nil; return e }
        return out.sorted {
            let a = isOwner($0.file), b = isOwner($1.file)
            if a != b { return a }
            return stem($0.file).localizedCaseInsensitiveCompare(stem($1.file)) == .orderedAscending
        }
    }

    private static func stem(_ file: String) -> String { (file as NSString).deletingPathExtension }
    private static func isOwner(_ file: String) -> Bool { stem(file).hasSuffix(" (you)") }

    /// "Priya (2)" is Priya; "Sam (you)" is Sam.
    static func name(fromStem stem: String) -> String {
        if let shared = SharedSoundRules.title(fromStem: stem) { return shared }
        var s = stem
        if s.hasSuffix(" (you)") { s.removeLast(" (you)".count); return s }
        if s.hasSuffix(")"), let open = s.range(of: " (", options: .backwards),
           Int(s[open.upperBound..<s.index(before: s.endIndex)]) != nil {
            s.removeSubrange(open.lowerBound...)
        }
        return s
    }
}
