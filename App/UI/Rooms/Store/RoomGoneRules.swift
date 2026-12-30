//
//  RoomGoneRules.swift
//  Greenroom Rooms
//
//  A video deleted straight in WorkDrive or YouTube (day 30): the words for it, and when "Upload again" is offered.
//  The service says what is gone; nothing is ever uploaded again without a press. Pure.
//

import Foundation

/// What is known to be gone of one recording's copies. Absent from the service is "not known to be gone".
struct RoomGone: Equatable {
    var video = false
    var youtube = false
}

enum RoomGoneRules {
    static let cloudWords = "Deleted from the cloud"
    static let youtubeWords = "Deleted from YouTube"
    static let again = "Upload again"
    /// Beside each person while the video is gone: their access is not.
    static let keepsAccess = "Keeps access"

    /// A new copy that is going, waiting, or failed with its own "Try again": not said to be deleted. One the person
    /// stopped is gone again.
    static func newCopyUnderWay(newCopy: Bool?, stopped: Bool, jobOpen: Bool, failed: Bool) -> Bool {
        newCopy == true && !stopped && (jobOpen || failed)
    }

    /// Whether writing into the session's folder is refused. The service says "gone" until a new copy is published,
    /// so the copy the person asked for, while it is not stopped, is what gets through.
    static func holds(rowGone: Bool, newCopy: Bool?, stopped: Bool) -> Bool {
        rowGone && !(newCopy == true && !stopped)
    }
}
