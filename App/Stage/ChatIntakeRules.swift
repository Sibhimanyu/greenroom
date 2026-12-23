//
//  ChatIntakeRules.swift
//  Greenroom
//
//  The pure rules for chats arriving from Zoom, before they reach the recording's chat overlay.
//  A chat that passes `OverlayRules.admit` goes straight on the overlay; nothing waits for anyone.
//  This file holds the one de-dup rule (the chat list in `ZoomChatBridge` applies it; nothing
//  downstream de-dups again) and the "which messages are new" cut the coordinator forwards from.
//  Foundation only; the tests compile this file as it is.
//

import Foundation

enum ChatIntakeRules {

    /// Whether the recording (overlay and take) must treat a message as private. Only `ZoomSDKChatMessageType_To_All`
    /// is for everyone (`toEveryone`); a panelist-only or waiting-room chat counts as private here, though the meeting
    /// window's chat still shows it.
    static func isPrivateForRecording(privateTo: String?, toEveryone: Bool) -> Bool { privateTo != nil || !toEveryone }

    /// A message is a repeat only when it carries a real id that is already in the list. An empty id says
    /// nothing about which message it is, so it is never a repeat: dropping on it would lose every chat
    /// after the first.
    static func isRepeat(id: String, known: some Sequence<String>) -> Bool {
        guard !id.isEmpty else { return false }
        return known.contains(id)
    }

    /// The id a message is kept under: Zoom's, or a fresh one when Zoom sent none, so every message is distinct
    /// downstream (the overlay and the take's timeline both key on it).
    static func effectiveID(_ id: String, fresh: () -> String = { UUID().uuidString }) -> String {
        id.isEmpty ? "local-" + fresh() : id
    }

    /// Why a chat did not go on the overlay, or nil when it did (`OverlayRules.admit` is the rule itself).
    static func rejection(content: String, isPrivate: Bool) -> String? {
        if isPrivate { return "private message" }
        return OverlayRules.admit(content: content, isPrivate: false) == nil ? "no words" : nil
    }

    /// The part of the chat list not yet forwarded: the list only grows within a meeting, so what is new is
    /// the tail past `forwarded`. A list shorter than that (a new meeting emptied it) starts over from 0.
    static func newRange(total: Int, forwarded: Int) -> Range<Int> {
        let start = forwarded <= total ? max(0, forwarded) : 0
        return start..<max(start, total)
    }

    /// R149.6: whether a file goes on the recording's chat now: to everyone only; yours once it has been sent (a send
    /// that fails reaches nobody), another's as soon as it is offered.
    static func showsFile(isPrivate: Bool, isOutgoing: Bool, finished: Bool) -> Bool { !isPrivate && (!isOutgoing || finished) }

    /// One log line for a received chat: ids, kinds and sizes only, never the words (privacy).
    static func receiptLine(id: String, isPrivate: Bool, fromMe: Bool, repeated: Bool, length: Int) -> String {
        "Chat in: id \(id.isEmpty ? "empty" : id), \(isPrivate ? "private" : "to everyone"), \(fromMe ? "from me" : "from others"), \(length) characters\(repeated ? ", dropped as a repeat" : "")."
    }
}
