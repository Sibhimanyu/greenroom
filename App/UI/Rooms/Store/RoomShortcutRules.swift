//
//  RoomShortcutRules.swift
//  Greenroom Rooms
//
//  The keys that work anywhere while a room is open: what each is at first, and which combinations can be taken.
//  Control-Option and one letter, under the left hand: the everyday app owns Control-Option-Command. Pure.
//

import Carbon.HIToolbox
import Foundation

/// One key with its modifiers (Carbon's mask), and how it is written and said.
struct RoomShortcut: Codable, Hashable {
    var keyCode: UInt32
    var modifiers: UInt32
    var glyphs: String
    var spoken: String

    init(keyCode: UInt32, modifiers: UInt32) {
        let combo = KeyCombo(keyCode: keyCode, modifiers: modifiers)
        self.keyCode = combo.keyCode
        self.modifiers = combo.modifiers
        glyphs = combo.glyphs
        spoken = combo.spokenName
    }
}

enum RoomShortcutRules {
    enum Answer: Equatable {
        case accept(RoomShortcut)
        /// Delete: no key for this action.
        case clear
        /// Esc: leave it as it was.
        case cancel
        /// The line to show; the field goes on listening.
        case reject(String)
    }

    static func usual(_ key: RoomKey) -> RoomShortcut {
        let code: Int
        switch key {
        case .record: code = kVK_ANSI_R
        case .mute: code = kVK_ANSI_D
        case .camera: code = kVK_ANSI_E
        case .share: code = kVK_ANSI_S
        case .faces: code = kVK_ANSI_F
        case .participants: code = kVK_ANSI_A
        case .gallery: code = kVK_ANSI_V
        case .chat: code = kVK_ANSI_C
        case .reactions: code = kVK_ANSI_X
        case .clip1: code = kVK_ANSI_1
        case .clip2: code = kVK_ANSI_2
        case .clip3: code = kVK_ANSI_3
        case .clip4: code = kVK_ANSI_4
        case .clip5: code = kVK_ANSI_5
        case .mark: code = kVK_ANSI_B
        case .draw: code = kVK_ANSI_W
        case .letIn: code = kVK_ANSI_G
        case .nextQuestion: code = kVK_ANSI_Q
        case .joinCard: code = kVK_ANSI_H
        case .end: code = kVK_ANSI_Z
        }
        return RoomShortcut(keyCode: UInt32(code), modifiers: KeyCombo.control | KeyCombo.option)
    }

    /// What one press in a key's field means. `map` is what every action has now.
    static func judge(keyCode: UInt32, modifiers: UInt32, for key: RoomKey, in map: [RoomKey: RoomShortcut]) -> Answer {
        let combo = KeyCombo(keyCode: keyCode, modifiers: modifiers)
        if combo.modifiers == 0 {
            if keyCode == UInt32(kVK_Escape) { return .cancel }
            if keyCode == UInt32(kVK_Delete) || keyCode == UInt32(kVK_ForwardDelete) { return .clear }
        }
        guard combo.hasChordModifier else { return .reject("Hold \u{2303}, \u{2325} or \u{2318} with the key.") }
        if let other = RoomKey.allCases.first(where: { $0 != key && map[$0].map { same($0, combo) } == true }) {
            return .reject("\(combo.glyphs) is already \u{201C}\(other.title)\u{201D}.")
        }
        if let front = RoomKey.allCases.first(where: { inFront($0) == combo }) {
            return .reject("\(combo.glyphs) is \u{201C}\(front.title)\u{201D} while Rooms is in front. Try another.")
        }
        if systemOwns(combo) { return .reject("macOS uses \(combo.glyphs). Try another.") }
        return .accept(RoomShortcut(keyCode: combo.keyCode, modifiers: combo.modifiers))
    }

    private static func same(_ shortcut: RoomShortcut, _ combo: KeyCombo) -> Bool {
        shortcut.keyCode == combo.keyCode && shortcut.modifiers == combo.modifiers
    }

    /// The Command key `RoomKeyCommands` gives this action while Rooms is in front.
    static func inFront(_ key: RoomKey) -> KeyCombo? {
        guard key.hasCommandKey else { return nil }
        let codes: [Character: Int] = ["r": kVK_ANSI_R, "d": kVK_ANSI_D, "e": kVK_ANSI_E, "s": kVK_ANSI_S,
                                       "l": kVK_ANSI_L, "b": kVK_ANSI_B]
        guard let code = key.letter.map({ codes[$0] }) ?? kVK_RightArrow else { return nil }
        return KeyCombo(keyCode: UInt32(code), modifiers: KeyCombo.command | (key.shift ? KeyCombo.shift : 0))
    }

    /// The everyday app's list of taken combinations, and the ones macOS answers before any app.
    private static func systemOwns(_ combo: KeyCombo) -> Bool {
        if ReservedShortcuts.reason(for: combo) != nil { return true }
        let command = KeyCombo.command, control = KeyCombo.control, option = KeyCombo.option, shift = KeyCombo.shift
        let arrows = [kVK_LeftArrow, kVK_RightArrow, kVK_UpArrow, kVK_DownArrow]
        let taken: [(Int, UInt32)] = arrows.map { ($0, control) } + [
            (kVK_Space, control), (kVK_Space, control | option), (kVK_Space, control | command), (kVK_Space, command | option),
            (kVK_ANSI_Q, control | command), (kVK_ANSI_Q, command | shift), (kVK_ANSI_F, control | command),
            (kVK_ANSI_3, command | shift), (kVK_ANSI_4, command | shift), (kVK_ANSI_5, command | shift),
            (kVK_F5, command), (kVK_F5, command | option),
        ]
        return taken.contains { UInt32($0.0) == combo.keyCode && $0.1 == combo.modifiers }
    }
}

/// Another app, as far as these rules care.
struct RoomNeighbourApp: Hashable {
    var bundleID: String
    var name: String
}

/// Apps that already use Control-Option keys: ours step aside for them. Nothing is ever taken exclusively.
enum RoomShortcutNeighbours {
    /// A JetBrains app uses Control-Option keys of its own, but only while it is the app in front.
    static func keepsItsKeysInFront(_ app: RoomNeighbourApp) -> Bool {
        app.bundleID.hasPrefix("com.jetbrains.") || app.bundleID.hasPrefix("com.google.android.stu")   // Google\u{2019}s editor for Android
    }

    /// Window movers, which hold their keys as long as they run.
    private static let movers: [(name: String, ids: Set<String>)] = [
        ("Rectangle", ["com.knollsoft.Rectangle", "com.knollsoft.Hookshot"]),
        ("Magnet", ["com.crowdcafe.windowmagnet"]),
    ]
    /// Their usual Control-Option keys.
    private static let moverKeys: Set<Int> = [kVK_ANSI_D, kVK_ANSI_F, kVK_ANSI_G, kVK_ANSI_E, kVK_ANSI_T,
                                              kVK_ANSI_C, kVK_ANSI_U, kVK_ANSI_I, kVK_ANSI_J, kVK_ANSI_K]

    /// Which of `map` are not ours to have now, each with the words its row in Settings shows.
    static func off(_ map: [RoomKey: RoomShortcut], front: RoomNeighbourApp?, running: [RoomNeighbourApp]) -> [RoomKey: String] {
        if let front, keepsItsKeysInFront(front) { return map.mapValues { _ in "Off while \(front.name) is in front" } }
        guard let mover = movers.first(where: { mover in running.contains { mover.ids.contains($0.bundleID) } }) else { return [:] }
        return map.filter { $0.value.modifiers == KeyCombo.control | KeyCombo.option && moverKeys.contains(Int($0.value.keyCode)) }
            .mapValues { _ in "Used by \(mover.name)" }
    }

    /// Wispr Flow can listen while Control-Option is held: ours stay, and Settings says so.
    static func wisprRuns(_ running: [RoomNeighbourApp]) -> Bool {
        running.contains { $0.bundleID == "com.electron.wispr-flow" }
    }
}

extension RoomAskFirst {
    /// The share key\u{2019}s question. Return is Cancel: a key never shows your screen by itself.
    static func shareScreen(_ name: String?) -> RoomPrompt {
        RoomPrompt(title: "Share your screen?",
                   text: "Everyone in the room will see \(name ?? "your screen").",
                   presses: [RoomPress("Share screen", .other), RoomPress("Choose what to share", .other),
                             RoomPress(RoomPrompt.cancel, .wayOut)])
    }
}
