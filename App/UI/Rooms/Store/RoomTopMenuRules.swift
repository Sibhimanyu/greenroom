//
//  RoomTopMenuRules.swift
//  Greenroom Rooms
//
//  The Room menu in the menu bar, row by row: what each says a press does now, the key that works for it, and
//  whether a press would do anything. Its order and groups are `RoomKey`'s, which Settings lists too. Pure.
//

import Foundation

/// A key as a menu shows it: the character, with Carbon's modifier mask.
struct RoomMenuKey: Equatable {
    var character: String
    var modifiers: UInt32
}

struct RoomMenuRow: Equatable {
    /// What a press presses; nil for a line, and for the row that opens the clips.
    var key: RoomKey?
    var title = ""
    var shown: RoomMenuKey?
    /// The Command key beside a shown Control-Option one: it works too while Rooms is in front, unseen.
    var twin: RoomMenuKey?
    var enabled = false
    var rows: [RoomMenuRow] = []
    var isLine = false

    static let line = RoomMenuRow(isLine: true)
}

/// What the menu knows of the keys that work anywhere (`RoomShortcuts`).
struct RoomMenuKeys: Equatable {
    var map: [RoomKey: RoomShortcut] = [:]
    var off: [RoomKey: String] = [:]
    /// The switch is on and VoiceOver is not running.
    var anywhere = true

    /// The Control-Option key while it works.
    func working(_ key: RoomKey) -> RoomShortcut? { anywhere && off[key] == nil ? map[key] : nil }
}

enum RoomTopMenuRules {
    static let clips = "Save a Clip"

    /// The menu's parts, a line between each.
    static let groups: [[RoomKey]] = [[.record, .clip1, .clip2, .clip3, .clip4, .clip5, .mark], [.mute, .camera], [.share, .draw],
                                      [.faces, .participants, .gallery, .chat, .reactions],
                                      [.letIn, .nextQuestion, .joinCard], [.end]]

    /// What a press does now; with no room, what it does at first.
    static func title(_ key: RoomKey, in model: RoomModel?) -> String {
        guard let m = model else { return key.title }
        switch key {
        case .record:
            if m.countdown != nil { return "Cancel Countdown" }
            return m.isRecording ? "Stop Recording\u{2026}" : key.title
        case .mute: return m.micOn ? "Mute" : "Unmute"
        case .camera: return m.cameraOn ? "Turn Camera Off" : "Turn Camera On"
        case .share: return m.iAmSharing ? (m.screenUnseen ? "Remove Screen" : "Stop Sharing") : key.title
        case .draw: return m.drawing != nil ? "Stop Drawing" : key.title
        case .faces:
            if m.facesIsOut { return "Hide Faces" }
            // Greyed: the row itself says what it waits for.
            if m.offersFaces || m.boardUp { return key.title }
            return m.iAmSharing ? "Show Faces (when someone joins)" : "Show Faces (while you share)"
        case .participants: return m.shows(.people) ? "Hide Participants" : key.title
        case .chat: return m.shows(.chat) ? "Hide Chat" : key.title
        case .gallery:
            if m.galleryIsOut { return "Hide Gallery" }
            return m.offersGallery ? key.title : "Show Gallery (when someone joins)"
        case .reactions: return m.showsReactions ? "Hide Reactions" : key.title
        case .letIn: return m.knocks.first { $0.helper == nil && !$0.lettingIn }.map { "Let In \($0.name)" } ?? key.title
        case .joinCard: return m.audience?.joinCard == true ? "Hide Join Card" : key.title
        case .clip1, .clip2, .clip3, .clip4, .clip5, .mark, .nextQuestion, .end: return key.title
        }
    }

    /// `blocked`: a question is waiting for its answer, so no key acts.
    static func rows(_ model: RoomModel?, keys: RoomMenuKeys, blocked: Bool = false) -> [RoomMenuRow] {
        func row(_ key: RoomKey, titled: String? = nil) -> RoomMenuRow {
            let anywhere = keys.working(key).flatMap { menuKey($0.keyCode, $0.modifiers) }
            let front = RoomShortcutRules.inFront(key).flatMap { menuKey($0.keyCode, $0.modifiers) }
            var row = RoomMenuRow(key: key, title: titled ?? title(key, in: model))
            row.shown = anywhere ?? front
            row.twin = anywhere == nil ? nil : front
            row.enabled = !blocked && model.map { RoomKeyRules.press(key, in: $0, actions: RoomActions()) != nil } == true
            return row
        }
        var out: [RoomMenuRow] = []
        for group in groups {
            var part: [RoomMenuRow] = []
            for key in group {
                switch key {
                case .clip1:
                    let choices = [row(.clip1, titled: "Last Minute"), row(.clip2, titled: "Last 2 Minutes"),
                                   row(.clip3, titled: "Last 3 Minutes"), row(.clip4, titled: "Last 4 Minutes"),
                                   row(.clip5, titled: "Last 5 Minutes")]
                    part.append(RoomMenuRow(title: clips, enabled: choices.contains(where: \.enabled), rows: choices))
                case .clip2, .clip3, .clip4, .clip5: continue
                // Only with Questions on.
                case .nextQuestion where model?.room.questionsOn != true: continue
                // Only while a press would put it up, or take it off.
                case .joinCard where model?.audience?.joinCard == nil: continue
                default: part.append(row(key))
                }
            }
            if !out.isEmpty && !part.isEmpty { out.append(.line) }
            out += part
        }
        return out
    }

    /// nil for a key a menu cannot draw (function keys, the number pad).
    static func menuKey(_ keyCode: UInt32, _ modifiers: UInt32) -> RoomMenuKey? {
        guard let name = KeyCombo(keyCode: keyCode, modifiers: modifiers).menuKey else { return nil }
        let drawn = ["space": " ", "return": "\r", "tab": "\t", "escape": "\u{1B}", "left": "\u{F702}",
                     "right": "\u{F703}", "up": "\u{F700}", "down": "\u{F701}"]
        return RoomMenuKey(character: drawn[name] ?? name, modifiers: modifiers)
    }
}

extension RoomModel {
    fileprivate var showsReactions: Bool { isOut(.reactions) || (!iAmSharing && card == .reactions) }
    /// A press of the panel's key would put it away.
    fileprivate func shows(_ button: RoomPillButton) -> Bool {
        isOut(button.tab.panel) || (!iAmSharing && panelShows(button.tab))
    }
}

/// One press must never act twice: the system-wide key and the menu\u{2019}s could both hear it.
struct RoomKeyOnce {
    enum Source { case anywhere, menu }
    private var last: (key: RoomKey, source: Source, at: TimeInterval)?

    /// False for the same key from the other source within a moment.
    mutating func take(_ key: RoomKey, from source: Source, at time: TimeInterval) -> Bool {
        if let last, last.key == key, last.source != source, time - last.at < 0.5 { return false }
        last = (key, source, time)
        return true
    }
}
