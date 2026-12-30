//
//  ExportRecipeBuilder.swift
//  Greenroom
//
//  The ONE place an edit becomes what is rendered: the edit document and the files it resolves to go in, an `ExportRecipe` comes
//  out, or the reason it cannot. The editor (its own state as a document) and a saved version (`VersionRender`) both call it, so
//  they cannot drift apart. It reads nothing from disk.
//
//  Spec: editor-redesign "Export safety" EX5, EX6, EX7
//
import CoreGraphics
import Foundation

/// A video file the recipe reads, with what was read from it.
struct RecipeClip {
    var url: URL
    var duration: Double
    var size: CGSize
    var events: RecordingEvents?
}

/// The take's separate voices as the mix has them now.
struct RecipeVoices {
    var urls: [URL] = []
    var volumes: [Float] = []
    var besideRecordingSound = false
    var recordingVolume: Float = 1
    /// Voice files the edit needs that are not on disk (`ExportRules.missingVoices`).
    var missing: [String] = []
}

struct RecipeFiles {
    var take: RecipeClip
    /// The joined takes that could be read, by the join's id.
    var joins: [UUID: RecipeClip] = [:]
    var voices = RecipeVoices()
    var musicExists = true
    /// The take composed from its layers, when it can be.
    var program: TakeComposeSource?
    /// False only for the editor's "Edit from layers" switch turned off (a draft-only look at the recording's own picture).
    var layersOn = true
    /// Layer files the take says it saved that are not on disk.
    var missingLayers: [String] = []
}

enum ExportRecipeBuilder {
    static let blurReach = 0.02
    /// The colour word of a blur that must leave nothing to be read (only ever in a document made in memory).
    static let strongBlur = "hidden"

    static func build(edit d: TakeEditDocument, files: RecipeFiles) throws -> ExportRecipe {
        let main = files.take
        var clips = [main]
        var segments = [EditSegment(id: UUID(), url: main.url, fileDuration: main.duration,
                                    srcStart: min(max(0, d.trimStart), main.duration),
                                    srcEnd: min(max(d.trimEnd ?? main.duration, d.trimStart), main.duration))]
        for join in d.joins {
            guard let clip = files.joins[join.id] else {
                throw ExportProblem.missingJoin(URL(fileURLWithPath: join.path).lastPathComponent)
            }
            let start = min(max(0, join.trimStart), clip.duration)
            segments.append(EditSegment(id: join.id, url: clip.url, fileDuration: clip.duration, srcStart: start,
                                        srcEnd: min(max(join.trimEnd, start), clip.duration)))
            clips.append(clip)
        }
        if let music = d.music, !files.musicExists {
            throw ExportProblem.missingMusic(URL(fileURLWithPath: music.path).lastPathComponent)
        }
        if let voice = files.voices.missing.first { throw ExportProblem.missingVoice(voice) }

        var program = files.layersOn ? files.program : nil
        if files.layersOn, let need = ExportRules.layerNeeds(d.arrangement).first {
            if !files.missingLayers.isEmpty || program == nil {
                throw ExportProblem.missingLayer(file: files.missingLayers.first, need: need)
            }
        } else if files.layersOn, !files.missingLayers.isEmpty {
            program = nil   // nothing was decided about the layers: the recording's own picture is the same video
        }
        // EX7: what was taken out of the video is what THIS edit says, not what the take's draft says today.
        program?.removed = d.removals

        let sequence = EditSequence(segments: segments)
        let timeline = sequence.timeline(
            cuts: d.cuts.map { (start: $0.start, end: $0.end) },
            speed: d.speed.map { EditSpeedSpan(start: $0.start, end: $0.end, factor: $0.factor) })
        guard !timeline.isEmpty else { throw ExportProblem.nothingLeft }

        let crop = d.crop.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
        var recipe = ExportRecipe(
            segmentURLs: segments.map(\.url),
            pieces: timeline.pieces,
            cropRectNormalized: crop,
            overlayAudio: d.music.map { m in
                // Placed where its picture is in the exported (sped-up) video.
                ExportRecipe.OverlayAudio(url: URL(fileURLWithPath: m.path), volume: Float(m.volume),
                                          start: timeline.finalTime(fromEdited: m.start), clipStart: m.clipStart,
                                          clipEnd: m.clipEnd, loops: m.loops, fades: m.fades)
            },
            speedRanges: timeline.speedRanges,
            voiceURLs: files.voices.urls,
            voicesBesideRecordingSound: files.voices.besideRecordingSound,
            voiceVolumes: files.voices.volumes, recordingVolume: files.voices.recordingVolume,
            effects: effects(edit: d, clips: clips, sequence: sequence, timeline: timeline, crop: crop),
            program: program,
            arrangement: d.arrangement)
        recipe.removals = d.removals
        return recipe
    }

    /// The effects pass: clicks, keys, auto-zoom and marks, on the final timeline.
    private static func effects(edit d: TakeEditDocument, clips: [RecipeClip], sequence: EditSequence, timeline: EditTimeline,
                                crop: CGRect?) -> EditedEffects? {
        var effects = EditedEffects()
        let geometry = EditComposition.geometry(canvas: clips[0].size, crop: crop)
        var ripplePoints: [(t: Double, x: Double, y: Double)] = []
        var keyChips: [EditedEffects.KeyChip] = []
        for (index, clip) in clips.enumerated() {
            guard let events = clip.events else { continue }
            let offset = sequence.timelineOffset(of: index)
            func place(_ x: Double, _ y: Double) -> (x: Double, y: Double) {
                guard geometry.isValid, clip.size.width > 0, clip.size.height > 0 else { return (x, y) }
                return EditSequence.renderPoint(x: x, y: y, source: clip.size, canvas: geometry.canvas, cropOrigin: geometry.cropOrigin,
                                                renderSize: geometry.renderSize)
            }
            if d.effects.clickRipples || d.effects.autoZoom {
                for click in events.clicks {
                    guard let t = timeline.finalTime(forTimeline: offset + click.t) else { continue }
                    let spot = place(click.x, click.y)
                    ripplePoints.append((t, spot.x, spot.y))
                }
            }
            if d.effects.keystrokes {
                for key in events.keys {
                    guard let t = timeline.finalTime(forTimeline: offset + key.t) else { continue }
                    keyChips.append(EditedEffects.KeyChip(t: t, text: key.text))
                }
            }
        }
        ripplePoints.sort { $0.t < $1.t }
        if d.effects.clickRipples { effects.ripples = ripplePoints.map { EditedEffects.Ripple(t: $0.t, x: $0.x, y: $0.y) } }
        if d.effects.keystrokes { effects.keyChips = keyChips.sorted { $0.t < $1.t } }
        if d.effects.autoZoom { effects.zoomKeyframes = zoomKeyframes(fromFinalClicks: ripplePoints) }
        effects.annotations = d.annotations.compactMap { a in
            // A blur hides something, so it fails safe: a sliver of it left by a cut is still covered, and it reaches a
            // little past both ends, or a rounding in the frame times lets one frame through.
            let hides = a.kind == "blur"
            guard let kind = EditedEffects.Annotation.Kind(rawValue: a.kind),
                  let span = timeline.finalSpan(timelineStart: a.start, timelineEnd: a.end,
                                                minimum: hides ? 0.001 : 0.1) else { return nil }
            let reach = hides ? blurReach : 0
            return EditedEffects.Annotation(kind: kind, rect: CGRect(x: a.rect.x, y: a.rect.y, width: a.rect.width, height: a.rect.height),
                                            start: max(0, span.start - reach), end: span.end + reach, text: a.text,
                                            color: AnnotationColor(rawValue: a.color) ?? .yellow,
                                            strong: a.color == strongBlur)
        }
        return effects.isEmpty ? nil : effects
    }

    /// Clusters clicks (gaps > 3s split), zooms to 1.8× around their running
    /// center, follows, then eases back out. The preview calls it too.
    static func zoomKeyframes(
        fromFinalClicks clicks: [(t: Double, x: Double, y: Double)]) -> [EditedEffects.ZoomKeyframe] {
        guard !clicks.isEmpty else { return [] }
        let zoom = 1.8
        var frames: [EditedEffects.ZoomKeyframe] = []

        var cluster: [(t: Double, x: Double, y: Double)] = []
        func flush() {
            guard let first = cluster.first, let last = cluster.last else { return }
            var center = CGPoint(x: first.x, y: first.y)
            frames.append(.init(t: first.t - 0.8, center: center, scale: 1))
            frames.append(.init(t: first.t - 0.05, center: center, scale: zoom))
            for click in cluster.dropFirst() {
                center = CGPoint(x: center.x * 0.55 + click.x * 0.45,
                                 y: center.y * 0.55 + click.y * 0.45)
                frames.append(.init(t: click.t, center: center, scale: zoom))
            }
            frames.append(.init(t: last.t + 0.9, center: center, scale: zoom))
            frames.append(.init(t: last.t + 1.8, center: center, scale: 1))
            cluster = []
        }
        for click in clicks {
            if let lastT = cluster.last?.t, click.t - lastT > 3.0 { flush() }
            cluster.append(click)
        }
        flush()

        // Overlapping ease-out/ease-in between close clusters: keep times
        // strictly increasing, dropping the frames that run backwards.
        var cleaned: [EditedEffects.ZoomKeyframe] = []
        for frame in frames.sorted(by: { $0.t < $1.t }) {
            if let previous = cleaned.last, frame.t <= previous.t + 0.01 { continue }
            cleaned.append(frame)
        }
        return cleaned
    }
}
