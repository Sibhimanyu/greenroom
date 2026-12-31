//
//  ChatMessage.swift
//  Greenroom
//
//  One message of the meeting's chat, its file and what it answers, and what the composer holds. `ZoomChatBridge`
//  makes them.
//

import Foundation
import SwiftUI

/// Where a file has got to. Receiving is deliberately not automatic: the SDK
/// hands over a `ZoomSDKFileReceiver` and waits for `startReceive(path)`, so
/// nothing a pupil sends reaches the teacher's disk until the teacher says so.
enum ChatAttachmentState: Equatable {
    /// Arrived, waiting for the teacher to accept it.
    case offered
    case receiving(Int)
    case sending(Int)
    case saved(URL)
    case sent
    case failed(String)

    var isBusy: Bool {
        switch self {
        case .receiving, .sending: return true
        default: return false
        }
    }
    var percent: Int {
        switch self {
        case .receiving(let value), .sending(let value): return value
        case .saved, .sent: return 100
        default: return 0
        }
    }
}

struct ChatAttachment: Equatable {
    var name: String
    var sizeBytes: Int
    var state: ChatAttachmentState
    /// The file you chose to send, so the recording can show your own picture (studio-recording R149.5).
    var localCopy: URL? = nil

    /// The file on this Mac, once it has gone or come in full.
    var finishedFile: URL? {
        switch state {
        case .saved(let url): return url
        case .sent: return localCopy
        default: return nil
        }
    }

    /// Only what AppKit can actually draw a thumbnail of. Anything else is
    /// shown as a file row, which is honest rather than a broken image well.
    var isImage: Bool {
        ["png", "jpg", "jpeg", "gif", "heic", "heif", "tiff", "bmp", "webp"]
            .contains((name as NSString).pathExtension.lowercased())
    }

    var sizeLabel: String {
        ByteCountFormatter.string(fromByteCount: Int64(sizeBytes), countStyle: .file)
    }

    /// The saved file, once there is one.
    var url: URL? {
        if case .saved(let url) = state { return url }
        return nil
    }
}

/// The message a reply is answering, resolved for display.
struct ChatQuote: Equatable {
    /// "You" for your own; empty when what it answers can't be shown (`snippet` then says so).
    var sender: String
    var snippet: String
    /// The message answered, when it is one of this meeting's.
    var answeredID: String? = nil
    /// It went to everyone, so it may be quoted on.
    var open = false

    var words: String { sender.isEmpty ? snippet : "\(sender): \(snippet)" }
}

struct ChatMessage: Identifiable {
    let id: String
    let senderName: String
    var content: String
    let isOutgoing: Bool
    let timestamp: Date
    var attachment: ChatAttachment?
    var quote: ChatQuote?
    /// Nil when the message went to everyone. Set to the recipient's name for
    /// a private one, because "did the whole class see that" is a question a
    /// teacher needs answered at a glance.
    var privateTo: String?
    /// The message this one replies to, when the SDK reported a thread.
    var threadID: String?
    /// The sender's Zoom user ID, which keys their profile photo. 0 when the
    /// SDK did not say.
    var senderUserID: UInt32 = 0
    /// For a private message, the person on the other side (the sender when it
    /// came to you, the receiver when you sent it). A reply goes back to them.
    var privatePartnerID: UInt32 = 0
    /// Zoom's type is `To_All`. False for a panelist-only or waiting-room chat: shown in the meeting window's chat,
    /// but never on the recording (`ChatIntakeRules.isPrivateForRecording`).
    var toEveryone = true
    /// The recording's reading of "private".
    var isPrivateForRecording: Bool { ChatIntakeRules.isPrivateForRecording(privateTo: privateTo, toEveryone: toEveryone) }

    var isFile: Bool { attachment != nil }
    /// `content` without the quoted line an answer may carry.
    var shown: String? = nil
    var words: String { shown ?? content }

    /// The photo, when there is one, comes from `ParticipantAvatarStore`
    /// (`ZoomSDKUserInfo.getAvatarPath`); these two are the fallback for
    /// anyone without a picture set, which is also what a real client shows.
    var initials: String { AvatarStyle.initials(for: senderName) }

    /// Stable per-person colour, derived from the name so the same person
    /// always gets the same swatch across sessions.
    var avatarColor: SwiftUI.Color { AvatarStyle.color(for: senderName) }
}

/// What is being typed in the chat composer, kept apart from the view so it survives the chat moving
/// between the side panel, a popped-out window and the Bar's chat (side-panels R4).
@MainActor
final class ChatComposerState: ObservableObject {
    @Published var draft = ""
    @Published var replyingTo: ChatMessage?
    func clear() { draft = ""; replyingTo = nil }
}
