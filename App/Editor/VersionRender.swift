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
    /// The recipe for `edit` over `take`, built by `ExportRecipeBuilder` from the files on disk. Throws the reason when the
    /// version cannot be drawn as saved (a joined take, the music, a voice or a needed editing file is gone; EX5), and
    /// `CancellationError` when the task is cancelled on the way.
    static func recipe(take: URL, edit d: TakeEditDocument) async throws -> ExportRecipe {
        try ExportRecipeBuilder.build(edit: d, files: try await files(take: take, edit: d))
    }

    /// What the edit resolves to on disk.
    static func files(take: URL, edit d: TakeEditDocument) async throws -> RecipeFiles {
        guard let main = await clip(take) else { throw ExportProblem.takeUnreadable(take.lastPathComponent) }
        try Task.checkCancellation()
        var files = RecipeFiles(take: main)
        for join in d.joins {
            let url = URL(fileURLWithPath: join.path)
            if FileManager.default.fileExists(atPath: url.path), let c = await clip(url) { files.joins[join.id] = c }
            try Task.checkCancellation()
        }
        files.musicExists = d.music.map { FileManager.default.fileExists(atPath: $0.path) } ?? true

        let voices = EditorVoices()
        await voices.open(take: take, saved: d.voices)
        files.voices = voices.recipeVoices(take: take, saved: d.voices)

        // "Edit from layers" is on whenever the take can be composed, as in the editor.
        let contents = TakeFolder.read(take)
        files.program = TakeEditRules.defaultsOn(contents.capabilities) ? contents.composeSource : nil
        files.missingLayers = missingLayers(take: take, program: files.program)
        try Task.checkCancellation()
        return files
    }

    /// Layer files the take's layers document names that are not on disk.
    static func missingLayers(take: URL, program: TakeComposeSource?) -> [String] {
        let folder = LayerStore.folder(for: take)
        let manifest = TakeLayerManifest(document: LayerStore.readFinal(in: folder),
                                         fileExists: { FileManager.default.fileExists(atPath: folder.appendingPathComponent($0).path) })
        let gone = (program?.files.filter { !$0.optional }.map(\.url) ?? []).filter { !FileManager.default.fileExists(atPath: $0.path) }
        return manifest.entries.filter { $0.status == .missing }.map(\.file) + gone.map(\.lastPathComponent)
    }

    /// A player item showing the version: the export's composition with the export's drawing. Throws the reason it cannot be
    /// shown (the same one Export gives).
    static func playerItem(take: URL, edit: TakeEditDocument) async throws -> AVPlayerItem {
        try await playerItem(recipe: try await recipe(take: take, edit: edit))
    }

    /// The same for a recipe that is already built (rooms changes its picture first).
    static func playerItem(recipe: ExportRecipe) async throws -> AVPlayerItem {
        let built = try await EditComposition.build(
            urls: recipe.segmentURLs, pieces: recipe.pieces, speed: recipe.speedRanges, voices: recipe.voiceURLs,
            voicesBesideRecordingSound: recipe.voicesBesideRecordingSound, program: recipe.program)
        guard let transform = EditComposition.videoComposition(for: built, crop: recipe.cropRectNormalized) else {
            throw ExportProblem.nothingLeft
        }
        let audio = try await VideoExporter.audioMix(recipe: recipe, built: built)
        let effects = (recipe.effects?.isEmpty ?? true) ? nil : recipe.effects
        let item = AVPlayerItem(asset: built.composition)
        item.audioTimePitchAlgorithm = .spectral
        item.audioMix = audio

        let overlays = FinishedVideo.overlays(forEditOf: recipe.segmentURLs, pieces: recipe.pieces, speed: recipe.speedRanges,
                                              removals: recipe.removals, joined: recipe.joinedRemovals)
        if let tracks = built.programTracks {
            item.videoComposition = FinishedVideo.composedEdit(
                for: built, composer: TakeComposer(source: tracks.source, arrangement: recipe.arrangement),
                crop: recipe.cropRectNormalized,
                post: effects.map { EffectsRenderer.postStep(effects: $0, size: transform.renderSize) },
                overlays: overlays)
        } else if let overlays, let first = built.infos.first {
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
    }

    // MARK: Pieces

    private static func clip(_ url: URL) async -> RecipeClip? {
        let asset = AVURLAsset(url: url)
        guard let time = try? await asset.load(.duration), time.seconds > 0,
              let track = try? await asset.loadTracks(withMediaType: .video).first,
              let (natural, transform) = try? await track.load(.naturalSize, .preferredTransform) else { return nil }
        let oriented = natural.applying(transform)
        return RecipeClip(url: url, duration: time.seconds, size: CGSize(width: abs(oriented.width), height: abs(oriented.height)),
                          events: RecordingEvents.load(for: url))
    }
}

extension EditorVoices {
    /// The open take's voices as a recipe takes them, with the files the mix needs that are gone.
    func recipeVoices(take: URL, saved: VoiceMixSettings?) -> RecipeVoices {
        let folder = VoiceStore.folder(for: take)
        let listed = (try? Data(contentsOf: VoiceStore.listURL(in: folder))).flatMap(VoiceStore.decode) ?? []
        let missing = ExportRules.missingVoices(listed: listed, saved: saved) {
            FileManager.default.fileExists(atPath: folder.appendingPathComponent($0.file).path)
        }
        return RecipeVoices(urls: activeURLs, volumes: activeVolumes, besideRecordingSound: besideRecordingSound,
                            recordingVolume: activeRecordingVolume, missing: missing)
    }
}
