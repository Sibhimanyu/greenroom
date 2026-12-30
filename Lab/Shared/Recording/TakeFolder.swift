//
//  TakeFolder.swift
//  Greenroom
//
//  The one owner of a take's files: the thin runner that touches the disk. Names are `TakeFiles`, decisions are
//  `TakeCapabilities`, the formats stay with their stores (chat, reactions, layout timeline, layers, voices). What a person
//  edits is ONE document, `TakeEditDocument` (`<take>.edit.json`): a caller asks for a take as a plain `TakeContents`, reads and
//  saves that document (older edit files are read into it and removed when it is next saved), or removes what a take owns; it never builds a path of its own. Crash recovery names its files here too
//  (`CrashRecovery` walks them with `TakeRecoveryPlan`). Foundation only; tested against a temp folder.
//
//  Spec: studio-recording R64
//

import Foundation

enum TakeFolder {
    // MARK: Reading

    /// Everything a take keeps, read once. Old takes read exactly as before: a missing file is an empty value, a take with
    /// no layout timeline has its overlays burned in, a take with no layers document has no layers.
    static func read(_ take: URL, fileManager fm: FileManager = .default) -> TakeContents {
        let folder = LayerStore.folder(for: take)
        let document = LayerStore.readFinal(in: folder)
        let manifest = TakeLayerManifest(document: document,
                                         fileExists: { fm.fileExists(atPath: folder.appendingPathComponent($0).path) })
        let layout = ProgramLayoutStore.load(for: take)
        // A take from before the layout timeline (one camera, chat burned in) is read through the adapter into the same model.
        let (capabilities, adapted) = LegacyLayerAdapter.capabilities(manifest: manifest, document: document, layout: layout)
        let edit = readEdit(of: take, fileManager: fm)
        let removals = edit.removals
        var contents = TakeContents(capabilities: capabilities)
        contents.edit = edit
        contents.chat = ChatLogStore.load(for: take)
        contents.voices = VoiceStore.load(for: take, fileManager: fm)
        contents.reactions = ReactionLogStore.load(for: take)
        contents.questions = QuestionLogStore.load(for: take)
        contents.layout = layout
        contents.layersDocument = document
        if let plan = capabilities.availability.plan, let timeline = layout ?? adapted, let document {
            contents.composeSource = TakeComposeSource(take: take, plan: plan, timeline: timeline, document: document, removed: removals)
            contents.arrangement = edit.arrangement
        }
        return contents
    }

    /// The overlays' timeline alone (exports), nil for a take whose chat and reactions are in the picture.
    static func layout(of take: URL) -> ProgramLayoutTimeline? { ProgramLayoutStore.load(for: take) }

    static func removals(of take: URL) -> TimelineEdits { readEdit(of: take).removals }

    /// True when the person moved something in Edit mode (the take is watched composed from its layers).
    static func hasArrangement(_ take: URL) -> Bool { !readEdit(of: take).arrangement.isEmpty }

    /// Whether the take saved layers, for the Timeline lanes.
    static func hasLayers(_ take: URL, fileManager fm: FileManager = .default) -> Bool {
        fm.fileExists(atPath: LayerStore.folder(for: take).appendingPathComponent(LayerStore.documentName).path)
    }

    // MARK: The edit document (the only thing a person's edits are read from and written to)

    /// The take's edit: `<take>.edit.json` when it has one; otherwise the older files (the arrangement `.arrange.json`, the
    /// Timeline removals `.timeline-edits.json`, the voice mix `editor-mix.json`) read into the same value. Reading never writes
    /// and never removes: the older files stay as they are until the next `saveEdit`.
    static func readEdit(of take: URL, fileManager fm: FileManager = .default) -> TakeEditDocument {
        if let document = TakeEditStore.load(for: take) { return document }
        var document = TakeEditDocument()
        document.arrangement = TakeArrangementStore.load(for: take)
        document.removals = TimelineEditsStore.load(for: take)
        let voices = VoiceStore.folder(for: take)
        if fm.fileExists(atPath: VoiceMixStore.url(in: voices).path) {
            let mix = VoiceMixStore.load(in: voices)
            document.voices = mix == VoiceMixSettings() ? nil : mix
        }
        return document
    }

    /// Writes the document (an empty one is no file), then removes the older files it replaces. False when the write failed
    /// (the older files are then kept).
    @discardableResult
    static func saveEdit(_ document: TakeEditDocument, for take: URL, fileManager fm: FileManager = .default) -> Bool {
        guard TakeEditStore.save(document, for: take) else { return false }
        for url in olderEditFiles(of: take) { try? fm.removeItem(at: url) }
        return true
    }

    /// Reads the take's edit, changes it, saves it: for the callers that change one part (the Timeline panel's removals).
    @discardableResult
    static func updateEdit(for take: URL, _ change: (inout TakeEditDocument) -> Void) -> Bool {
        var document = readEdit(of: take)
        change(&document)
        return saveEdit(document, for: take)
    }

    /// The files `readEdit` still understands but nothing writes any more.
    static func olderEditFiles(of take: URL) -> [URL] {
        [TakeFiles.url(.arrangement, for: take), TakeFiles.url(.removals, for: take),
         VoiceMixStore.url(in: VoiceStore.folder(for: take))]
    }

    @discardableResult
    static func saveArrangement(_ arrangement: TakeArrangement, for take: URL) -> Bool {
        updateEdit(for: take) { $0.arrangement = arrangement }
    }

    static func saveRemovals(_ removals: TimelineEdits, for take: URL) {
        updateEdit(for: take) { $0.removals = removals }
    }

    // MARK: Removing

    /// What the take owns on disk right now, apart from its MP4 (for Trash).
    static func existingOwnedFiles(of take: URL, fileManager fm: FileManager = .default) -> [URL] {
        TakeFiles.owned(by: take).filter { fm.fileExists(atPath: $0.path) }
    }

    /// Bytes the take's editing files (its layers folder) use on disk; 0 when it has none.
    static func layersSize(of take: URL, fileManager fm: FileManager = .default) -> Int64 {
        let folder = LayerStore.folder(for: take)
        guard let walker = fm.enumerator(at: folder, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .fileSizeKey, .isRegularFileKey]) else { return 0 }
        var total: Int64 = 0
        for case let url as URL in walker {
            guard let v = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey, .isRegularFileKey]),
                  v.isRegularFile == true else { continue }
            total += Int64(v.totalFileAllocatedSize ?? v.fileSize ?? 0)
        }
        return total
    }

    /// "Remove the editing files" (R64.7): the layers go, and with them the camera moves made on them (`.arrange.json`, which
    /// means nothing without layers). The MP4, voices, chat, reactions, layout timeline and removed comments stay. Returns the
    /// bytes freed. A take with no layers is left as it is.
    @discardableResult
    static func removeLayers(of take: URL, fileManager fm: FileManager = .default) -> Int64 {
        let freed = layersSize(of: take, fileManager: fm)
        try? fm.removeItem(at: LayerStore.folder(for: take))
        if !readEdit(of: take, fileManager: fm).arrangement.isEmpty {
            updateEdit(for: take) { $0.arrangement = TakeArrangement() }
        }
        return freed
    }

    /// A take that never got a picture: what it wrote while recording goes (its MP4 is the recorder's to remove).
    static func removeRecordingLeftovers(of take: URL, fileManager fm: FileManager = .default) {
        for u in TakeFiles.recordingLeftovers(of: take) { try? fm.removeItem(at: u) }
    }
}
