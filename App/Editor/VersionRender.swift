//
//  VersionRender.swift
//  Greenroom
//
//  A saved version, drawn without the editor: the take's edit document (`TakeEditDocument`) becomes the same `ExportRecipe` the
//  editor builds from its own state, so Watch plays a version live and Export renders it to a file through the one pipeline
//  (`VideoExporter`). Watch never re-encodes: the player item is the export's composition (cuts, speed and joins baked in) with
//  the export's own drawing (layers, chat and reactions, effects, marks, music) on top.
//
//  Spec: editor-redesign R141, R145
//
import AVFoundation
import CoreImage
import Foundation

@MainActor
enum VersionRender {
    /// The recipe for `edit` over `take`. Joined takes whose file is gone, and music whose file is gone, are left out (as the
    /// editor does on opening). Nil when the take cannot be read.
    static func recipe(take: URL, edit d: TakeEditDocument) async -> ExportRecipe? {
        guard let main = await clip(take) else { return nil }
        var clips = [main]
        var joins: [TakeEditDocument.Join] = []
        for join in d.joins {
            let url = URL(fileURLWithPath: join.path)
            guard FileManager.default.fileExists(atPath: url.path), let c = await clip(url) else { continue }
            clips.append(c)
            joins.append(join)
        }

        var segments = [EditSegment(id: UUID(), url: take, fileDuration: main.duration,
                                    srcStart: min(max(0, d.trimStart), main.duration),
                                    srcEnd: min(max(d.trimEnd ?? main.duration, d.trimStart), main.duration))]
        for (join, c) in zip(joins, clips.dropFirst()) {
            let start = min(max(0, join.trimStart), c.duration)
            segments.append(EditSegment(id: join.id, url: c.url, fileDuration: c.duration, srcStart: start,
                                        srcEnd: min(max(join.trimEnd, start), c.duration)))
        }
        let sequence = EditSequence(segments: segments)
        let timeline = sequence.timeline(
            cuts: d.cuts.map { (start: $0.start, end: $0.end) },
            speed: d.speed.map { EditSpeedSpan(start: $0.start, end: $0.end, factor: $0.factor) })
        guard !timeline.isEmpty else { return nil }

        let voices = EditorVoices()
        await voices.open(take: take, saved: d.voices)

        // "Edit from layers" is on whenever the take can be composed, as in the editor.
        let contents = TakeFolder.read(take)
        var program = TakeEditRules.defaultsOn(contents.capabilities) ? contents.composeSource : nil
        program?.removed = d.removals

        let crop = d.crop.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
        var recipe = ExportRecipe(
            segmentURLs: segments.map(\.url),
            pieces: timeline.pieces,
            cropRectNormalized: crop,
            overlayAudio: d.music.flatMap { m in
                FileManager.default.fileExists(atPath: m.path)
                    ? ExportRecipe.OverlayAudio(url: URL(fileURLWithPath: m.path), volume: Float(m.volume),
                                                start: timeline.finalTime(fromEdited: m.start), clipStart: m.clipStart,
                                                clipEnd: m.clipEnd, loops: m.loops, fades: m.fades)
                    : nil
            },
            speedRanges: timeline.speedRanges,
            voiceURLs: voices.activeURLs,
            voicesBesideRecordingSound: voices.besideRecordingSound,
            voiceVolumes: voices.activeVolumes, recordingVolume: voices.activeRecordingVolume,
            effects: effects(document: d, clips: clips, sequence: sequence, timeline: timeline, crop: crop),
            program: program,
            arrangement: d.arrangement)
        recipe.arrangement = d.arrangement
        return recipe
    }

    /// A player item showing the version: the export's composition with the export's drawing. Nil when it cannot be built.
    static func playerItem(take: URL, edit: TakeEditDocument) async -> AVPlayerItem? {
        guard let recipe = await recipe(take: take, edit: edit) else { return nil }
        do {
            let built = try await EditComposition.build(
                urls: recipe.segmentURLs, pieces: recipe.pieces, speed: recipe.speedRanges, voices: recipe.voiceURLs,
                voicesBesideRecordingSound: recipe.voicesBesideRecordingSound, program: recipe.program)
            guard let transform = EditComposition.videoComposition(for: built, crop: recipe.cropRectNormalized) else { return nil }
            let audio = try await VideoExporter.audioMix(recipe: recipe, built: built)
            let effects = (recipe.effects?.isEmpty ?? true) ? nil : recipe.effects
            let item = AVPlayerItem(asset: built.composition)
            item.audioTimePitchAlgorithm = .spectral
            item.audioMix = audio

            if let tracks = built.programTracks {
                item.videoComposition = FinishedVideo.composedEdit(
                    for: built, composer: TakeComposer(source: tracks.source, arrangement: recipe.arrangement),
                    crop: recipe.cropRectNormalized,
                    post: effects.map { EffectsRenderer.postStep(effects: $0, size: transform.renderSize) })
            } else if let overlays = FinishedVideo.overlays(forEditOf: recipe.segmentURLs, pieces: recipe.pieces, speed: recipe.speedRanges),
                      let first = built.infos.first {
                let geometry = EditComposition.geometry(canvas: first.size, crop: recipe.cropRectNormalized)
                item.videoComposition = FinishedVideo.editComposition(
                    for: built.composition, geometry: geometry, infos: built.infos, placements: built.placements, overlays: overlays,
                    post: effects.map { EffectsRenderer.postStep(effects: $0, size: geometry.renderSize) })
            } else if let effects, recipe.needsTransformComposition, let first = built.infos.first {
                let geometry = EditComposition.geometry(canvas: first.size, crop: recipe.cropRectNormalized)
                item.videoComposition = EffectsRenderer.previewComposition(
                    for: built.composition, effects: effects, geometry: geometry, infos: built.infos,
                    placements: built.placements, timeMap: { $0 })
            } else if let effects {
                item.videoComposition = EffectsRenderer.handlerComposition(for: built.composition, effects: effects, size: transform.renderSize)
            } else if recipe.needsTransformComposition {
                item.videoComposition = transform
            }
            return item
        } catch {
            return nil
        }
    }

    // MARK: Pieces

    private struct Clip {
        var url: URL
        var duration: Double
        var size: CGSize
        var events: RecordingEvents?
    }

    private static func clip(_ url: URL) async -> Clip? {
        let asset = AVURLAsset(url: url)
        guard let time = try? await asset.load(.duration), time.seconds > 0,
              let track = try? await asset.loadTracks(withMediaType: .video).first,
              let (natural, transform) = try? await track.load(.naturalSize, .preferredTransform) else { return nil }
        let oriented = natural.applying(transform)
        return Clip(url: url, duration: time.seconds, size: CGSize(width: abs(oriented.width), height: abs(oriented.height)),
                    events: RecordingEvents.load(for: url))
    }

    /// The effects pass of the version: the editor's `builtEffects` for a document (clicks, keys, auto-zoom, marks), on the
    /// final timeline.
    private static func effects(document d: TakeEditDocument, clips: [Clip], sequence: EditSequence, timeline: EditTimeline,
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
        if d.effects.autoZoom { effects.zoomKeyframes = EditorViewModel.zoomKeyframes(fromFinalClicks: ripplePoints) }
        effects.annotations = d.annotations.compactMap { a in
            guard let kind = EditedEffects.Annotation.Kind(rawValue: a.kind),
                  let span = timeline.finalSpan(timelineStart: a.start, timelineEnd: a.end) else { return nil }
            return EditedEffects.Annotation(kind: kind, rect: CGRect(x: a.rect.x, y: a.rect.y, width: a.rect.width, height: a.rect.height),
                                            start: span.start, end: span.end, text: a.text, color: AnnotationColor(rawValue: a.color) ?? .yellow)
        }
        return effects.isEmpty ? nil : effects
    }
}
