//
//  RoomEditDrawn.swift
//  Greenroom Rooms
//
//  What the editor page shows, worked out from the edit and what was read of the recording: the strip, the words,
//  the boxes on the picture, what Tidy up finds, the Picture card. Nothing here keeps or saves anything.
//

import Foundation

@MainActor enum RoomEditDrawn {
    /// What an edit keeps: the same pieces that are made into the video. `old` counts for what the edit has not taken back.
    static func timeline(of doc: RoomEditDocument, old: TakeEditDocument?, take: URL, takeDuration: Double) -> EditTimeline {
        let compiled = RoomEditRender.compile(takeDuration: takeDuration, old: old.flatMap { RoomOldEdit.kept($0, rooms: doc) },
                                              changes: doc.changes, placed: doc.placed ?? [])
        return RoomEditRender.timeline(of: compiled, take: take, takeDuration: takeDuration)
    }

    /// Why a change just made is not kept; nil when it is.
    static func whyNot(_ doc: RoomEditDocument, before: RoomEditDocument, take: URL, takeDuration: Double) -> String? {
        guard FileManager.default.fileExists(atPath: take.path) else {
            return "The recording is no longer there, so that change was not made."
        }
        let old = RoomOldEdit.read(take).document
        let nothing = { timeline(of: $0, old: old, take: take, takeDuration: takeDuration).isEmpty }
        return nothing(doc) && !nothing(before) ? "That would leave nothing of the recording, so it was not made." : nil
    }

    /// Whether the handle at one end can be dragged back outwards. It moves only its own removal: where something
    /// removed another way reaches as far, dragging does nothing, so there is no handle.
    static func handleMoves(_ end: RoomEditChange.Tidy, doc: RoomEditDocument, old: TakeEditDocument?, take: URL,
                            takeDuration: Double, now: EditTimeline) -> Bool {
        let files = RoomEditRender.files(takeDuration: takeDuration, old: old.flatMap { RoomOldEdit.kept($0, rooms: doc) },
                                         changes: doc.changes)
        let first = end == .before
        guard let here = first ? now.firstKeptStart : now.lastKeptEnd,
              first ? here > 0.3 : here < files.duration - 0.3 else { return true }
        var without = doc
        without.changes.removeAll { RoomEditRules.ownsEnd($0, end, files: files) }
        let others = timeline(of: without, old: old, take: take, takeDuration: takeDuration)
        guard let held = first ? others.firstKeptStart : others.lastKeptEnd else { return true }
        return first ? held <= 0.3 || here > held + 0.05 : held >= files.duration - 0.3 || here < held - 0.05
    }

    /// The Changes card: what was done, and what the old editor did as two rows: its changes, and what it hid in
    /// the chat, each saying what taking it back brings back.
    static func rows(_ changes: [RoomEditChange], files: RoomEditFiles, old: TakeEditDocument?,
                     names: (String) -> String) -> [RoomEditRow] {
        var rows: [RoomEditRow] = []
        if let old, !old.editingIsEmpty {
            rows.append(RoomEditRow(id: RoomEditState.oldRow, title: "Changes made in the old editor",
                                    detail: RoomOldEdit.marks(of: old).isEmpty ? ""
                                        : "Taking it back shows what was cut or blurred there."))
        }
        if let removals = old?.removals, !removals.isEmpty {
            let messages = removals.hiddenChatIDs.count, reactions = removals.hiddenReactionIDs.count
            let counts = [messages > 0 ? RoomsWords.count(messages, "message") : nil,
                          reactions > 0 ? RoomsWords.count(reactions, "reaction") : nil].compactMap { $0 }
                .joined(separator: " and ")
            rows.append(RoomEditRow(id: RoomEditState.hiddenRow, title: "Hidden in the old editor",
                                    detail: "Taking it back shows \(counts) again."))
        }
        return rows + changes.map {
            RoomEditRow(id: $0.id, title: RoomEditRules.title($0, names: names), detail: RoomEditRules.detail($0, files: files))
        }
    }

    /// The stretches of the strip that the kept pieces leave out.
    static func removed(_ timeline: EditTimeline, duration: Double) -> [ClosedRange<Double>] {
        var gaps = [0.0...max(0.001, duration)]
        for piece in timeline.pieces { gaps = RoomRanges.subtract(piece.timelineStart...piece.timelineEnd, from: gaps) }
        return duration > 0 ? gaps : []
    }

    /// Loudness along the strip, 0 to 1.
    static func bars(files: RoomEditFiles, sounds: [UUID?: RoomEditSound], count: Int = 150) -> [Float] {
        guard files.duration > 0, !sounds.isEmpty else { return [] }
        return (0..<count).map { i in
            let t = (Double(i) + 0.5) / Double(count) * files.duration
            var at = t, id: UUID?
            if t > files.takeDuration {
                for join in files.joins {
                    if t <= (files.offset(of: join.id) ?? 0) + join.duration { id = join.id; at = t - (files.offset(of: join.id) ?? 0); break }
                }
            }
            guard let sound = sounds[id] else { return 0 }
            let span = max(1, Int(files.duration / Double(count) / sound.step))
            let from = max(0, Int(at / sound.step) - span / 2)
            let loud = sound.levels.dropFirst(from).prefix(span).max() ?? -90
            return Float(min(1, max(0, (loud + 55) / 45)))
        }
    }

    /// Every file's words, on the strip's time.
    static func words(_ words: [UUID?: [RoomEditWord]], files: RoomEditFiles) -> [RoomEditWord] {
        ([UUID?.none] + files.joins.map { UUID?.some($0.id) }).flatMap { id -> [RoomEditWord] in
            guard let offset = files.offset(of: id) else { return [] }
            return (words[id] ?? []).map {
                var word = $0
                word.start += offset
                word.end += offset
                word.source = id
                return word
            }
        }
    }

    /// The earliest moment, in what is kept, where a changed picture left something hidden with nowhere to be.
    static func covered(_ covers: [(hidden: RoomEditHidden, stretches: [RoomEditStretch])], changes: [RoomEditChange],
                        old: Bool, timeline: EditTimeline) -> RoomEditCovered? {
        var found: RoomEditCovered?
        for item in covers {
            for stretch in item.stretches where stretch.rect == nil {
                for piece in timeline.pieces {
                    let from = max(stretch.range.lowerBound, piece.timelineStart)
                    guard min(stretch.range.upperBound, piece.timelineEnd) - from > 0.02, from < found?.at ?? .infinity
                    else { continue }
                    found = RoomEditCovered(mark: item.hidden.mark, at: from,
                                            picture: RoomEditHiding.picture(at: from + 0.01, changes: changes, old: old))
                }
            }
        }
        return found
    }

    /// The boxes on the picture at `t`: words, and hidden areas as they can be dragged.
    static func marks(at t: Double, doc: RoomEditDocument, covers: [(hidden: RoomEditHidden, stretches: [RoomEditStretch])],
                      old: Bool, files: RoomEditFiles) -> [RoomEditMark] {
        var marks: [RoomEditMark] = doc.changes.compactMap { change in
            guard change.kind == .text, let rect = change.rect,
                  RoomRanges.contains(t, in: RoomEditRules.ranges(of: change, files: files)) else { return nil }
            return RoomEditMark(id: change.id, isText: true, text: change.text ?? "", rect: rect)
        }
        let now = RoomEditHiding.picture(at: t, changes: doc.changes, old: old)
        let own = Set(doc.changes.map(\.id))
        for item in covers where RoomRanges.contains(t, in: item.hidden.ranges) {
            var rect = item.hidden.rect
            if now != item.hidden.seen {
                // Covered: the box shows where it was, to be dragged to where it belongs now.
                if let again = doc.placed?.last(where: { $0.mark == item.hidden.mark && $0.seen == now }) {
                    guard let there = again.rect else { continue }
                    rect = there
                }
            } else if !own.contains(item.hidden.mark) {
                continue
            }
            marks.append(RoomEditMark(id: item.hidden.mark, isText: false, text: "", rect: rect))
        }
        return marks
    }

    /// The Picture card for the stretch it would change; `current` is the choice already made there.
    static func pictureCard(_ card: RoomEditPictureCard, picked: ClosedRange<Double>?, target: ClosedRange<Double>?,
                            joined: Bool, cast: RoomEditCast, current: RoomEditChange?) -> RoomEditPictureCard {
        var card = card
        let first = joined ? "The whole of the first recording." : "The whole recording."
        card.line = card.wholeRecording || picked == nil || target == nil
            ? "\(first) The same choices as in the room."
            : "From \(RoomEditRules.clock(target?.lowerBound ?? 0)) to \(RoomEditRules.clock(target?.upperBound ?? 0)). The same choices as in the room."
        card.cast = cast
        card.offered = RoomPictureChoice.offered(cast)
        card.chosen = current?.picture.flatMap(RoomPictureChoice.init(word:))
        card.unavailable = card.offered.isEmpty
            ? "This recording kept only the finished picture, so the picture can\u{2019}t be changed."
            : target == nil ? "This part was joined after the recording, so its picture can\u{2019}t be changed." : nil
        return card
    }

    /// The "Send this part" sheet for the picked stretch: named after the first words still in it.
    static func sendPart(_ pick: ClosedRange<Double>, words: [RoomEditWord], name: String,
                         in timeline: EditTimeline) -> RoomEditSendPart {
        let said = RoomEditRender.kept(words, in: timeline).map(\.text)
        let seconds = timeline.finalTimeClamped(forTimeline: pick.upperBound) - timeline.finalTimeClamped(forTimeline: pick.lowerBound)
        return RoomEditSendPart(
            seconds: seconds, name: said.isEmpty ? "\(name), part" : said.prefix(5).joined(separator: " "),
            words: !said.isEmpty, tall: false, wordsUnavailable: said.isEmpty ? "No words were found in this part." : nil)
    }

    /// What Tidy up would take out. Nothing until every file's sound is read.
    static func tidy(sounds: [UUID?: RoomEditSound], words: [RoomEditWord], files: RoomEditFiles, verbatim: Bool,
                     removed: [ClosedRange<Double>]) -> [RoomEditRules.Found] {
        guard RoomEditRender.soundsRead(sounds, joins: files.joins.map(\.id)) else { return [] }
        let voiced = ([UUID?.none] + files.joins.map { UUID?.some($0.id) }).flatMap { id -> [ClosedRange<Double>] in
            guard let offset = files.offset(of: id), let sound = sounds[id] else { return [] }
            return sound.voiced.map { ($0.lowerBound + offset)...($0.upperBound + offset) }
        }
        // Only what is still kept is listened to: speech already cut would make what is left look like getting ready.
        let heard = removed.reduce(voiced) { RoomRanges.subtract($1, from: $0) }
        return RoomEditRules.tidy(voiced: heard, words: words, duration: files.duration, verbatim: verbatim, removed: removed)
    }
}
