//
//  ShownShareRules.swift
//  Greenroom
//
//  The one decision of "which share is there to look at" (studio-recording R93), Foundation only: someone
//  else's share from Zoom, else the owner's own share while the meeting really gets it (R90.7), else none.
//  The Shared screen view window, its picker and the Meeting window's "Your screen" tile all ask here.
//
import Foundation

enum ShownShare: Equatable {
    case none
    case own
    case other(ShownShareRules.Other)
}

enum ShownShareRules {
    struct Other: Equatable {
        var sourceID: UInt32
        var name: String
    }

    struct Choice: Equatable {
        var sourceID: UInt32
        var title: String
        var selected: Bool
    }

    /// Outside any Zoom share source id; the same number as the "Your screen" tile (`OwnShareTileRules.id`).
    static let ownSourceID: UInt32 = 0xFFFF_FF01
    static func isOwn(_ sourceID: UInt32) -> Bool { sourceID == ownSourceID }

    /// The owner's picture is there while the share feed runs and the meeting really gets the share
    /// (`OwnShareStatus.share`: not refused or ended by Zoom, and not In my video, which has no share to look at).
    static func ownShown(feedRunning: Bool, sharesWithMeeting: Bool) -> Bool {
        feedRunning && sharesWithMeeting
    }

    /// Whether the picture of your own share is made at all. A room has no window that shows it (its Meeting window
    /// is never opened), so there it is made only while one of its views is in a window.
    static func takesFrames(running: Bool, roomsSurface: Bool, viewInAWindow: Bool) -> Bool {
        running && (!roomsSurface || viewInAWindow)
    }

    /// `preferOwn`: the person chose "Your screen" in the picker; it counts only while it is shown.
    static func decide(other: Other?, ownShown: Bool, preferOwn: Bool) -> ShownShare {
        if ownShown, preferOwn || other == nil { return .own }
        if let other { return .other(other) }
        return .none
    }

    static func emptyMessage(_ shown: ShownShare) -> String? {
        shown == .none ? "No one is sharing" : nil
    }

    /// Everything the picker can offer: the others in Zoom's order, then your own.
    static func choices(others: [Other], ownShown: Bool, shown: ShownShare) -> [Choice] {
        var out = others.map { o in
            Choice(sourceID: o.sourceID, title: "\(o.name)\u{2019}s screen", selected: shown == .other(o))
        }
        if ownShown { out.append(Choice(sourceID: ownSourceID, title: "Your screen", selected: shown == .own)) }
        return out
    }
}
