//
//  RoomEditModel+Adding.swift
//  Greenroom Rooms
//
//  What goes into the edit from outside the words: the choice of picture for a stretch, and what is added on top
//  (hiding boxes, titles, music, another recording).
//

import AppKit
import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

extension RoomEditModel {
    // MARK: Picture

    func pictureTarget(whole: Bool) -> ClosedRange<Double>? {
        RoomEditRender.pictureTarget(pick: state.picked, takeDuration: takeDuration, whole: whole)
    }

    func pictureChange(at t: Double, files: RoomEditFiles) -> RoomEditChange? {
        doc.changes.last { $0.kind == .picture && RoomRanges.contains(t, in: RoomEditRules.ranges(of: $0, files: files)) }
    }

    func choose(_ choice: RoomPictureChoice) {
        guard case .picture(let card) = state.card, let target = pictureTarget(whole: card.wholeRecording) else { return }
        let spans = [RoomEditSpan(start: target.lowerBound, end: target.upperBound)]
        let talk = choice == .talker
            ? RoomPictureChoice.talk(levels: voices.filter { cast.everyone.contains($0.who) }.map { ($0.who, $0.sound.levels) },
                                     step: RoomEditSound().step, from: target.lowerBound, to: target.upperBound)
            : nil
        let new = RoomEditChange(kind: .picture, spans: spans, picture: choice.word, boxes: choice.boxes(cast), talk: talk)
        change { doc in
            doc.apply { doc in
                // Another choice for the same stretch takes the first one's place.
                doc.changes.removeAll { $0.kind == .picture && $0.spans == spans }
                doc.changes.append(new)
            }
        }
        seek(RoomRanges.contains(state.playhead, in: [target]) ? state.playhead : target.lowerBound + 0.05)
    }

    func move(_ index: Int, _ box: RoomEditBox) {
        let files = files
        guard let current = pictureChange(at: state.playhead, files: files) else { return }
        change { doc in
            doc.apply { doc in
                guard let i = doc.changes.firstIndex(where: { $0.id == current.id }),
                      doc.changes[i].boxes?.indices.contains(index) == true else { return }
                doc.changes[i].boxes?[index] = box
            }
        }
    }

    func nudge(_ way: RoomEditNudge, resize: Bool) {
        switch state.chosenBox {
        case .mark(let id):
            guard let mark = state.marks.first(where: { $0.id == id }) else { return }
            actions.moveMark(id, RoomEditRules.nudge(mark.rect, way, resize: resize))
        case .person(let index):
            guard state.people.indices.contains(index) else { return }
            move(index, RoomEditRules.nudge(state.people[index], way, resize: resize))
        case nil:
            break
        }
    }

    // MARK: Add

    func add(_ kind: RoomEditChange.Kind, rect: RoomEditRect, text: String? = nil) {
        let range = RoomEditRules.addedRange(picked: state.picked, at: state.playhead, duration: state.duration)
        let spans = files.spans(range)
        state.picked = nil
        guard !spans.isEmpty else { return refresh() }
        var new = RoomEditChange(kind: kind, spans: spans, rect: rect, text: text)
        // Placed over the picture that is there now.
        if kind == .hide { new.seen = picture(at: range.lowerBound + 0.01) }
        change { doc in doc.apply { $0.changes.append(new) } }
        seek(range.lowerBound + 0.1)
        // Chosen at once, so the arrows can place it.
        if state.marks.contains(where: { $0.id == new.id }) { state.chosenBox = .mark(new.id) }
    }

    func addMusic() {
        guard let url = chooseFile([.audio], nil) else { return }
        spawn { [weak self] in
            let length = (try? await AVURLAsset(url: url).load(.duration))?.seconds ?? 0
            guard let self, !closed else { return }
            // A file with too little in it is not added, and that is said.
            guard length > 0.5 else { return state.problem = "That file could not be added. Try another one." }
            change { doc in
                doc.apply {
                    $0.changes.removeAll { $0.kind == .music }
                    $0.changes.append(RoomEditChange(kind: .music, path: url.path, name: url.lastPathComponent, duration: length))
                }
            }
        }
    }

    func addRecording() {
        guard let url = chooseFile([.movie], SessionFolders.recordingsDirectory), url != take else { return }
        let adds = UUID()
        addingFrom[adds] = url
        adding[adds] = spawn { [weak self, take] in
            // Added or given up: the question about stopping it has nothing left to ask.
            defer {
                self?.adding[adds] = nil
                self?.addingFrom[adds] = nil
                if self?.adding.isEmpty == true { self?.state.asksStopAdding = false }
                self?.settleWork()
            }
            let outcome = await RoomJoined.add(url, to: take) { self?.state.problem = $0 }
            guard case .change(let added) = outcome else {
                if case .refused(let why) = outcome, let self, !closed, !Task.isCancelled {
                    state.problem = why
                    if left { saidAway("The recording was not added", why) }
                }
                return
            }
            // Cancelled: "Stop adding" was the answer.
            guard let self, !closed, !Task.isCancelled else { return RoomJoined.discard(added) }
            change { doc in doc.apply { $0.changes.append(added) } }
            guard doc.changes.contains(added) else {
                if left, let why = state.problem { saidAway("The recording was not added", why) }
                return RoomJoined.discard(added)
            }
            await readSounds()
            if !closed { readWords() }
        }
        holdWork()
    }
}
