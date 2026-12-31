//
//  RoomEditRender+Reactions.swift
//  Greenroom Rooms
//
//  Day 28: a take’s rising reactions are not in its file. Whether a video has to be made for them, and what
//  the editor’s switch and "Choose which" show.
//

import AVFoundation
import Foundation

@MainActor extension RoomEditRender {
    /// The video is not the recording\u{2019}s own file: it is edited, or has reactions, which are never in that file.
    static func needsMaking(take: URL) -> Bool { hasEdit(take: take) || hasReactions(take: take) }

    /// What the editor\u{2019}s switch shows; nil with nothing it could show.
    static func reactionsShown(take: URL, choice: Bool?) -> Bool? {
        let entries = ReactionLogStore.load(for: take)
        guard !RoomTakeReactions.kept(entries).isEmpty, let timeline = TakeFolder.layout(of: take),
              !timeline.overlaysBurnedIn else { return nil }
        // On when the room had its switch on for any of them, whichever it then let show.
        return choice ?? RoomTakeReactions.kept(entries).contains {
            timeline.layout(at: Double($0.positionMs) / 1000)?.floats == true
        }
    }

    /// The reactions the take really has, in the order they first came, each with how many and whether the video
    /// shows it: the editor\u{2019}s choice, or what the room let show when it came.
    static func reactionChoices(take: URL, choice: RoomShownReactions?) -> [RoomEditReaction] {
        let entries = RoomTakeReactions.kept(ReactionLogStore.load(for: take)).sorted { $0.positionMs < $1.positionMs }
        guard !entries.isEmpty, let timeline = TakeFolder.layout(of: take) else { return [] }
        var all: [RoomEditReaction] = [], places: [String: Int] = [:]
        for entry in entries {
            let key = RoomShownReactions.key(entry.glyph)
            let shown = (choice ?? timeline.layout(at: Double(entry.positionMs) / 1000)?.reactionsShown)?.shows(entry.glyph) != false
            if let i = places[key] {
                all[i].count += entry.number
                if shown { all[i].on = true }
            } else {
                places[key] = all.count
                all.append(RoomEditReaction(emoji: entry.glyph, count: entry.number, on: shown))
            }
        }
        return all
    }

    static func hasReactions(take: URL) -> Bool {
        let files = [ReactionLogStore.jsonURL(for: take), ReactionLogStore.linesURL(for: take),
                     ProgramLayoutStore.jsonURL(for: take), ProgramLayoutStore.linesURL(for: take),
                     TakeFiles.url(.edit, for: take), TimelineEditsStore.url(for: take)]
        return RoomFileMemo.value("reactions \(take.path)", of: files, keeps: { _ in true }) {
            !(OverlayBurnIn.forTake(take)?.floats.risen.isEmpty ?? true)
        }
    }
}
