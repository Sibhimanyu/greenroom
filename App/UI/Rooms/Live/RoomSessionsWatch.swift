//
//  RoomSessionsWatch.swift
//  Greenroom Rooms
//
//  The Watch page: which recording is on it, or which one that is only in the cloud, and what happened in it.
//

import AVFoundation
import Foundation

extension RoomSessionsReader {

    var watch: RoomWatch? {
        if let id = watchingHeld {
            guard let held = list.held(id) else { return nil }
            var row = RoomHeld.row(held, rooms: store.rooms())
            if !held.loose {
                row.deleteBlocked = deleter.blocked(held.folder)
                row.hasReport = RoomReports.has(held.folder)
            }
            var watch = RoomWatch(recording: row, backTitle: backTitle)
            watch.clips = RoomHeld.clipRows(held)
            watch.isRead = true
            return watch
        }
        if let kept = watchingAway {
            // The list's row as it is now: what was deleted may have just come in.
            let row = away.first { $0.id == kept.id } ?? kept
            let share = ShareController.loaded
            var watch = RoomWatch(recording: RoomSessions.cloudRow(row, rooms: store.rooms()), backTitle: backTitle,
                                  problem: .cloudOnly)
            watch.anyoneLine = sender.awayLine(session: row.id)
            if !row.mine { watch.sharedBy = row.ownerName }
            if row.cloud?.gone == true { watch.gone = RoomGoneRules.cloudWords }
            if let done = share?.downloadProgress[row.id] {
                watch.problem = .downloading
                watch.note = "\(Int(done * 100))%"
            } else {
                watch.note = share?.downloadFailures[row.id] ?? ""
            }
            return watch
        }
        list.need()
        guard let kept = watching else { return nil }
        let recording = find(kept.id) ?? kept
        var row = RoomSessions.row(recording, rooms: store.rooms(), facts: facts)
        row.deleteBlocked = deleter.blocked(recording)
        row.hasReport = RoomReports.has(recording.folder)
        var watch = RoomWatch(recording: youtube.dress(saving(row)), file: recording.file,
                              size: recording.bytes > 0 ? ByteCountFormatter.string(fromByteCount: recording.bytes, countStyle: .file) : "",
                              backTitle: backTitle, canCopyLink: link(recording) != nil, linkCopied: linkCopied)
        if let story, story.id == recording.id {
            watch.line = RoomSessionsScan.words(people: story.people, questions: story.questions)
            watch.dots = story.dots
            watch.editedDots = story.editedDots
            watch.reactions = story.reactions
            watch.editedReactions = story.editedReactions
            watch.onlyReactions = story.onlyReactions
            watch.isRead = true
        }
        watch.problem = problem(of: recording)
        watch.clips = RoomClipFiles.rows(of: recording.file, failed: clips.failed)
        if watch.problem == .away {
            watch.note = RoomRecordingRules.awayLine(RoomsFolderRules.awayDrives([recording.folder]))
        }
        return watch
    }

    /// The page of a session whose folder is at `path`, asked for from outside the rooms screens.
    func watchFolder(_ path: String) {
        if let held = list.held(RoomHeld.prefix + path) { return open(held.id) }
        if let found = recordings.last(where: { $0.folder.path == path }) { return open(found.id) }
        if let found = RoomSessions.read(URL(fileURLWithPath: path), isRecording: Self.isRecording).last {
            list.add([found])
            return open(found.id)
        }
        store.show(.recordings)
    }

    private func open(held: RoomHeldSession) {
        // With no video there is no page: its row says what it holds.
        guard !held.videos.isEmpty else { return }
        watching = nil
        watchingAway = nil
        let page = store.page()
        if page != .watch {
            cameFrom = RoomPeopleRules.watchBack(from: page)
            backTitle = cameFrom == .recordings ? "Recordings"
                : (RoomHeld.row(held, rooms: store.rooms()).roomName ?? "Room")
        }
        watchingHeld = held.id
        linkCopied = false
        make(held.id)
        store.show(.watch)
    }

    func open(_ id: String) {
        if let held = list.held(id) { return open(held: held) }
        watchingHeld = nil
        if let row = away.first(where: { RoomSessions.cloudPrefix + $0.id == id }) {
            // Deleted there and not here: there is nothing to open.
            if row.cloud?.gone != true { open(away: row) }
            return
        }
        guard let found = find(id) else { return }
        watchingAway = nil
        let page = store.page()
        if page != .watch {
            cameFrom = RoomPeopleRules.watchBack(from: page)
            backTitle = cameFrom == .recordings ? "Recordings"
                : (RoomSessions.room(of: found, in: store.rooms())?.name ?? "Room")
        }
        watching = found
        linkCopied = false
        make(id)
        readStory()
        store.show(.watch)
        checkGone(found)
    }

    func open(away row: AccountRules.Row) {
        let page = store.page()
        if page != .watch {
            cameFrom = RoomPeopleRules.watchBack(from: page)
            backTitle = cameFrom == .recordings ? "Recordings"
                : (RoomSessions.cloudRow(row, rooms: store.rooms()).roomName ?? "Room")
        }
        watching = nil
        watchingHeld = nil
        watchingAway = row
        store.show(.watch)
        // A link for anyone is the owner\u{2019}s to see and turn off.
        guard row.mine else { return }
        checkGone(row: row.id)
        Task { [weak self] in
            await self?.sender.lookAway(session: row.id)
            self?.store.changed()
        }
    }

    func stopAwayLink() {
        guard let row = watchingAway else { return }
        store.ask(RoomAskFirst.turnOffAwayLink(row.title)) { [weak self] in
            Task { [weak self] in
                await self?.sender.stopAway(session: row.id)
                self?.store.changed()
            }
        }
    }

    // MARK: What happened in it

    func readStory() {
        guard let found = watching else { return }
        let file = found.file
        let id = found.id
        Task.detached(priority: .userInitiated) {
            let told = RoomSessionsScan.story(of: file)
            let marks = RoomMarks.times(in: file.deletingLastPathComponent())
            var dots = marks.map { RoomWatchDot(seconds: $0, words: RoomMarks.words, isMark: true) }
            dots += told.questions.map { RoomWatchDot(seconds: $0.seconds, words: $0.words, by: $0.by) }
            dots += RoomSessionsScan.feedback(in: file.deletingLastPathComponent())
            dots.sort { $0.seconds < $1.seconds }
            let reactions = ReactionLogRules
                .counts(ReactionLogStore.load(for: file), stepMs: ReactionLogRules.graphStepMs)
                .filter { !$0.counts.isEmpty }
                .map { RoomWatchReaction(seconds: Double($0.startMs) / 1000, counts: $0.counts) }
            // Both through the edit at once: it is read and compiled one time.
            let places = await Self.moved(dots.map(\.seconds) + reactions.map(\.seconds), in: file)
            var story = Story(id: id, people: told.people, questions: told.questions.count, dots: dots,
                              reactions: reactions)
            story.editedDots = zip(dots, places).compactMap { dot, at in
                at.map { RoomWatchDot(seconds: $0, words: dot.words, isMark: dot.isMark, isFeedback: dot.isFeedback, by: dot.by) }
            }
            story.editedReactions = zip(reactions, places.dropFirst(dots.count)).compactMap { step, at in
                at.map { RoomWatchReaction(seconds: $0, counts: step.counts) }
            }
            story.onlyReactions = await MainActor.run { !RoomEditRender.hasEdit(take: file) }
            let made = story
            await MainActor.run { [weak self] in
                guard let self, self.watching?.id == id, self.story != made else { return }
                self.story = made
                self.store.changed()
            }
        }
    }

    nonisolated private static func moved(_ seconds: [Double], in take: URL) async -> [Double?] {
        guard !seconds.isEmpty, let length = try? await AVURLAsset(url: take).load(.duration).seconds else { return [] }
        return await RoomSessionsScan.moved(seconds, in: take, length: length)
    }
}
