//
//  RoomRecordingValues.swift
//  Greenroom Rooms
//
//  A recording as a row, the Watch page, the Send card, and how counts and times are said.
//
import Foundation

// MARK: - After

/// The sample picture standing for a recording's frame.
/// `none` is a quiet tile: no frame yet.
enum RoomStill: String, Equatable { case none, slide, hall, person, you }

/// One recording, one Record to Stop, as a row.
struct RoomRecording: Identifiable, Equatable {
    var id: String
    var name: String
    /// "Today, 10:16".
    var when: String
    /// "48:20"; empty until it is known.
    var length = ""
    /// "1.2 GB", while the list is sorted largest first.
    var size = ""
    /// A link to it exists already.
    var hasLink = false
    /// "On this Mac".
    var place = "On this Mac"
    var still = RoomStill.none
    var roomID: UUID? = nil
    var roomName: String? = nil
    /// Why it cannot be deleted now.
    var deleteBlocked: String? = nil
    /// Only in the person's cloud: it can be watched after a download, and nothing else.
    var cloudOnly = false
    /// Why it can't be used now (`RoomShownRules.recordingProblem`).
    var problem: RoomWatchProblem? = nil
    /// Who was there, you first; Find looks here.
    var people: [String] = []
    /// A copy of it is being saved: its menu stops that.
    var savingCopy = false
    /// A quiet line about it: that it ended early.
    var note: String? = nil
    /// How many clips were saved from it.
    var clips = 0
    /// `place` says one of its videos was deleted in the cloud or on YouTube.
    var gone = false
    /// Deleted from the cloud and still on this Mac.
    var offersUploadAgain = false
    /// False for one only in the cloud whose video was deleted there: nothing opens it.
    var watchable = true
    /// Its YouTube state; nil where it cannot go there.
    var youtube: RoomYouTube? = nil
    /// An old feedback report is in its folder.
    var hasReport = false
    /// A session with no full video: what it holds instead ("2 clips", "Notes and chat"). Empty for a recording.
    var holds = ""
}

/// Why the Watch page has no picture to play.
enum RoomWatchProblem: String, Equatable, CaseIterable {
    case saving, missing, damaged, cloudOnly, downloading
    /// Its drive is not connected: nothing on it is known.
    case away
    /// An MKV video, which the player here does not open.
    case otherPlayer
}

/// The Watch page: one recording.
struct RoomWatch: Equatable {
    var recording: RoomRecording
    /// nil on sample data, which draws the recording's picture.
    var file: URL? = nil
    /// "1.2 GB".
    var size = ""
    /// Where Back goes: "Recordings", or the room's name.
    var backTitle = "Recordings"
    var problem: RoomWatchProblem? = nil
    /// One somebody shared with you, not downloaded yet: who. Empty when not known.
    var sharedBy: String? = nil
    /// A link to it exists already.
    var canCopyLink = false
    var linkCopied = false
    /// Why the download stopped, or how far it is ("40%").
    var note = ""
    /// Who was there and how many questions.
    var line = ""
    /// Questions and marked moments, in seconds of the recording, and of its edit.
    var dots: [RoomWatchDot] = []
    var editedDots: [RoomWatchDot] = []
    /// The reactions in it, for the graph along the line, and where they are in its edit. No names, no raised hands.
    var reactions: [RoomWatchReaction] = []
    var editedReactions: [RoomWatchReaction] = []
    /// What is shown differs from the file only by its reactions: nothing of it was edited.
    var onlyReactions = false
    /// The file has been read for the two above.
    var isRead = false
    /// One that is only in the cloud: what is said of its link for anyone, while it has one.
    var anyoneLine: String? = nil
    /// The clips saved from it, in the order they were taken.
    var clips: [RoomClipRow] = []
    /// One that is only in the cloud, and was deleted there: said in place of the download.
    var gone: String? = nil
}

/// A point on the Watch page's line: feedback, a question, or a moment someone marked.
struct RoomWatchDot: Equatable {
    var seconds: Double
    var words: String
    var isMark = false
    var isFeedback = false
    /// Who wrote or asked it; empty when not known.
    var by = ""

    /// The words, then who: what is shown under the pointer and read out.
    var label: String { by.isEmpty ? words : "\(words) \u{00B7} \(by)" }
    /// Where a press goes: feedback is written after what it is about, so a few seconds before it.
    var from: Double { isFeedback ? max(0, seconds - 4) : seconds }
}

/// The Send card of one recording.
struct RoomSend: Equatable {
    /// A copy to the cloud failed: it goes again from here.
    var offersRetry = false
    /// What would be made only has the reactions drawn on: nothing calls it an edit.
    var onlyReactions = false
    enum Stage: Equatable {
        case signedOut
        /// The service has no cloud set up.
        case notSetUp
        /// The cloud is not connected; `waiting` while the browser page is open.
        case connect(waiting: Bool)
        /// Why this recording cannot have a link.
        case blocked(String)
        case ready
    }

    struct Person: Identifiable, Equatable {
        var email: String
        /// "Can watch", or what is still to happen.
        var state: String
        var canRemove = true
        var id: String { email }
    }

    /// "Anyone with the link", when it is offered at all.
    struct Anyone: Equatable {
        var on = false
        var working = false
    }

    /// Somebody who helped in the room this was recorded in (`RoomSendTeamRules`).
    struct Teammate: Equatable, Identifiable {
        var email: String
        var name: String
        /// "Operator", "Moderator" or "Presenter".
        var role: String
        /// Has access already.
        var has = false
        var id: String { email.lowercased() }
    }

    var name: String
    var stage = Stage.ready
    var anyone: Anyone? = nil
    /// The room\u{2019}s team, access or not. Empty until it is known.
    var team: [Teammate] = []
    var people: [Person] = []
    /// There once the recording has a place in the cloud.
    var link: String? = nil
    /// What the people will and will not get, said before anyone is added.
    var note: String? = nil
    /// "Uploading to your cloud, 40%", while it goes.
    var progress: String? = nil
    var problem: String? = nil
    var linkCopied = false
    /// The cloud does not hold the edit and nothing is sending it: a button sends it.
    var offersEdit = false
    /// A copy of it is being saved: the button stops that.
    var savingCopy = false
    /// In place of the usual words while the cloud is not connected.
    var connectLine: String? = nil
    /// Deleted from the cloud (the card is blocked with those words): a button uploads it again.
    var offersUploadAgain = false
    /// Said on a card that works: the YouTube video was deleted.
    var youtubeGone = false

    /// Under the card's name when a link can be made. Every person added is emailed the signed-in link; one whose
    /// email did not go says so on their own row.
    var intro: String {
        anyone?.on == true ? "People watch it in their browser. We email anyone you add."
            : "We email them the link. They sign in with that address to watch."
    }
}

// MARK: - Time

enum RoomsWords {
    /// "1 vote", "3 votes". `many` where an s is not enough.
    static func count(_ n: Int, _ one: String, _ many: String? = nil) -> String {
        "\(n) \(n == 1 ? one : many ?? one + "s")"
    }

    /// "Maya" of "Maya Rao"; nil of an empty name.
    static func firstWord(_ name: String) -> String? { name.split(separator: " ").first.map(String.init) }
}

enum RoomsClock {
    /// "2:31", "48:20", "1:10:10".
    static func mmss(_ seconds: Int) -> String {
        let s = max(seconds, 0)
        return s < 3600 ? String(format: "%d:%02d", s / 60, s % 60) : String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
    }
}
