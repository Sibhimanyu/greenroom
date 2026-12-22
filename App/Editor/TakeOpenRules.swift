//
//  TakeOpenRules.swift
//  Greenroom
//
//  What keeps an edit safe while takes are opened, left and trashed (docs/specs/editor-redesign.md R151 to R160), as pure
//  decisions and one small type for the load ordering, so tests can drive them without a window.
//  Foundation and CoreGraphics only.
//
import Foundation

/// What happens to the open take's draft when another is opened.
enum TakeLeaving: Equatable {
    case keepDraft
    case discardDraft
    /// The take being opened gets this as its draft (a restored version, a joined video located or removed).
    case replaceDraft(TakeEditDocument)
}

/// One owner for the open take (R149): a load reads everything aside and applies it in one step on the main actor, and only the
/// newest load applies. `openSerial` moves whenever another take (or none) is in the editor, so a result that was started for
/// the take before can be dropped (R150).
@MainActor
final class LoadGate {
    enum Outcome: Equatable {
        case applied
        /// The apply step itself said no (the open take could not be saved).
        case refused
        /// A newer load, or a close, came after: nothing was done.
        case stale
        case failed(String)
    }

    private var newest = 0
    private(set) var openSerial = 0

    func run<T>(read: () async throws -> T, apply: (T) -> Bool) async -> Outcome {
        newest += 1
        let mine = newest
        do {
            let value = try await read()
            guard mine == newest else { return .stale }
            return apply(value) ? .applied : .refused
        } catch {
            return mine == newest ? .failed(error.localizedDescription) : .stale
        }
    }

    /// The editor was closed: a load still reading applies nothing.
    func cancel() { newest += 1 }

    func takeChanged() { openSerial += 1 }

    /// Whether what was started at `serial` still belongs to the take in the editor.
    func isSameTake(_ serial: Int) -> Bool { serial == openSerial }
}

/// What the draft holds that the editor cannot show (R151): a music file or voices that are gone, marks of a kind this version
/// does not know. It is written back unchanged. Joined videos are not here: see `JoinRemoval`.
struct UnshownEdits: Equatable {
    struct Mark: Equatable { var index: Int; var annotation: TakeEditDocument.Annotation }

    var marks: [Mark] = []
    var music: TakeEditDocument.Music?
    /// The settings of voices whose files are not there.
    var voices: VoiceMixSettings?
    /// No voice at all could be shown, so the switch is kept too.
    var keepsVoiceSwitch = false

    var isEmpty: Bool { marks.isEmpty && music == nil && voices == nil }

    static func of(_ d: TakeEditDocument, knownMarks: Set<String>, musicExists: Bool, presentVoices: [String]) -> UnshownEdits {
        var u = UnshownEdits()
        u.marks = d.annotations.enumerated().filter { !knownMarks.contains($0.element.kind) }
            .map { Mark(index: $0.offset, annotation: $0.element) }
        if !musicExists { u.music = d.music }
        if let saved = d.voices {
            let present = Set(presentVoices)
            var kept = VoiceMixSettings()
            kept.useSeparate = saved.useSeparate
            kept.lanes = saved.lanes.filter { !present.contains($0.key) }
            if let main = saved.mainFile, !present.contains(main) { kept.mainFile = main }
            u.keepsVoiceSwitch = present.isEmpty
            if !kept.lanes.isEmpty || kept.mainFile != nil || (present.isEmpty && !kept.useSeparate) { u.voices = kept }
        }
        return u
    }

    /// What the editor holds, with what it cannot show put back. A new choice of the person's wins over a kept one.
    func merged(into shown: TakeEditDocument) -> TakeEditDocument {
        var d = shown
        for mark in marks { d.annotations.insert(mark.annotation, at: min(mark.index, d.annotations.count)) }
        if d.music == nil { d.music = music }
        if let kept = voices {
            var mix = d.voices ?? VoiceMixSettings()
            for (file, lane) in kept.lanes where mix.lanes[file] == nil { mix.lanes[file] = lane }
            if mix.mainFile == nil { mix.mainFile = kept.mainFile }
            if keepsVoiceSwitch { mix.useSeparate = kept.useSeparate }
            d.voices = mix == VoiceMixSettings() ? nil : mix
        }
        return d
    }

    /// The one line in the editor, or nil. `missingVoices` are names; `missingLayers` the folder's name when the take's
    /// screen and camera edits cannot be drawn.
    static func line(music: String?, missingVoices: [String], missingLayers: String?, unknown: Int) -> String? {
        var names: [String] = []
        if let music { names.append(music) }
        names += missingVoices.map { "the voice of \($0)" }
        if let missingLayers { names.append("\(missingLayers) (screen and camera edits)") }
        var parts: [String] = []
        if !names.isEmpty { parts.append("Not found: \(names.joined(separator: ", ")).") }
        if unknown > 0 { parts.append(unknown == 1 ? "1 edit needs a newer Greenroom." : "\(unknown) edits need a newer Greenroom.") }
        return parts.isEmpty ? nil : parts.joined(separator: " ") + " Your edit keeps them."
    }
}

/// A joined video that is gone (R152). Cuts, speed, splits, marks and music after it are kept in the joined timeline's time, so
/// the editor does not apply the edit until the person locates the file or takes it out.
enum JoinRemoval {
    /// The length of a join on the timeline, as far as it is known without its file.
    static func length(_ join: TakeEditDocument.Join) -> Double { join.duration ?? join.trimEnd }

    /// The located file must hold everything the edit uses.
    static func fits(_ join: TakeEditDocument.Join, duration: Double) -> Bool { duration >= join.trimEnd - 0.05 }

    static let tooShort = "That file is shorter than the part this edit uses. Pick another."

    /// Takes join `index` out and moves what is after it back. Cuts, speed, splits and marks are on the timeline (every file
    /// whole, end to end); music starts on the edited one (trims and cuts taken out). Anything wholly inside the join goes;
    /// what reaches into it is shortened. `durations` has each join's whole length, in order.
    static func removing(_ index: Int, from d: TakeEditDocument, originalDuration: Double, durations: [Double]) -> TakeEditDocument {
        guard d.joins.indices.contains(index), durations.count == d.joins.count else { return d }
        let from = originalDuration + durations.prefix(index).reduce(0, +)
        let length = durations[index]
        let to = from + length

        func moved(_ t: Double) -> Double { t <= from ? t : t >= to ? t - length : from }
        /// Nil when nothing of the span is left.
        func span(_ start: Double, _ end: Double) -> (Double, Double)? {
            if start >= from - 0.001, end <= to + 0.001 { return nil }
            let a = moved(start), b = moved(end)
            return b - a > 0.001 ? (a, b) : nil
        }

        var out = d
        out.joins.remove(at: index)
        out.cuts = d.cuts.compactMap { c in span(c.start, c.end).map { .init(id: c.id, start: $0.0, end: $0.1) } }
        out.speed = d.speed.compactMap { s in span(s.start, s.end).map { .init(id: s.id, start: $0.0, end: $0.1, factor: s.factor) } }
        out.annotations = d.annotations.compactMap { a in
            span(a.start, a.end).map { var moved = a; moved.start = $0.0; moved.end = $0.1; return moved }
        }
        out.splits = d.splits.compactMap { ($0 > from + 0.001 && $0 < to - 0.001) ? nil : moved($0) }

        if var music = d.music {
            var segments = [EditSegment(id: UUID(), url: URL(fileURLWithPath: "/"), fileDuration: originalDuration,
                                        srcStart: d.trimStart, srcEnd: max(d.trimStart, d.trimEnd ?? originalDuration))]
            segments += d.joins.enumerated().map { i, join in
                EditSegment(id: join.id, url: URL(fileURLWithPath: join.path), fileDuration: durations[i],
                            srcStart: join.trimStart, srcEnd: max(join.trimStart, min(join.trimEnd, durations[i])))
            }
            let timeline = EditSequence(segments: segments)
                .timeline(cuts: d.cuts.map { (start: $0.start, end: $0.end) }, speed: [])
            let first = timeline.editedTime(forTimeline: from), last = timeline.editedTime(forTimeline: to)
            let kept = last - first
            let playing = max(0, music.clipEnd - music.clipStart)
            if music.start >= last - 0.001 {
                music.start -= kept
                out.music = music
            } else if music.start >= first - 0.001 {
                if !music.loops, music.start + playing <= last + 0.001 { out.music = nil }
                else { music.start = first; out.music = music }
            }
        }
        return out
    }

    static let title = "A joined video is missing"
    static func message(name: String) -> String {
        "\(name) is part of this edit and cannot be opened. Your saved edit is not changed until you choose."
    }
}

/// A take that was trashed or moved while open (R159): the editor closes and writes nothing. A drive that is not there is not
/// that: the folder above the session folder is gone too, and the edit stays open.
enum TakeGone {
    static func isGone(_ take: URL, exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> Bool {
        !exists(take.path) && exists(take.deletingLastPathComponent().deletingLastPathComponent().path)
    }
}
