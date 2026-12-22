//
//  EditorTakes.swift
//  Greenroom
//
//  Takes and clips inside the editor (docs/specs/editor-redesign.md P6, R77 to R90): what the session holds
//  (read from its folder, named and ordered as the Watch page's one list), joining takes from "Add a take...",
//  moving and taking out joins, the Clips row across every take, Save as its own video, Mark as a clip, and
//  switching to another take. The deciding is in TakeJoinRules.swift; every change to the edit goes through
//  the undo history (pushUndo once), except a new mark, which is a note on the take as the hotkey's marks are.
//
import AppKit
import AVFoundation
import Foundation

/// Save as its own video, for one marked clip.
enum ClipSaveState: Equatable {
    case saving
    case saved(URL)
    case failed(String)
}

// MARK: - What the session holds, from disk

enum EditorTakesLoader {
    static let playable = ["mov", "mp4", "mkv", "m4v"]

    /// The takes and clips in the session folder around `take`, in the Watch list's order (takes in time order,
    /// each take's clips under it) and with its names (session.json `names`). A loose file is a list of one.
    static func session(around take: URL) -> [JoinSource] {
        let folder = take.deletingLastPathComponent()
        let fm = FileManager.default
        guard folder.standardizedFileURL != SessionFolders.recordingsDirectory.standardizedFileURL,
              let files = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey],
                                                      options: [.skipsHiddenFiles])
        else { return [single(take, kind: .take)] }
        // Built from the take's own folder URL, so a file compares equal to the URL the editor opened (the listing
        // can come back through /private or another spelling of the same path).
        let videos = files.filter { playable.contains($0.pathExtension.lowercased()) }
            .map { folder.appendingPathComponent($0.lastPathComponent) }
        let names = SessionMetadata.load(in: folder).names ?? [:]
        let takes = videos.filter { !SessionClipExporter.isClip($0) }.sorted { date(of: $0) < date(of: $1) }
        let owners = takes.map { take in
            (take: take.lastPathComponent, clipFiles: SessionClipStore.load(for: take).map(SessionClipExporter.clipFileName))
        }
        let items = takes.map { take in
            TakeClipItem(id: take, kind: .take, date: date(of: take), length: nil, stamp: clockTime(date(of: take)),
                         customName: names[take.lastPathComponent], clipOf: nil, editedFrom: nil)
        } + videos.filter(SessionClipExporter.isClip).map { clip in
            TakeClipItem(id: clip, kind: .clip, date: date(of: clip), length: nil,
                         stamp: TakesAndClips.clipStamp(fromFileName: clip.lastPathComponent),
                         customName: names[clip.lastPathComponent],
                         clipOf: TakesAndClips.owner(ofClipFile: clip.lastPathComponent, takes: owners), editedFrom: nil)
        }
        return TakesAndClips.rows(items).map { row in
            var source = JoinSource(url: row.id, name: row.name, stamp: row.item.kind == .take ? row.item.stamp : "",
                                    length: nil, kind: row.item.kind == .take ? .take : .clip, depth: row.depth,
                                    date: row.item.date)
            fillFacts(&source)
            return source
        }
    }

    /// Other recordings that can be joined (any session with a recording), newest first.
    static func others() -> [JoinSource] {
        ScreenroomLibrary.presentations().compactMap { presentation in
            guard let url = presentation.recording else { return nil }
            var source = JoinSource(url: url, name: presentation.presenter, stamp: clockTime(presentation.presentedAt),
                                    length: nil, kind: .other, date: presentation.presentedAt)
            fillFacts(&source)
            return source
        }
    }

    /// A file on its own (picked with Browse, or not in any list): named by its file name.
    static func single(_ url: URL, kind: JoinSource.Kind = .other) -> JoinSource {
        var source = JoinSource(url: url, name: url.deletingPathExtension().lastPathComponent,
                                stamp: clockTime(date(of: url)), length: nil, kind: kind, date: date(of: url))
        fillFacts(&source)
        return source
    }

    /// Whether it saved layers and how many voices (what its stretch of the lanes shows).
    static func fillFacts(_ source: inout JoinSource) {
        source.hasLayers = TakeFolder.hasLayers(source.url)
        source.voiceCount = VoiceStore.load(for: source.url).count
    }

    static func date(of url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
    }

    static func clockTime(_ date: Date) -> String {
        date == .distantPast ? "" : date.formatted(date: .omitted, time: .shortened)
    }
}

// MARK: - The editor's side

extension EditorViewModel {

    /// Reads the session around the open take, other recordings and every piece's marks.
    func refreshTakes() {
        guard let sourceURL else { return }
        sessionSources = EditorTakesLoader.session(around: sourceURL)
        otherSources = EditorTakesLoader.others()
        marksByURL = [:]
        questionEventsByURL = [:]
        loadMissingMarks()
        loadSections()
    }

    /// Marks for any piece not read yet (a take just joined).
    func loadMissingMarks() {
        let urls = ([sourceURL].compactMap { $0 }) + mergeClips.map(\.url)
        for url in urls where marksByURL[url] == nil {
            marksByURL[url] = SessionClipStore.load(for: url).sorted { $0.startMs < $1.startMs }
        }
        for url in urls where questionEventsByURL[url] == nil { questionEventsByURL[url] = QuestionLogStore.load(for: url) }
        Task { await TimeMapExport.prime(urls) }   // where each take's first picture sits, for the map a saved version keeps
    }

    /// What is known about a file: from this session's list, else other recordings, else the disk.
    func joinSource(for url: URL) -> JoinSource {
        sessionSources.first { $0.url == url } ?? otherSources.first { $0.url == url } ?? EditorTakesLoader.single(url)
    }

    // MARK: the take switcher (R77, R78)

    var sessionTakes: [JoinSource] { sessionSources.filter { $0.kind == .take } }

    var takeSwitchRows: [TakeSwitch.Row] {
        TakeSwitch.rows(sessionSources.map { source in
            var known = source
            known.length = source.url == sourceURL ? duration : SessionThumbnails.shared.duration(for: source.url)
            return known
        }, editing: sourceURL)
    }

    /// The toolbar's line while editing: "Take 1 of 2 · 48:50", "Take 1 and Take 2 · 55:02".
    var takeLine: String? {
        guard let sourceURL else { return nil }
        let me = joinSource(for: sourceURL)
        let takes = sessionTakes
        let index = takes.firstIndex { $0.url == sourceURL }
        let isDefault = me.name.hasPrefix("Take ") && Int(me.name.dropFirst(5)) != nil
        return TakeSwitch.line(editingName: me.name, isDefaultName: isDefault, index: index, count: takes.count,
                               joined: mergeClips.map { joinSource(for: $0.url).name }, length: timelineDuration)
    }

    /// A take picked in the switcher: open it, or ask first when edits would be lost (as Back does).
    func requestTakeSwitch(to url: URL) {
        switch TakeSwitch.decide(target: url, editing: sourceURL, hasUnsavedEdits: hasUnsavedEdits) {
        case .stay: break
        case .switchNow: switchTake(to: url)
        case .ask: pendingTakeSwitch = url
        }
    }

    /// Opens another take for editing (after the question, when there was one).
    func switchTake(to url: URL, leaving: TakeLeaving = .keepDraft) {
        pendingTakeSwitch = nil
        if let onSwitchTake {
            onSwitchTake(url, leaving)
        } else {
            Task { await load(url: url, leaving: leaving) }
        }
    }

    // MARK: Add a take (R79, R80)

    var joinPlan: JoinList.Plan {
        JoinList.plan(session: sessionSources, others: otherSources, editing: sourceURL, joined: mergeClips.map(\.url))
    }

    /// Joins these after the current pieces, in this order: one undo step (addMergeClips pushes it).
    func addTakes(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        addMergeClips(urls: urls)
    }

    // MARK: joins: chips, order, taking out (R81, R82)

    var joinChips: [JoinChips.Chip] {
        JoinChips.chips(mergeClips.enumerated().map { index, clip in
            let source = joinSource(for: clip.url)
            return JoinChips.Piece(name: source.name, stamp: source.stamp, offset: mergeOffset(upTo: index))
        })
    }

    func moveJoin(index: Int, earlier: Bool) {
        guard let moved = JoinChips.moved(mergeClips, index: index, earlier: earlier) else { return }
        pushUndo()
        mergeClips = moved
    }

    /// A drag in the inspector's "In this edit" list (row 0 is the edited take and never moves).
    func dragJoin(fromRow: Int, toRow: Int) {
        guard let moved = JoinChips.dragged(mergeClips, fromRow: fromRow, toRow: toRow) else { return }
        pushUndo()
        mergeClips = moved
    }

    /// "Take out of this edit": the file stays where it is.
    func takeOutJoin(index: Int) {
        guard mergeClips.indices.contains(index) else { return }
        let id = mergeClips[index].id
        removeMergeClip(id: id)
        if selectedMergeID == id { selectedMergeID = nil }
    }

    /// "10:34 AM \u{00B7} 6:12 \u{00B7} after Take 1" for the joined take's page.
    func joinedTakeLine(index: Int) -> String {
        guard mergeClips.indices.contains(index) else { return "" }
        let clip = mergeClips[index]
        let before = index == 0 ? sourceURL : mergeClips[index - 1].url
        return JoinChips.pageLine(stamp: joinSource(for: clip.url).stamp, length: clip.trimmedDuration,
                                  after: before.map { joinSource(for: $0).name } ?? "")
    }

    func selectJoin(index: Int) {
        guard mergeClips.indices.contains(index) else { return }
        selectMerge(id: mergeClips[index].id)
    }

    // MARK: per-take lanes (R83, R84)

    var joinStretches: [JoinStretches.Stretch] {
        JoinStretches.stretches(mainDuration: duration, joins: mergeClips.enumerated().map { index, clip in
            JoinStretches.Joined(offset: mergeOffset(upTo: index), duration: clip.duration,
                                 hasLayers: joinSource(for: clip.url).hasLayers)
        })
    }

    // MARK: the Clips row (R85 to R87)

    private var clipPieces: [ClipRow.Piece] {
        [ClipRow.Piece(offset: 0, duration: duration)]
            + mergeClips.enumerated().map { ClipRow.Piece(offset: mergeOffset(upTo: $0.offset), duration: $0.element.duration) }
    }

    private var pieceURLs: [URL] { ([sourceURL].compactMap { $0 }) + mergeClips.map(\.url) }

    /// Every piece's marks at their place on the timeline, named by their clip file's typed name.
    var placedMarks: [ClipRow.Placed] {
        let urls = pieceURLs
        let marks = urls.enumerated().flatMap { piece, url in
            (marksByURL[url] ?? []).map { clip in
                ClipRow.Mark(id: clip.id, piece: piece, start: clip.startSeconds, end: clip.endSeconds,
                             label: ClipRow.label(customName: markName(clip, take: url),
                                                  length: clip.endSeconds - clip.startSeconds))
            }
        }
        return ClipRow.placed(marks, pieces: clipPieces)
    }

    /// The Questions lane (stage-questions Q3.1): every piece's question log read on its own, at its place on the timeline.
    /// Cuts and speed do not move it: like the Clips row it rides the timeline's clock and the removed bands run through it.
    var placedQuestions: QuestionLane.Placed {
        let urls = pieceURLs
        let pieces = clipPieces.enumerated().map { index, piece in
            QuestionLane.Piece(offset: piece.offset, duration: piece.duration,
                               track: QuestionTrack.read(urls.indices.contains(index) ? (questionEventsByURL[urls[index]] ?? []) : [],
                                                         takeEnd: piece.duration))
        }
        return QuestionLane.placed(pieces)
    }

    /// A click on a question's bar or tick: its stretch is picked, like a clip.
    func selectQuestion(start: Double, end: Double) {
        selection = start...max(end, start + 0.1)
        clearObjectSelections()
    }

    /// The name given to the clip file a mark exports to, if any.
    private func markName(_ clip: SessionClip, take: URL) -> String? {
        let file = SessionClipExporter.exportURL(for: clip, from: take)
        return sessionSources.first { $0.url == file && $0.kind == .clip && !$0.name.hasPrefix("Clip ") }?.name
    }

    /// A click on a marked clip: its stretch is picked and its page shows.
    func selectMarkedClip(id: UUID) {
        guard let placed = placedMarks.first(where: { $0.id == id }) else { return }
        selection = placed.start...placed.end
        clearObjectSelections()
        selectedMarkID = id
    }

    /// The selected marked clip: the mark, its take and where it sits.
    var selectedMarked: (clip: SessionClip, take: URL, placed: ClipRow.Placed)? {
        guard let id = selectedMarkID, let placed = placedMarks.first(where: { $0.id == id }) else { return nil }
        let urls = pieceURLs
        guard urls.indices.contains(placed.piece),
              let clip = marksByURL[urls[placed.piece]]?.first(where: { $0.id == id }) else { return nil }
        return (clip, urls[placed.piece], placed)
    }

    /// Save as its own video: the existing lossless exporter, next to the take. Shows it in Finder when it is there.
    func saveMarkedClip() {
        guard let marked = selectedMarked else { return }
        let id = marked.clip.id
        if case .saved(let url) = clipSaves[id] {
            NSWorkspace.shared.activateFileViewerSelecting([url]); return
        }
        if SessionClipExporter.isExported(marked.clip, from: marked.take) {
            let url = SessionClipExporter.exportURL(for: marked.clip, from: marked.take)
            clipSaves[id] = .saved(url)
            NSWorkspace.shared.activateFileViewerSelecting([url]); return
        }
        clipSaves[id] = .saving
        Task {
            do {
                try await SessionClipExporter.export(marked.clip, from: marked.take)
                clipSaves[id] = .saved(SessionClipExporter.exportURL(for: marked.clip, from: marked.take))
                refreshTakes()
            } catch {
                clipSaves[id] = .failed(error.localizedDescription)
            }
        }
    }

    /// Whether the picked stretch can be marked as a clip, and on which take.
    var markCheck: ClipRow.MarkCheck? {
        guard let pick = selection else { return nil }
        let isTake = [true] + mergeClips.map { joinSource(for: $0.url).kind != .clip }
        return ClipRow.markCheck(pick: pick, pieces: clipPieces, isTake: isTake)
    }

    /// Mark as a clip: a new mark in the take's `<take>.clips.json`, as the hotkey makes. Not part of undo.
    @discardableResult
    func markSelectionAsClip() -> Bool {
        guard case .ok(let piece, let startMs, let endMs)? = markCheck else { return false }
        let urls = pieceURLs
        guard urls.indices.contains(piece) else { return false }
        let take = urls[piece]
        let length = piece == 0 ? duration : mergeClips[piece - 1].duration
        let mark = SessionClip(startMs: startMs, endMs: endMs,
                               markedAt: ClipRow.markedAt(takeEnded: EditorTakesLoader.date(of: take), takeLength: length,
                                                          markEnd: Double(endMs) / 1000))
        var marks = SessionClipStore.load(for: take)
        marks.append(mark)
        guard SessionClipStore.save(marks, for: take) else { return false }
        marksByURL[take] = marks.sorted { $0.startMs < $1.startMs }
        selectMarkedClip(id: mark.id)
        return true
    }
}
