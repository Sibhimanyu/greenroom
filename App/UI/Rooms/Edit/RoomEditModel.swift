//
//  RoomEditModel.swift
//  Greenroom Rooms
//
//  The live side of the editor: one recording open, its changes saved as they are made, the edited picture
//  playing, and the words written on this Mac. The recording itself is only ever read.
//

import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

@MainActor final class RoomEditModel: ObservableObject {
    @Published var state = RoomEditState()
    let player = AVPlayer()

    let take: URL
    let name: String
    var done: () -> Void
    var sendPart: (URL, ClosedRange<Double>, String) -> Void
    /// The page has gone while this was still at work (`RoomEditModel+Away`).
    var left = false
    /// What is said with the page gone: a title and a line under it.
    var saidAway: (String, String?) -> Void = { _, _ in }
    /// The recordings being added now, by the task adding each.
    var addingFrom: [UUID: URL] = [:]

    var doc = RoomEditDocument()
    /// The edit's file as it was last read or written here; nil for no file. Anything else there is someone else's.
    private var onDisk: Data?
    private var old: TakeEditDocument?
    /// A change was saved in this visit and nothing has been told yet that the edit is done with.
    private var touched = false
    var closed = false
    /// Everything still running for this page, so that closing can end all of it.
    private var tasks: [UUID: Task<Void, Never>] = [:]
    /// The file panels and the question before starting again (the tests answer for them).
    var chooseFile: (_ types: [UTType], _ folder: URL?) -> URL? = RoomEditPanels.open
    var chooseSave: (_ name: String) -> URL? = RoomEditPanels.save
    var confirmStartAgain: () -> Bool = { false }
    /// A copy was saved, under this name. The page shows it; the tests listen.
    var saidSaved: (String) -> Void = { NotificationCenter.default.post(name: .roomEditCopySaved, object: $0) }
    /// Other recordings being added now.
    var adding: [UUID: Task<Void, Never>] = [:]

    /// What writes the words down. The tests answer for it.
    var listen: RoomEditWordsJob.Listen = { file, folder, settings, onStart in
        try await ScreenroomTranscriber.transcribe(recording: file, into: folder, settings: settings, onStart: onStart)
    }
    /// The tests say how, whatever this Mac can do.
    var listenWith: ScreenroomTranscriberSettings?
    /// For the tests: a recording whose kept layers hold these people and pictures.
    func assume(_ cast: RoomEditCast) { self.cast = cast }

    /// The tasks not ended yet.
    var working: Int { tasks.count }
    /// What the edit says now, as it is in memory.
    var document: RoomEditDocument { doc }

    @discardableResult func spawn(_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        let id = UUID()
        let task = Task { [weak self] in
            await work()
            self?.tasks[id] = nil
        }
        tasks[id] = task
        return task
    }
    private var readOnly = false
    var takeDuration = 0.0
    /// What is wrong with this recording or its edit for as long as the page is up.
    private var standing: String?
    var cast = RoomEditCast()
    var voices: [(who: String, name: String, sound: RoomEditSound)] = []
    private var questions: [RoomEditQuestion] = []
    /// Words and loudness of each file, in its own seconds. nil: the recording.
    private var words: [UUID?: [RoomEditWord]] = [:]
    private var sounds: [UUID?: RoomEditSound] = [:]
    private var verbatim = true
    var timeline = EditSequence(segments: []).timeline(cuts: [])
    private var playsFinal = false
    private var observer: Any?
    private var building: Task<Void, Never>?
    private var loading: Task<Void, Never>?
    private var writing: Task<Void, Never>?
    private var transcribing = false
    private var hearing: Task<Void, Never>?
    var exporting: Task<Void, Never>?

    init(take: URL, name: String, done: @escaping () -> Void,
         sendPart: @escaping (URL, ClosedRange<Double>, String) -> Void) {
        self.take = take
        self.name = name
        self.done = done
        self.sendPart = sendPart
        state.name = name
        state.canSendPart = true
        // Not there until the take has been read.
        state.canPicture = false
        (state.canTidy, state.canChange) = (false, false)
        state.wordsState = .writing
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.1, preferredTimescale: 600),
                                                  queue: .main) { [weak self] now in
            MainActor.assumeIsolated { self?.tick(now.seconds) }
        }
        loading = spawn { [weak self] in await self?.load() }
    }

    /// Nothing is told of an edit whose recording is going.
    func forgetEdit() { touched = false }

    func close() {
        guard !closed else { return }
        release()
        player.pause()
        if let observer { player.removeTimeObserver(observer) }
        observer = nil
        closed = true
        for task in tasks.values { task.cancel() }
        player.replaceCurrentItem(with: nil)
        announce()
    }

    /// The edit is left alone now: a link to the recording gets it. Once, however the page is left.
    func announce() {
        guard touched else { return }
        touched = false
        NotificationCenter.default.post(name: .roomEditChanged, object: take)
    }

    // MARK: Opening

    private func load() async {
        onDisk = stored()
        switch RoomEditStore.read(for: take) {
        case .readable(let found): doc = found
        case .unreadable:
            readOnly = true
            state.canSendPart = false
            standing = "This recording's edit was made by a newer Greenroom or is damaged. Update Greenroom and open it again."
        case .missing: break
        }
        old = RoomEditRender.old(for: take, rooms: doc)
        takeDuration = (try? await AVURLAsset(url: take).load(.duration))?.seconds ?? 0
        if Task.isCancelled { return }
        if takeDuration <= 0 {
            readOnly = true
            state.canSendPart = false
            standing = standing ?? "This recording can\u{2019}t be read. Check that it is still there."
        }
        standing = standing ?? RoomEditRender.unreadable(for: take)
        checkJoined()
        cast = RoomEditRender.cast(take: take)
        questions = RoomEditSources.questions(of: take).map { RoomEditQuestion(at: $0.at, name: $0.name, text: $0.text) }
        refresh()
        rebuild()
        await readSounds()
        if Task.isCancelled { return }
        let found = await RoomEditSources.voices(of: take, cast: cast)
        if Task.isCancelled { return }
        voices = found
        cast.hasVoices = voices.contains { cast.everyone.contains($0.who) }
        refresh()
        readWords()
    }

    /// Nothing is sent from an edit that can't be read, or with a joined recording that changed since (`RoomJoined`).
    private func checkJoined() {
        let held = RoomJoined.why(take)
        state.canSendPart = !readOnly && RoomEditRender.unreadable(for: take) == nil && held == nil
        state.problem = standing ?? held
    }

    private func joins() -> [(id: UUID, url: URL)] {
        (old?.joins.map { ($0.id, URL(fileURLWithPath: $0.path)) } ?? [])
            + doc.changes.filter { $0.kind == .join }.compactMap { c in c.path.map { (c.id, URL(fileURLWithPath: $0)) } }
    }

    /// The loudness of every file of the edit that has not been read yet.
    func readSounds() async {
        for (id, url) in [(UUID?.none, take)] + joins().map({ (UUID?.some($0.id), $0.url) }) where sounds[id] == nil {
            let sound = await RoomEditSources.sound(of: url)
            if Task.isCancelled { return }
            sounds[id] = sound
            refresh()
        }
    }

    var files: RoomEditFiles { RoomEditRender.files(takeDuration: takeDuration, old: old, changes: doc.changes) }

    // MARK: Words

    func readWords(asked: Bool = false) {
        // One run at a time: what is added meanwhile is written when it ends.
        guard !transcribing else { return }
        writing?.cancel()
        writing = spawn { [weak self] in
            guard let self, !Task.isCancelled else { return }
            var missing: [(UUID?, URL)] = []
            for (id, url) in [(UUID?.none, take)] + joins().map({ (UUID?.some($0.id), $0.url) }) where words[id] == nil {
                if let kept = RoomEditWordsFile.read(for: url) {
                    words[id] = kept.words
                    if !kept.verbatim { verbatim = false }
                } else {
                    missing.append((id, url))
                }
            }
            if missing.isEmpty { state.wordsState = .ready; refresh(); return }
            // Already being written, from before this page was opened: that one is waited for.
            var running = RoomEditWordsJob.on(take)
            if running == nil {
                let settings: ScreenroomTranscriberSettings
                switch listenWith.map(RoomEditEngine.ready) ?? RoomEditEngine.here() {
                case .ready(let found): settings = found
                case .ask(let found):
                    guard asked else { state.wordsState = .ask; refresh(); return }
                    settings = found
                case .none(let why): state.wordsState = .none(why); refresh(); return
                }
                running = RoomEditWordsJob.start(take: take, files: missing.map(\.1), settings: settings,
                                                 voices: voices, listen: listen)
            }
            guard let job = running else { return }
            state.wordsState = .writing
            refresh()
            transcribing = true
            guard let outcome = await job.finished(), !Task.isCancelled else { return }
            transcribing = false
            for (id, url) in missing {
                guard let written = outcome.words[url] else { continue }
                words[id] = written.words
                if !written.verbatim { verbatim = false }
            }
            if let why = outcome.failed {
                state.wordsState = .failed("The words could not be written. Try again. \(why)")
                refresh()
                return
            }
            if !outcome.stopped && joins().contains(where: { self.words[$0.id] == nil }) { return readWords(asked: asked) }
            state.wordsState = .ready
            refresh()
        }
    }

    // MARK: What is drawn

    func refresh() {
        let files = files
        let compiled = RoomEditRender.compile(takeDuration: takeDuration, old: old, changes: doc.changes, placed: doc.placed ?? [])
        timeline = RoomEditRender.timeline(of: compiled, take: take, takeDuration: takeDuration)

        state.duration = files.duration
        state.kept = timeline.finalDuration
        state.startsAt = timeline.firstKeptStart ?? 0
        state.endsAt = timeline.lastKeptEnd ?? files.duration
        state.shown = timeline.finalTimeClamped(forTimeline: state.playhead)
        func moves(_ end: RoomEditChange.Tidy) -> Bool {
            RoomEditDrawn.handleMoves(end, doc: doc, old: old, take: take, takeDuration: takeDuration, now: timeline)
        }
        state.canChange = !readOnly && takeDuration > 0
        (state.startMoves, state.endMoves) = (state.canChange && moves(.before), state.canChange && moves(.after))
        // The ends included: the handles stand on those.
        state.removed = RoomEditDrawn.removed(timeline, duration: files.duration)
        state.bars = RoomEditDrawn.bars(files: files, sounds: sounds)
        state.soundRead = RoomEditRender.soundsRead(sounds, joins: files.joins.map(\.id))
        let said = RoomEditDrawn.words(words, files: files)
        // Assigned only when it differs, so the words page can tell at once that nothing changed.
        if said != state.words { state.words = said }
        // A pick never reaches past what is there: a recording taken back takes the pick on it along.
        if takeDuration > 0, let pick = state.picked, pick.upperBound > files.duration {
            state.picked = pick.lowerBound < files.duration - 0.05 ? pick.lowerBound...files.duration : nil
        }
        refreshPickedWords()
        refreshOffers(files)
        state.questions = questions
        state.canUndo = state.canChange && doc.canUndo
        state.canRedo = state.canChange && doc.canRedo; refreshReactions()
        state.covered = RoomEditDrawn.covered(covers(files), changes: doc.changes, old: movedByOld, timeline: timeline)
        state.earlierShown = touched && RoomsEditorDoor.shared.linkShared(take)
        state.changes = RoomEditDrawn.rows(doc.changes, files: files, old: old, names: cast.name)
        state.canStartAgain = takeDuration > 0 && RoomEditRender.unreadable(for: take) != nil
        state.linkNote = state.changes.isEmpty ? nil : RoomsEditorDoor.shared.linkNote(take)
        refreshMarks(files)
        refreshCard(files)
    }

    private func refreshPickedWords() {
        state.pickedWords = state.picked.flatMap { pick in
            let inside = state.words.indices.filter { RoomRanges.covers(state.words[$0].start, state.words[$0].end, in: [pick]) }
            return inside.first.map { $0...inside[inside.count - 1] }
        }
    }

    /// A drag over the strip or the words changes the pick and nothing else.
    private func refreshPick() {
        refreshPickedWords()
        refreshCard(files)
    }

    private var movedByOld: Bool { RoomEditRender.movesPicture(old) }

    func picture(at t: Double) -> String {
        RoomEditHiding.picture(at: t, changes: doc.changes, old: movedByOld)
    }

    private func covers(_ files: RoomEditFiles) -> [(hidden: RoomEditHidden, stretches: [RoomEditStretch])] {
        RoomEditRender.covers(takeDuration: takeDuration, old: old, changes: doc.changes, placed: doc.placed ?? [])
    }

    private func refreshMarks(_ files: RoomEditFiles) {
        state.marks = RoomEditDrawn.marks(at: state.playhead, doc: doc, covers: covers(files), old: movedByOld, files: files)
        state.playheadOnMark = !state.marks.isEmpty
    }

    /// A box dragged on the picture. A hidden area moved over a changed picture is placed for that picture alone.
    private func moveMark(_ id: UUID, to rect: RoomEditRect) {
        let files = files
        let hidden = covers(files).first { $0.hidden.mark == id }?.hidden
        let now = picture(at: state.playhead)
        change { doc in
            doc.apply { doc in
                if let hidden, hidden.seen != now {
                    var placed = (doc.placed ?? []).filter { $0.mark != id || $0.seen != now }
                    placed.append(RoomEditPlaced(mark: id, seen: now, rect: rect))
                    doc.placed = placed
                } else if let i = doc.changes.firstIndex(where: { $0.id == id }) {
                    doc.changes[i].rect = rect
                }
            }
        }
    }

    private func goToCovered() {
        guard let covered = state.covered else { return }
        stopHearing()
        state.card = .words
        state.picked = nil
        player.pause()
        state.playing = false
        seek(covered.at + 0.05)
        refresh()
        state.chosenBox = .mark(covered.mark)
    }

    private func uncover() {
        guard let covered = state.covered else { return }
        change { doc in
            doc.apply {
                $0.placed = ($0.placed ?? []) + [RoomEditPlaced(mark: covered.mark, seen: covered.picture, rect: nil)]
            }
        }
    }

    private func refreshCard(_ files: RoomEditFiles) {
        state.people = []
        // A chosen box that is no longer on the picture would keep the arrow keys from doing anything.
        defer { if let chosen = state.chosenBox, !state.boxes.contains(chosen) { state.chosenBox = nil } }
        guard case .picture(var card) = state.card else { return }
        let current = pictureChange(at: state.picked?.lowerBound ?? state.playhead, files: files)
        state.card = .picture(RoomEditDrawn.pictureCard(card, picked: state.picked,
                                                        target: pictureTarget(whole: card.wholeRecording),
                                                        joined: !files.joins.isEmpty, cast: cast, current: current))
        if let current, RoomRanges.contains(state.playhead, in: RoomEditRules.ranges(of: current, files: files)) {
            state.people = current.boxes ?? []
        }
    }

    // MARK: Changes

    static let changedElsewhereLine = "This edit was changed from another Mac or window. It has been read again; make your change again."

    private func stored() -> Data? { try? Data(contentsOf: RoomEditStore.url(for: take)) }

    /// The file is not as it was left here (another Mac through a synced folder, another window): it is read again
    /// and said, and nothing is written over it.
    private func readAgain() -> Bool {
        let now = stored()
        guard now != onDisk else { return false }
        onDisk = now
        switch RoomEditStore.read(for: take) {
        case .readable(let found): doc = found
        case .missing: doc = RoomEditDocument()
        case .unreadable:
            readOnly = true
            standing = "This recording's edit was made by a newer Greenroom or is damaged. Update Greenroom and open it again."
        }
        old = RoomEditRender.old(for: take, rooms: doc)
        state.picked = nil
        state.chosenBox = nil
        state.card = .words
        checkJoined()
        if !readOnly { state.problem = Self.changedElsewhereLine }
        refresh()
        rebuild()
        // What it joined may be new here.
        spawn { [weak self] in
            guard self?.closed == false else { return }
            await self?.readSounds()
            if self?.closed == false { self?.readWords() }
        }
        return true
    }

    /// Every change is saved at once, then the picture is made again.
    func change(_ body: (inout RoomEditDocument) -> Void) {
        // Not before the recording is read: nothing can be placed on it, and the kept edit may not be in yet.
        guard !readOnly, takeDuration > 0 else { return }
        if readAgain() { return }
        let before = doc
        body(&doc)
        guard doc != before else { return }
        if let why = RoomEditDrawn.whyNot(doc, before: before, take: take, takeDuration: takeDuration) {
            doc = before
            state.problem = why
            refresh()
            return
        }
        if !RoomEditStore.commit(&doc, from: before, for: take) {
            // The screen shows what the file says.
            state.problem = "That change could not be saved, so it was not made. Check that the drive is connected and has room."
            refresh()
            return
        }
        onDisk = stored()
        checkJoined()
        touched = true
        NotificationCenter.default.post(name: .roomEditSaved, object: take)
        old = RoomEditRender.old(for: take, rooms: doc)
        refresh()
        lookAgain()
        rebuild()
        // A recording taken back and then brought back by Undo still needs its sound.
        if joins().contains(where: { sounds[$0.id] == nil }) {
            spawn { [weak self] in
                guard self?.closed == false else { return }
                await self?.readSounds()
            }
        }
    }

    /// The Tidy up card was made from the edit as it was: after a change it looks again, keeping what was unticked.
    private func lookAgain() {
        guard case .tidy(let tidy) = state.card else { return }
        let found = tidyFound(files)
        let unticked = Set(tidy.found.map(\.kind)).subtracting(tidy.ticked)
        let ticked = Set(found.map(\.kind)).subtracting(unticked)
        state.card = .tidy(RoomEditTidy(found: found, ticked: ticked, after: after(found, ticked)))
    }

    private func rebuild() {
        building?.cancel()
        hearing?.cancel()
        hearing = nil
        // An edit that can't be read is not played at all: the recording is shown, and the line above says why.
        let plain = readOnly || doc.changes.isEmpty && old == nil && doc.reactions == nil && doc.reactionsShown == nil && !RoomEditRender.hasReactions(take: take)
        building = spawn { [weak self] in
            guard let self else { return }
            do {
                let item = plain ? AVPlayerItem(url: take) : try await RoomEditRender.playerItem(take: take)
                if Task.isCancelled { return }
                let was = state.playing
                player.replaceCurrentItem(with: item)
                playsFinal = !plain
                seek(state.playhead)
                if was { player.play() }
            } catch is CancellationError {
            } catch {
                state.problem = "The picture can\u{2019}t be shown with this change. Undo it. \(error.localizedDescription)"
            }
        }
    }

    // MARK: Playing

    private func tick(_ seconds: Double) {
        guard hearing == nil, seconds.isFinite else { return }
        let playing = player.timeControlStatus != .paused
        if state.playing != playing { state.playing = playing }
        guard playing else { return }
        place(playsFinal ? timeline.timelineTime(forFinal: seconds) : seconds)
    }

    private func place(_ t: Double) {
        state.playhead = min(max(t, 0), state.duration)
        state.shown = timeline.finalTimeClamped(forTimeline: state.playhead)
        refreshMarks(files)
        refreshCard(files)
    }

    func seek(_ t: Double) {
        // A press while Tidy up plays its parts ends that first.
        if hearing != nil { stopHearing() }
        place(t)
        let at = playsFinal ? timeline.finalTimeClamped(forTimeline: state.playhead) : state.playhead
        player.seek(to: CMTime(seconds: at, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func play() {
        if hearing != nil { stopHearing(); return }
        if player.timeControlStatus == .paused {
            if state.shown >= state.kept - 0.2 { seek(state.startsAt) }
            player.play()
            state.playing = true
        } else {
            player.pause()
            state.playing = false
        }
    }

    /// Tidy up: the found parts one after another, from the recording itself.
    private func hear(_ ranges: [ClosedRange<Double>]) {
        stopHearing()
        building?.cancel()
        let parts = ranges.filter { $0.upperBound <= takeDuration + 0.5 }.prefix(20)
        guard !parts.isEmpty else { return }
        player.replaceCurrentItem(with: AVPlayerItem(url: take))
        playsFinal = false
        hearing = spawn { [weak self] in
            for part in parts {
                guard let self, !Task.isCancelled else { return }
                await player.seek(to: CMTime(seconds: part.lowerBound, preferredTimescale: 600), toleranceBefore: .zero,
                                  toleranceAfter: .zero)
                // Stopped while it was getting there: nothing is played or moved.
                if Task.isCancelled { return }
                player.play()
                state.playing = true
                state.playhead = part.lowerBound
                try? await Task.sleep(nanoseconds: UInt64(max(0.4, part.upperBound - part.lowerBound) * 1e9))
                player.pause()
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
            guard let self, !Task.isCancelled else { return }
            stopHearing()
        }
    }

    private func stopHearing() {
        guard hearing != nil else { return }
        hearing?.cancel()
        hearing = nil
        player.pause()
        state.playing = false
        rebuild()
    }

    // MARK: The presses

    var actions: RoomEditActions {
        var a = RoomEditActions()
        a.done = { [weak self] in self?.finish() }
        a.stopAdding = { [weak self] stop in
            guard let self, state.asksStopAdding else { return }
            state.asksStopAdding = false
            guard stop else { return }
            for task in adding.values { task.cancel() }
            adding = [:]
            finish()
        }
        a.undo = { [weak self] in self?.change { $0.undo() } }
        a.redo = { [weak self] in self?.change { $0.redo() } }; wireReactions(&a)
        a.mark = { [weak self] start, recording in self?.mark(start: start, recording: recording) }
        a.bringBackHere = { [weak self] in
            guard let self, RoomRanges.contains(state.playhead, in: state.removed) else { return }
            bringBack(at: state.playhead)
        }
        a.chooseBox = { [weak self] in self?.state.chosenBox = $0 }
        a.nudge = { [weak self] way, resize in self?.nudge(way, resize: resize) }
        a.showChanges = { [weak self] in self?.show(.changes) }
        a.closeCard = { [weak self] in self?.stopHearing(); self?.show(.words) }
        a.takeBack = { [weak self] id in
            guard let self else { return }
            let old = RoomOldEdit.read(take).document
            change { $0.takeBack(row: id, of: old, joins: self.old?.joins.map(\.id) ?? []) }
        }
        a.takeBackEverything = { [weak self] in self?.takeBackEverything() }
        a.startAgain = { [weak self] in self?.startAgain() }
        a.play = { [weak self] in self?.play() }
        a.seek = { [weak self] in self?.seek($0) }
        a.pick = { [weak self] range in
            guard let self else { return }
            let end = self.state.duration
            self.state.picked = range.map { max(0, $0.lowerBound)...max(max(0, $0.lowerBound), min(end, $0.upperBound)) }
            refreshPick()
        }
        a.pickWords = { [weak self] from, to in
            guard let self, let range = RoomEditRules.range(of: from, to, words: state.words) else { return }
            state.picked = range
            refreshPick()
        }
        a.clickWord = { [weak self] in self?.click($0) }
        a.bringBack = { [weak self] t in self?.bringBack(at: t) }
        a.trim = { [weak self] start, end in
            guard let self else { return }
            let files = files
            change { RoomEditRules.setEnds(start: start, end: end, files: files, in: &$0) }
        }
        a.writeWords = { [weak self] in self?.readWords(asked: true) }
        a.openSpeechSettings = { RoomSystemSettings.speechRecognition() }
        a.remove = { [weak self] in self?.remove() }
        a.faster = { [weak self] in
            guard let self, let pick = state.picked else { return }
            let spans = files.spans(pick)
            state.picked = nil
            guard !spans.isEmpty else { return refresh() }
            change { doc in doc.apply { $0.changes.append(RoomEditChange(kind: .faster, spans: spans, factor: RoomEditRules.faster)) } }
        }
        a.openPicture = { [weak self] in
            guard let self else { return }
            show(.picture(RoomEditPictureCard(line: "", cast: cast, offered: [], chosen: nil,
                                              wholeRecording: state.picked == nil)))
        }
        a.openTidy = { [weak self] in self?.openTidy() }
        a.tickTidy = { [weak self] kind in
            guard let self, case .tidy(var tidy) = state.card else { return }
            tidy.ticked.formSymmetricDifference([kind])
            tidy.after = after(tidy.found, tidy.ticked)
            state.card = .tidy(tidy)
        }
        a.hearTidy = { [weak self] kind in
            guard let self, case .tidy(let tidy) = state.card, let found = tidy.found.first(where: { $0.kind == kind }) else { return }
            hear(found.ranges)
        }
        a.applyTidy = { [weak self] in
            guard let self, case .tidy(let tidy) = state.card else { return }
            stopHearing()
            let files = files
            state.card = .words
            change { RoomEditRules.applyTidy(tidy.found, ticked: tidy.ticked, files: files, in: &$0) }
            refresh()
        }
        a.choosePicture = { [weak self] in self?.choose($0) }
        a.toggleWholePicture = { [weak self] in
            guard let self, case .picture(var card) = state.card else { return }
            card.wholeRecording.toggle()
            if !card.wholeRecording && state.picked == nil {
                state.picked = state.playhead...min(state.duration, state.playhead + 30)
            }
            state.card = .picture(card)
            refresh()
        }
        a.movePerson = { [weak self] index, box in self?.move(index, box) }
        a.hideSomething = { [weak self] in
            self?.add(.hide, rect: RoomEditRect(x: 0.35, y: 0.4, width: 0.3, height: 0.16))
        }
        a.openText = { [weak self] in self?.show(.text("")) }
        a.typeText = { [weak self] in self?.state.card = .text($0) }
        a.addText = { [weak self] in
            guard let self, case .text(let typed) = state.card else { return }
            let words = typed.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !words.isEmpty else { return }
            state.card = .words
            add(.text, rect: RoomEditRect(x: 0.2, y: 0.76, width: 0.6, height: 0.12), text: words)
        }
        a.addMusic = { [weak self] in self?.addMusic() }
        a.addRecording = { [weak self] in self?.addRecording() }
        a.moveMark = { [weak self] id, rect in self?.moveMark(id, to: rect) }
        a.goToCovered = { [weak self] in self?.goToCovered() }
        a.uncover = { [weak self] in self?.uncover() }
        a.openSendPart = { [weak self] in self?.openSendPart() }
        a.sendName = { [weak self] in self?.state.sendPart?.name = $0 }
        a.toggleSendWords = { [weak self] in self?.state.sendPart?.words.toggle() }
        a.toggleSendTall = { [weak self] in self?.state.sendPart?.tall.toggle() }
        a.cancelSend = { [weak self] in
            self?.exporting?.cancel()
            self?.state.sendPart = nil
        }
        a.sendLink = { [weak self] in self?.sendLink() }
        a.sendFile = { [weak self] in self?.sendFile() }
        return a
    }

    private func mark(start: Bool, recording: Bool) {
        let t = state.playhead
        if recording {
            let files = files
            change { RoomEditRules.setEnds(start: start ? t : nil, end: start ? nil : t, files: files, in: &$0) }
        } else {
            state.picked = RoomEditRules.pick(state.picked, start: start, at: t, duration: state.duration)
            refreshPick()
        }
    }

    private func takeBackEverything() {
        let old = RoomOldEdit.read(take).document
        change { $0.takeBackEverything(of: old) }
        if state.changes.contains(where: { $0.id == RoomEditState.hiddenRow }) { state.problem = RoomEditState.hiddenStaysLine }
    }

    /// The way out of an edit that can't be read.
    private func startAgain() {
        // Readable after all: nothing to set aside and nothing to ask, the edit is shown.
        guard state.canStartAgain, RoomOldEdit.unreadable(of: take).isEmpty || confirmStartAgain() else { return }
        stopHearing()
        guard RoomOldEdit.startAgain(take) else {
            state.problem = "That could not be done. Check that the drive is connected and has room."
            return
        }
        (doc, old, readOnly, standing) = (RoomEditDocument(), nil, false, nil)
        (state.card, state.picked, state.chosenBox, state.canSendPart) = (.words, nil, nil, true)
        touched = true
        NotificationCenter.default.post(name: .roomEditSaved, object: take)
        loading = spawn { [weak self] in await self?.load() }
    }

    private func show(_ card: RoomEditCard) {
        state.card = card
        refresh()
    }

    private func finish() {
        // Leaving would throw the adding away: asked once.
        guard adding.isEmpty else { return state.asksStopAdding = true }
        stopHearing()
        player.pause()
        announce()
        done()
    }

    private func click(_ index: Int) {
        guard state.words.indices.contains(index) else { return }
        let word = state.words[index]
        if RoomRanges.covers(word.start, word.end, in: state.removed) {
            bringBack(at: (word.start + word.end) / 2)
            return
        }
        let sentence = RoomEditRules.sentence(at: index, words: state.words)
        state.picked = RoomEditRules.range(of: sentence.lowerBound, sentence.upperBound, words: state.words)
        seek(word.start)
        refresh()
    }

    private func bringBack(at t: Double) {
        let files = files
        guard let stretch = RoomEditRules.removedStretch(at: t, changes: doc.changes, files: files) else {
            if old != nil { state.problem = "That was removed in the old editor. Take its changes back under Changes." }
            return
        }
        change { RoomEditRules.bringBack(stretch, files: files, in: &$0) }
    }

    private func remove() {
        guard let pick = state.picked else { return }
        let files = files
        let said = state.pickedWords.map { state.words[$0].map(\.text) } ?? []
        let name = said.isEmpty ? nil : said.prefix(4).joined(separator: " ") + (said.count > 4 ? "\u{2026}" : "")
        state.picked = nil
        change { RoomEditRules.remove(pick, files: files, name: name, in: &$0) }
        refresh()
    }

    private func tidyFound(_ files: RoomEditFiles) -> [RoomEditRules.Found] {
        RoomEditDrawn.tidy(sounds: sounds, words: state.words, files: files, verbatim: verbatim, removed: state.removed)
    }

    /// What Tidy up was last looked for in: only a change of these looks again (`refresh` runs on every drag).
    private var tidyLooked: [String] = []

    /// Tidy up and Picture are there only when they would do something.
    private func refreshOffers(_ files: RoomEditFiles) {
        state.canPicture = state.canChange && !RoomPictureChoice.offered(cast).isEmpty
        let looked = ["\(state.soundRead)", "\(state.words.count)", "\(files.duration)", "\(verbatim)", "\(state.removed)", "\(state.canChange)"]
        guard looked != tidyLooked else { return }
        tidyLooked = looked
        state.canTidy = state.canChange && !tidyFound(files).isEmpty
    }

    private func openTidy() {
        stopHearing()
        let files = files
        guard RoomEditRender.soundsRead(sounds, joins: files.joins.map(\.id)) else { return }
        let found = tidyFound(files)
        let ticked = Set(found.map(\.kind))
        state.picked = nil
        show(.tidy(RoomEditTidy(found: found, ticked: ticked, after: after(found, ticked))))
    }

    /// How long the video would be with these taken out.
    private func after(_ found: [RoomEditRules.Found], _ ticked: Set<RoomEditChange.Tidy>) -> Double {
        var trial = doc
        RoomEditRules.applyTidy(found, ticked: ticked, files: files, in: &trial)
        return RoomEditDrawn.timeline(of: trial, old: old, take: take, takeDuration: takeDuration).finalDuration
    }
}
