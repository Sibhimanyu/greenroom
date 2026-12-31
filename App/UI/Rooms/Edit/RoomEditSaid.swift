//
//  RoomEditSaid.swift
//  Greenroom Rooms
//
//  Chat and reactions sent while a removed stretch was going on are left out of what is made.
//

import Foundation

@MainActor extension RoomEditRender {
    /// The chat and reactions of one file that were sent while a stretch that was removed was going on. The video
    /// draws them by the recording's time, so without this they stay on the picture after the cut.
    static func said(in file: URL, at offset: Double, outside timeline: EditTimeline) -> TimelineEdits {
        var out = TimelineEdits()
        // Sent before the file began: not during anything of it.
        func removed(_ t: Double) -> Bool {
            t >= 0 && !timeline.pieces.contains { offset + t >= $0.timelineStart && offset + t < $0.timelineEnd }
        }
        for entry in TakeFolder.layout(of: file)?.entries ?? [] where removed(entry.t) {
            if let id = entry.chatShown { out.hiddenChatIDs.insert(id) }
            if let id = entry.reaction { out.hiddenReactionIDs.insert(id) }
        }
        // A room\u{2019}s rising ones, drawn from the take\u{2019}s log.
        for entry in RoomTakeReactions.kept(ReactionLogStore.load(for: file)) where removed(Double(entry.positionMs) / 1000) {
            out.hiddenReactionIDs.insert(entry.id)
        }
        return out
    }

    /// The editor\u{2019}s "Reactions" switch and choice, on the recording and on everything joined to it.
    static func switched(_ reactions: Bool?, _ shown: RoomShownReactions?, _ made: (edit: TakeEditDocument, joined: [URL: TimelineEdits]))
        -> (edit: TakeEditDocument, joined: [URL: TimelineEdits]) {
        guard reactions != nil || shown != nil else { return made }
        var out = made
        out.edit.removals.reactionsOn = reactions
        out.edit.removals.reactionsShown = shown
        for join in out.edit.joins {
            let url = URL(fileURLWithPath: join.path)
            var all = out.joined[url] ?? TakeFolder.removals(of: url)
            all.reactionsOn = reactions
            all.reactionsShown = shown
            out.joined[url] = all
        }
        return out
    }

    /// `edit` with those left out of the recording's own, and the same for every recording joined to it.
    static func silenced(_ edit: TakeEditDocument, take: URL, takeDuration: Double)
        -> (edit: TakeEditDocument, joined: [URL: TimelineEdits]) {
        let timeline = timeline(of: edit, take: take, takeDuration: takeDuration)
        var out = edit
        let own = said(in: take, at: 0, outside: timeline)
        out.removals.hiddenChatIDs.formUnion(own.hiddenChatIDs)
        out.removals.hiddenReactionIDs.formUnion(own.hiddenReactionIDs)
        var joined: [URL: TimelineEdits] = [:]
        var at = takeDuration
        for join in edit.joins {
            let url = URL(fileURLWithPath: join.path)
            let gone = said(in: url, at: at, outside: timeline)
            at += join.duration ?? 0
            guard !gone.isEmpty else { continue }
            var all = joined[url] ?? TakeFolder.removals(of: url)
            all.hiddenChatIDs.formUnion(gone.hiddenChatIDs)
            all.hiddenReactionIDs.formUnion(gone.hiddenReactionIDs)
            joined[url] = all
        }
        return (out, joined)
    }
}
