//
//  EditorEditDocument.swift
//  Greenroom
//
//  The editor's side of the take's ONE edit document (`TakeEditDocument`, `<take>.edit.json`; docs/specs/editor-layers.md
//  "One document"): what Edit mode keeps in memory (trim, cuts, splits, speed, crop, joined takes, text and arrows, music, the
//  voice mix, effects, the arrangement) becomes the document and back. Opening a take puts its saved edit back exactly
//  (`restoreEditDocument`); every change is written a moment later, and when the video closes, switches or is saved
//  (`saveEditDocument`). Save keeps a frozen copy as a version (`TakeVersionStore`); Export renders a version from the ORIGINAL take. The Timeline
//  panel's removals are the same document, but not the editor's to change: they are read from disk each time.
//
import AVFoundation
import Combine
import CoreGraphics
import Foundation

extension EditorViewModel {
    // MARK: The document of what is open now

    /// Everything Edit mode holds, as the document (without the Timeline removals).
    func currentEditDocument() -> TakeEditDocument {
        var d = TakeEditDocument()
        d.trimStart = trimStart > 0.05 ? trimStart : 0
        d.trimEnd = trimEnd < duration - 0.05 ? trimEnd : nil
        d.cuts = cuts.map { .init(id: $0.id, start: $0.start, end: $0.end) }
        d.splits = splits
        d.speed = speedSegments.map { .init(id: $0.id, start: $0.start, end: $0.end, factor: $0.factor) }
        d.crop = cropRect.map { NormRect(x: Double($0.minX), y: Double($0.minY), width: Double($0.width), height: Double($0.height)) }
        d.joins = mergeClips.map { .init(id: $0.id, path: $0.url.path, trimStart: $0.trimStart, trimEnd: $0.trimEnd) }
        d.annotations = annotations.map {
            .init(id: $0.id, kind: $0.kind.rawValue,
                  rect: NormRect(x: Double($0.rect.minX), y: Double($0.rect.minY), width: Double($0.rect.width), height: Double($0.rect.height)),
                  start: $0.start, end: $0.end, text: $0.text, color: $0.color.rawValue)
        }
        if let url = overlayAudioURL {
            d.music = .init(path: url.path, volume: overlayAudioVolume, start: overlayAudioStart, duration: overlayAudioDuration,
                            clipStart: overlayAudioClipStart, clipEnd: overlayAudioClipEnd, loops: overlayAudioLoops, fades: overlayAudioFades)
        }
        d.effects = .init(clickRipples: showClickRipples, keystrokes: showKeystrokes, autoZoom: autoZoom)
        d.voices = voices.settings == VoiceMixSettings() ? nil : voices.settings
        d.arrangement = takeCompose.arrangement
        return d
    }

    // MARK: Opening: the saved edit comes back

    /// Puts a take's saved edit into the editor, exactly. Joined takes that are gone, and music whose file is gone, are left out.
    /// Nothing here is an undo step. The voice mix and the arrangement are restored by their own objects (`voices.open`,
    /// `takeCompose.open`), from the same document.
    func restoreEditDocument(_ d: TakeEditDocument) async {
        var joined: [MergeClip] = []
        for join in d.joins {
            let url = URL(fileURLWithPath: join.path)
            guard FileManager.default.fileExists(atPath: url.path), var clip = await makeMergeClip(url: url, id: join.id) else { continue }
            clip.trimStart = min(max(0, join.trimStart), clip.duration)
            clip.trimEnd = min(max(join.trimEnd, clip.trimStart), clip.duration)
            joined.append(clip)
        }
        withoutUndo {
            trimStart = min(max(0, d.trimStart), duration)
            trimEnd = min(max(d.trimEnd ?? duration, trimStart), duration)
            cuts = d.cuts.map { CutRegion(id: $0.id, start: $0.start, end: $0.end) }
            splits = d.splits
            speedSegments = d.speed.map { SpeedSegment(id: $0.id, start: $0.start, end: $0.end, factor: $0.factor) }
            cropRect = d.crop.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
            mergeClips = joined
            annotations = d.annotations.compactMap { a in
                guard let kind = EditedEffects.Annotation.Kind(rawValue: a.kind) else { return nil }
                return EditorAnnotation(id: a.id, kind: kind, rect: CGRect(x: a.rect.x, y: a.rect.y, width: a.rect.width, height: a.rect.height),
                                        start: a.start, end: a.end, text: a.text, color: AnnotationColor(rawValue: a.color) ?? .yellow)
            }
            if let m = d.music, FileManager.default.fileExists(atPath: m.path) {
                music = EditorMusic(url: URL(fileURLWithPath: m.path), volume: m.volume, start: m.start, duration: m.duration,
                                    clipStart: m.clipStart, clipEnd: m.clipEnd, loops: m.loops, fades: m.fades)
            } else {
                music = EditorMusic()
            }
            showClickRipples = d.effects.clickRipples
            showKeystrokes = d.effects.keystrokes
            autoZoom = d.effects.autoZoom
        }
        clearUndoHistory()
        savedDocument = currentEditDocument()
        documentReady = true
        startAutosave()
    }

    // MARK: Saving the edit

    /// Writes the edit if it changed since it was last written (older files it replaces go with it). The Timeline panel's
    /// removals on disk are kept as they are. Does nothing while a take is loading or closed.
    func saveEditDocument() {
        guard documentReady, let take = sourceURL else { return }
        let document = currentEditDocument()
        guard document != savedDocument else { return }
        if TakeFolder.updateEdit(for: take, { $0.setEditing(from: document) }) { savedDocument = document }
    }

    /// A change in the editor is written about a second later (and at most once a second while something keeps changing, such as
    /// the playhead); closing, switching and Save write at once.
    func startAutosave() {
        guard autosave == nil else { return }
        autosave = objectWillChange
            .throttle(for: .seconds(1), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.saveEditDocument() } }
    }

    /// "Discard": the take goes back to how it was recorded. Its saved edit is deleted (the Timeline panel's removals stay).
    func discardEditsAndClose() {
        if let take = sourceURL {
            documentReady = false
            TakeFolder.updateEdit(for: take) { $0.setEditing(from: TakeEditDocument()) }
        }
        closeVideo()
    }

    /// "Discard Edits and Switch": this take's saved edit goes, then the other take opens.
    func discardEdits(thenSwitchTo url: URL) {
        if let take = sourceURL {
            documentReady = false
            TakeFolder.updateEdit(for: take) { $0.setEditing(from: TakeEditDocument()) }
        }
        switchTake(to: url)
    }

    /// Which take a saved video was made from (its session's `editedFrom` link): the original to open instead.
    static func savedFrom(_ video: URL) -> URL? {
        SessionMetadata.load(in: video.deletingLastPathComponent()).editedFrom.map {
            SessionFolders.recordingsDirectory.appendingPathComponent($0.folder, isDirectory: true).appendingPathComponent($0.file)
        }
    }
}
