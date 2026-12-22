//
//  TakeEditDocument.swift
//  Greenroom
//
//  The ONE re-openable edit of a take: `<take>.edit.json` (docs/specs/editor-layers.md "One document"; edit-audit P7, step 4).
//  Everything a person decides about a take lives here, as pure Codable values: trim, removed stretches, split marks, speed,
//  crop, joined takes, text and arrows, background music, the voice mix, the arrangement with its timed edits (camera moves,
//  hide the camera, screen blur and zoom, the camera look) and the comments taken out of the video. Edit mode reads and writes
//  nothing else; Save keeps a frozen copy of it as a version (`TakeVersionStore`), and Export renders a version from the ORIGINAL take.
//  Times of cuts, speed, splits, text and the trim are on the editor's timeline of the original; times inside the arrangement
//  are on the recording clock (`LayerEdit`). Foundation and CoreGraphics only; the tests compile this file as it is. The
//  disk is `TakeFolder`'s (it also reads the three older files into this one).
//
//  Spec: editor-layers "One document" E4; studio-recording R63.4, R64.3
//

import CoreGraphics
import Foundation

struct TakeEditDocument: Codable, Equatable {
    static let currentVersion = 1
    var version = TakeEditDocument.currentVersion

    // MARK: Cut and arrange the video (Edit mode's own state)

    /// The original's trim; the end nil is "to the last frame".
    var trimStart = 0.0
    var trimEnd: Double?
    var cuts: [Span] = []
    var splits: [Double] = []
    var speed: [SpeedSpan] = []
    /// Fractions of the picture, top-left origin.
    var crop: NormRect?
    var joins: [Join] = []
    var annotations: [Annotation] = []
    var music: Music?
    /// Click ripples, key chips and auto-zoom from the take's recorded input.
    var effects = Effects()
    /// The voice mix; nil: as recorded.
    var voices: VoiceMixSettings?

    // MARK: Layers

    /// The camera moves and the timed edits on the screen, and the camera look (`TakeArrangement`).
    var arrangement = TakeArrangement()

    // MARK: The Timeline panel

    /// The chat messages and reactions taken out of the video (R63.4).
    var removals = TimelineEdits()

    struct Span: Codable, Equatable { var id: UUID; var start: Double; var end: Double }
    struct SpeedSpan: Codable, Equatable { var id: UUID; var start: Double; var end: Double; var factor: Double }
    /// Another take joined after this one, with its own trim.
    /// `relativePath` is only set inside a saved version (`TakeVersionRules`): the file's place from the session folder, so the
    /// version still finds it when the folder is somewhere else. `path` stays as the fallback.
    struct Join: Codable, Equatable { var id: UUID; var path: String; var trimStart: Double; var trimEnd: Double; var relativePath: String? }
    struct Annotation: Codable, Equatable {
        var id: UUID
        /// `EditedEffects.Annotation.Kind` raw word.
        var kind: String
        var rect: NormRect
        var start: Double
        var end: Double
        var text: String
        /// `AnnotationColor` raw word.
        var color: String
    }
    struct Music: Codable, Equatable {
        var path: String
        /// As `Join.relativePath`.
        var relativePath: String?
        var volume: Double
        var start: Double
        var duration: Double
        var clipStart: Double
        var clipEnd: Double
        var loops: Bool
        var fades: Bool
    }
    struct Effects: Codable, Equatable {
        var clickRipples = false
        var keystrokes = false
        var autoZoom = false
        var isEmpty: Bool { !clickRipples && !keystrokes && !autoZoom }
    }

    /// Nothing decided: no file is kept for it.
    var isEmpty: Bool { editingIsEmpty && removals.isEmpty }

    /// Nothing decided in Edit mode (the Timeline panel's removals are not counted).
    var editingIsEmpty: Bool {
        trimStart <= 0 && trimEnd == nil && cuts.isEmpty && splits.isEmpty && speed.isEmpty && crop == nil && joins.isEmpty
            && annotations.isEmpty && music == nil && effects.isEmpty && voices == nil && arrangement.isEmpty
    }

    /// What Edit mode keeps (everything but the removals, which the Timeline panel owns and Edit mode only reads).
    mutating func setEditing(from other: TakeEditDocument) {
        let keep = removals
        self = other
        removals = keep
    }

    // MARK: Codable (every field but the version may be missing: a later version adds some)

    private enum Key: String, CodingKey {
        case version, trimStart, trimEnd, cuts, splits, speed, crop, joins, annotations, music, effects, voices, arrangement, removals
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        version = try c.decode(Int.self, forKey: .version)
        trimStart = try c.decodeIfPresent(Double.self, forKey: .trimStart) ?? 0
        trimEnd = try c.decodeIfPresent(Double.self, forKey: .trimEnd)
        cuts = try c.decodeIfPresent([Span].self, forKey: .cuts) ?? []
        splits = try c.decodeIfPresent([Double].self, forKey: .splits) ?? []
        speed = try c.decodeIfPresent([SpeedSpan].self, forKey: .speed) ?? []
        crop = try c.decodeIfPresent(NormRect.self, forKey: .crop)
        joins = try c.decodeIfPresent([Join].self, forKey: .joins) ?? []
        annotations = try c.decodeIfPresent([Annotation].self, forKey: .annotations) ?? []
        music = try c.decodeIfPresent(Music.self, forKey: .music)
        effects = try c.decodeIfPresent(Effects.self, forKey: .effects) ?? Effects()
        voices = try c.decodeIfPresent(VoiceMixSettings.self, forKey: .voices)
        arrangement = try c.decodeIfPresent(TakeArrangement.self, forKey: .arrangement) ?? TakeArrangement()
        removals = try c.decodeIfPresent(TimelineEdits.self, forKey: .removals) ?? TimelineEdits()
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(version, forKey: .version)
        if trimStart > 0 { try c.encode(trimStart, forKey: .trimStart) }
        try c.encodeIfPresent(trimEnd, forKey: .trimEnd)
        if !cuts.isEmpty { try c.encode(cuts, forKey: .cuts) }
        if !splits.isEmpty { try c.encode(splits, forKey: .splits) }
        if !speed.isEmpty { try c.encode(speed, forKey: .speed) }
        try c.encodeIfPresent(crop, forKey: .crop)
        if !joins.isEmpty { try c.encode(joins, forKey: .joins) }
        if !annotations.isEmpty { try c.encode(annotations, forKey: .annotations) }
        try c.encodeIfPresent(music, forKey: .music)
        if !effects.isEmpty { try c.encode(effects, forKey: .effects) }
        try c.encodeIfPresent(voices, forKey: .voices)
        if !arrangement.isEmpty { try c.encode(arrangement, forKey: .arrangement) }
        if !removals.isEmpty { try c.encode(removals, forKey: .removals) }
    }
}

/// `<take>.edit.json`: read and write the one document. `TakeFolder` is the caller; it also owns the migration from the older
/// files and their removal.
enum TakeEditStore {
    static func url(for take: URL) -> URL { TakeFiles.url(.edit, for: take) }
    static func exists(for take: URL) -> Bool { FileManager.default.fileExists(atPath: url(for: take).path) }

    /// Nil for a file that is not an edit document or comes from another version.
    static func decode(_ data: Data) -> TakeEditDocument? {
        guard let d = try? JSONDecoder().decode(TakeEditDocument.self, from: data), d.version == TakeEditDocument.currentVersion else { return nil }
        return d
    }

    static func encode(_ document: TakeEditDocument) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? encoder.encode(document)
    }

    /// Nil when there is no usable file (then the older files are read).
    static func load(for take: URL) -> TakeEditDocument? {
        (try? Data(contentsOf: url(for: take))).flatMap(decode)
    }

    /// An empty document is no file. True when the disk now says what the document says.
    @discardableResult
    static func save(_ document: TakeEditDocument, for take: URL) -> Bool {
        let target = url(for: take)
        if document.isEmpty {
            try? FileManager.default.removeItem(at: target)
            return true
        }
        guard let data = encode(document) else { return false }
        return (try? data.write(to: target, options: .atomic)) != nil
    }
}

// MARK: Which take an edit belongs to

/// "Edited - Edited - Edited" never happens: a saved edit is a video made from the ORIGINAL take and its document. Opening
/// that saved video in Edit mode opens the original (with its document), so a further Save renders from the original again
/// and nothing is ever re-encoded twice.
enum EditOrigin {
    /// The take an edit should be opened on: follows "this video was saved from that take" links (`editedFrom`) to the end,
    /// as long as the take they name is still there. `source` answers where a video was saved from (nil: not an edited save).
    /// A loop in the links, or more than `maxHops`, stops where it is.
    static func original(of take: URL, source: (URL) -> URL?, exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) },
                         maxHops: Int = 8) -> URL {
        var current = take
        var seen: Set<String> = [take.standardizedFileURL.path]
        for _ in 0..<maxHops {
            guard let next = source(current), exists(next), seen.insert(next.standardizedFileURL.path).inserted else { break }
            current = next
        }
        return current
    }
}
