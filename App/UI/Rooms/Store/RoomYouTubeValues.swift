//
//  RoomYouTubeValues.swift
//  Greenroom Rooms
//
//  A recording and YouTube (day 31): what its row says, what the upload card shows and hands back, and the words.
//  The upload itself is the app's (`CoordinatorController+YouTube`). Pure.
//

import Foundation

/// One recording's YouTube state, on its row and its Watch page. A recording that cannot go there has none.
struct RoomYouTube: Equatable {
    enum State: Equatable {
        /// Not there.
        case none
        /// Asked for, or behind another upload.
        case waiting
        /// The video that goes is being made.
        case preparing
        case uploading(Int)
        case stopping
        case failed(String)
        case done(URL)
        /// Deleted on YouTube: it goes again only on a press.
        case deleted
    }
    var state = State.none
    /// A channel is connected, so a press leads to the upload and not to connecting.
    var connected = false

    var busy: Bool {
        switch state {
        case .waiting, .preparing, .uploading, .stopping: return true
        case .none, .failed, .done, .deleted: return false
        }
    }

    /// The row's own line; nil where its place already says it, or there is nothing to say.
    var words: String? {
        switch state {
        case .none, .deleted: return nil
        case .waiting: return "Waiting for YouTube"
        case .preparing: return "Getting your video ready"
        case .uploading(let percent): return "Uploading to YouTube, \(percent)%"
        case .stopping: return "Stopping"
        case .failed: return "YouTube upload did not finish"
        case .done: return "On YouTube"
        }
    }

    /// The press beside those words.
    var press: Press? {
        switch state {
        case .none, .stopping: return nil
        case .waiting, .preparing, .uploading: return .stop
        case .failed: return .tryAgain
        case .done: return .copyLink
        case .deleted: return .uploadAgain
        }
    }

    enum Press: String, Equatable {
        case stop = "Stop"
        case tryAgain = "Try again"
        case copyLink = "Copy YouTube link"
        case uploadAgain = "Upload again"
    }

    /// What More offers.
    enum Offer: String, Equatable {
        case upload = "Upload to YouTube"
        case connect = "Connect YouTube"
        case again = "Upload to YouTube again"
        case stop = "Stop the YouTube upload"
        case open = "Open on YouTube"
    }

    var offers: [Offer] {
        switch state {
        case .none, .failed: return [connected ? .upload : .connect]
        case .deleted: return [connected ? .again : .connect]
        case .waiting, .preparing, .uploading: return [.stop]
        case .stopping: return []
        case .done: return [.open, connected ? .again : .connect]
        }
    }
}

/// The upload card of one recording.
struct RoomYouTubeCard: Equatable {
    enum Stage: Equatable {
        case signedOut
        /// Looking which channels the account has.
        case checking
        case connect(waiting: Bool)
        case reconnect(waiting: Bool)
        /// Why nothing can go from here.
        case blocked(String)
        case ready
    }
    struct Channel: Equatable, Identifiable {
        var id: String
        var name: String
    }

    /// The recording.
    var id: String
    var name: String
    var stage = Stage.ready
    /// The channels that can take an upload.
    var channels: [Channel] = []
    var channelID = ""
    var title: String
    var description = ""
    /// Private unless the person chose otherwise before.
    var unlisted = false
    /// The last answer; nil until there has been one.
    var madeForKids: Bool? = nil
    /// Only the edited video goes.
    var edited = false
    /// The video that was there has been deleted.
    var deleted = false
    /// Why the last try did not finish.
    var problem: String? = nil
}

/// What the card hands back.
struct RoomYouTubeForm: Equatable {
    var title: String
    var description: String
    var unlisted: Bool
    var madeForKids: Bool?
    var channelID: String

    /// Why it cannot go yet, said when Upload is pressed.
    var missing: String? {
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Give the video a title." }
        if madeForKids == nil { return "Say whether it is made for kids. YouTube asks for every video." }
        return nil
    }
}

struct RoomYouTubeActions {
    /// The card of one recording; with no channel connected, connecting starts at once.
    var open: (String) -> Void = { _ in }
    var close: () -> Void = {}
    var connect: () -> Void = {}
    var signIn: () -> Void = {}
    var upload: (RoomYouTubeForm) -> Void = { _ in }
    /// Asks first.
    var stop: (String) -> Void = { _ in }
    var copyLink: (String) -> Void = { _ in }
    var openVideo: (String) -> Void = { _ in }
}

enum RoomYouTubeRules {
    static let editedLine = "Your edited video goes. What you removed or hid stays on this Mac."

    static func stopQuestion(_ name: String) -> RoomDeleteQuestion {
        RoomDeleteQuestion(title: "Stop the upload?",
                           text: "\u{201C}\(name)\u{201D} will not be on YouTube. You can upload it again, from the start.",
                           button: "Stop", keep: "Keep uploading")
    }
}
