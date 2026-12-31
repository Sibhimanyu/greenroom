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
        d.joins = mergeClips.map { .init(id: $0.id, path: $0.url.path, trimStart: $0.trimStart, trimEnd: $0.trimEnd, duration: $0.duration) }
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
        d.baseVersion = draftBase
        return unshown.merged(into: d)
    }

    /// R153: the one line about what is not there, or nil.
    var unshownLine: String? {
        var problems: [ExportProblem] = []
        if let music = unshown.music { problems.append(.missingMusic(URL(fileURLWithPath: music.path).lastPathComponent)) }
        problems += missingVoiceFiles.map(ExportProblem.missingVoice)
        if let need = ExportRules.layerNeeds(takeCompose.arrangement).first,
           takeCompose.source == nil || !missingLayerFiles.isEmpty {
            problems.append(.missingLayer(file: missingLayerFiles.first, need: need))
        }
        return UnshownEdits.line(problems, unknown: unshown.marks.count + takeCompose.arrangement.edits.unknown.count)
    }

    // MARK: Opening: the saved edit comes back

    /// Puts a take's saved edit into the editor, exactly. `joined` are the draft's joins, already read (all of them: a missing
    /// one keeps the edit from being applied at all). What cannot be shown is held in `unshown` and written back.
    /// Nothing here is an undo step. The voice mix and the arrangement are restored by their own objects (`voices.apply`,
    /// `takeCompose.apply`), from the same document.
    func restoreEditDocument(_ d: TakeEditDocument, joined: [MergeClip]) {
        unshown = UnshownEdits.of(d, knownMarks: Set(d.annotations.map(\.kind).filter { EditedEffects.Annotation.Kind(rawValue: $0) != nil }),
                                  musicExists: d.music.map { FileManager.default.fileExists(atPath: $0.path) } ?? true,
                                  presentVoices: voices.entries.map(\.file))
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

    static let cannotWriteLine = "Your latest changes could not be saved. Check that the drive is connected and has room."

    /// Writes the edit if it changed since it was last written (older files it replaces go with it). The Timeline panel's
    /// removals on disk are kept as they are. Does nothing while a take is loading or closed. False when the write failed:
    /// the message stays until a write works, and nothing that would lose the edit goes on (R156).
    @discardableResult
    func saveEditDocument() -> Bool {
        guard documentReady, let take = sourceURL else { return true }
        let document = currentEditDocument()
        // A take that was trashed has nothing to write to (R161).
        let written = document == savedDocument || TakeGone.isGone(take)
            || TakeFolder.updateEdit(for: take, { $0.setEditing(from: document) })
        if written { savedDocument = document }
        // Set only on a change: every publish asks for another autosave.
        let failure = written ? nil : Self.cannotWriteLine
        if draftFailure != failure { draftFailure = failure }
        return written
    }

    /// A change in the editor is written about a second later (and at most once a second while something keeps changing, such as
    /// the playhead); closing, switching and Save write at once.
    func startAutosave() {
        guard autosave == nil else { return }
        autosave = objectWillChange
            .throttle(for: .seconds(1), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.saveEditDocument() } }
    }

    /// The open take's saved edit is removed (the Timeline panel's removals stay). False when it could not be.
    func discardDraft() -> Bool {
        guard documentReady, let take = sourceURL else { return true }
        guard TakeFolder.updateEdit(for: take, { $0.setEditing(from: TakeEditDocument()) }) else {
            draftFailure = Self.cannotWriteLine
            return false
        }
        documentReady = false
        return true
    }

    /// "Discard": the take goes back to how it was recorded.
    func discardEditsAndClose() {
        if discardDraft() { closeVideo(saving: false) }
    }

    /// "Discard Edits and Switch": the other take opens, and only then does this take's saved edit go.
    func discardEdits(thenSwitchTo url: URL) {
        switchTake(to: url, leaving: .discardDraft)
    }

    /// Which take a saved video was made from (its session's `editedFrom` link): the original to open instead.
    static func savedFrom(_ video: URL) -> URL? {
        SessionMetadata.load(in: video.deletingLastPathComponent()).editedFrom.map {
            let files = [$0.folder, $0.file]
            let among = SessionFolders.roots(rooms: RoomsSurface.isOn)
                .map { $0.appendingPathComponent(files[0], isDirectory: true).appendingPathComponent(files[1]) }
            return among.first { FileManager.default.fileExists(atPath: $0.path) }
                ?? SessionFolders.recordingsDirectory.appendingPathComponent(files[0], isDirectory: true)
                    .appendingPathComponent(files[1])
        }
    }
}
