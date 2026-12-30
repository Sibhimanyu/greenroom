//
//  KeyCombo.swift
//  Greenroom
//
//  A key with its modifiers, how it is written, and the combinations no app may take. On its own, apart from the
//  everyday app's actions (ShortcutModel.swift), so Rooms' keys can use it too. No AppKit.
//
import Foundation
import Carbon.HIToolbox

// MARK: - A key combination

/// A key plus modifiers. Modifiers are Carbon's mask (cmdKey | optionKey |
/// controlKey | shiftKey), which is what RegisterEventHotKey takes.
struct KeyCombo: Codable, Hashable {
    var keyCode: UInt32
    var modifiers: UInt32

    static let command = UInt32(cmdKey)
    static let option = UInt32(optionKey)
    static let control = UInt32(controlKey)
    static let shift = UInt32(shiftKey)
    private static let mask = command | option | control | shift

    init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers & Self.mask
    }

    /// Control + Option + Command + a key: the family every default uses.
    /// Option + Command and Option + Shift clash with apps (Safari's reload,
    /// Save All, editors) and with typing (Option + Shift + P types a character),
    /// and a global hotkey swallows the key before the app sees it. Adding
    /// Control leaves almost nothing for another app to own.
    static func controlOptionCommand(_ keyCode: Int) -> KeyCombo {
        KeyCombo(keyCode: UInt32(keyCode), modifiers: control | option | command)
    }

    /// NSEvent.ModifierFlags.rawValue to Carbon's mask, without importing AppKit
    /// (shift 1<<17, control 1<<18, option 1<<19, command 1<<20).
    static func carbonModifiers(cocoaFlags raw: UInt) -> UInt32 {
        var m: UInt32 = 0
        if raw & (1 << 17) != 0 { m |= shift }
        if raw & (1 << 18) != 0 { m |= control }
        if raw & (1 << 19) != 0 { m |= option }
        if raw & (1 << 20) != 0 { m |= command }
        return m
    }

    /// At least one of Command, Control or Option. Shift alone, or nothing, is a
    /// key anyone types by accident, and a global hotkey would swallow it.
    var hasChordModifier: Bool { modifiers & (Self.command | Self.control | Self.option) != 0 }

    // MARK: Writing it

    /// The modifiers in the order macOS menus write them: \u{2303}\u{2325}\u{21E7}\u{2318}.
    var modifierGlyphs: String {
        var s = ""
        if modifiers & Self.control != 0 { s += "\u{2303}" }
        if modifiers & Self.option != 0 { s += "\u{2325}" }
        if modifiers & Self.shift != 0 { s += "\u{21E7}" }
        if modifiers & Self.command != 0 { s += "\u{2318}" }
        return s
    }

    /// "\u{2325}\u{2318}G".
    var glyphs: String { modifierGlyphs + Self.keyName(keyCode) }

    /// For VoiceOver: "Option Command G". Control, Option, Shift, Command.
    var spokenName: String {
        var parts: [String] = []
        if modifiers & Self.control != 0 { parts.append("Control") }
        if modifiers & Self.option != 0 { parts.append("Option") }
        if modifiers & Self.shift != 0 { parts.append("Shift") }
        if modifiers & Self.command != 0 { parts.append("Command") }
        parts.append(Self.spokenKeyName(keyCode))
        return parts.joined(separator: " ")
    }

    // MARK: Key names (US ANSI layout; key codes are positions, not letters)

    private static let names: [UInt32: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
        11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T",
        18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7",
        27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P",
        36: "\u{21A9}", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",",
        44: "/", 45: "N", 46: "M", 47: ".", 48: "\u{21E5}", 49: "Space", 50: "`",
        51: "\u{232B}", 53: "\u{238B}", 114: "Help", 115: "\u{2196}", 116: "\u{21DE}",
        117: "\u{2326}", 119: "\u{2198}", 121: "\u{21DF}",
        123: "\u{2190}", 124: "\u{2192}", 125: "\u{2193}", 126: "\u{2191}",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15",
        106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
        82: "Num 0", 83: "Num 1", 84: "Num 2", 85: "Num 3", 86: "Num 4", 87: "Num 5",
        88: "Num 6", 89: "Num 7", 91: "Num 8", 92: "Num 9",
    ]

    private static let spoken: [UInt32: String] = [
        24: "Equals", 27: "Minus", 30: "Right Bracket", 33: "Left Bracket", 39: "Quote",
        41: "Semicolon", 42: "Backslash", 43: "Comma", 44: "Slash", 47: "Period", 50: "Grave",
        36: "Return", 48: "Tab", 51: "Delete", 53: "Escape", 117: "Forward Delete",
        115: "Home", 116: "Page Up", 119: "End", 121: "Page Down",
        123: "Left Arrow", 124: "Right Arrow", 125: "Down Arrow", 126: "Up Arrow",
    ]

    static func keyName(_ keyCode: UInt32) -> String { names[keyCode] ?? "Key \(keyCode)" }
    static func spokenKeyName(_ keyCode: UInt32) -> String { spoken[keyCode] ?? keyName(keyCode) }

    /// What a menu item needs to show this key: one character, or a named key
    /// ("space", "return", "tab", "escape", "left", "right", "up", "down").
    /// nil when a menu cannot draw it (function keys, keypad, Home...).
    var menuKey: String? {
        switch keyCode {
        case 49: return "space"
        case 36: return "return"
        case 48: return "tab"
        case 53: return "escape"
        case 123: return "left"
        case 124: return "right"
        case 125: return "down"
        case 126: return "up"
        default:
            guard let name = Self.names[keyCode], name.count == 1, name.unicodeScalars.first!.isASCII else { return nil }
            return name.lowercased()
        }
    }
}

// MARK: - Refused combinations

/// Combinations that cannot be bound, because the system or every app owns them.
/// A global hotkey is swallowed before the focused app sees it, so binding
/// Command-C would break copy everywhere.
enum ReservedShortcuts {

    private struct Entry { let keyCode: Int; let modifiers: UInt32; let reason: String }

    private static let cmd = KeyCombo.command, opt = KeyCombo.option, shift = KeyCombo.shift

    private static let entries: [Entry] = [
        Entry(keyCode: kVK_ANSI_Q, modifiers: cmd, reason: "\u{2318}Q quits the frontmost app."),
        Entry(keyCode: kVK_ANSI_W, modifiers: cmd, reason: "\u{2318}W closes the frontmost window."),
        Entry(keyCode: kVK_Tab, modifiers: cmd, reason: "\u{2318}Tab switches apps."),
        Entry(keyCode: kVK_Tab, modifiers: cmd | shift, reason: "\u{21E7}\u{2318}Tab switches apps."),
        Entry(keyCode: kVK_Space, modifiers: cmd, reason: "\u{2318}Space opens Spotlight."),
        Entry(keyCode: kVK_Escape, modifiers: cmd | opt, reason: "\u{2325}\u{2318}Esc opens Force Quit."),
        Entry(keyCode: kVK_ANSI_D, modifiers: cmd | opt, reason: "\u{2325}\u{2318}D shows or hides the Dock."),
        Entry(keyCode: kVK_ANSI_H, modifiers: cmd | opt, reason: "\u{2325}\u{2318}H hides every other app."),
        Entry(keyCode: kVK_ANSI_H, modifiers: cmd, reason: "\u{2318}H hides the frontmost app."),
        Entry(keyCode: kVK_ANSI_M, modifiers: cmd, reason: "\u{2318}M minimises the frontmost window."),
        Entry(keyCode: kVK_ANSI_M, modifiers: cmd | opt, reason: "\u{2325}\u{2318}M minimises every window of the app."),
        Entry(keyCode: kVK_ANSI_Grave, modifiers: cmd, reason: "\u{2318}` switches windows within an app."),
        Entry(keyCode: kVK_ANSI_Comma, modifiers: cmd, reason: "\u{2318}, opens an app's settings."),
        // The editing commands every app answers to.
        Entry(keyCode: kVK_ANSI_C, modifiers: cmd, reason: "\u{2318}C is Copy in every app."),
        Entry(keyCode: kVK_ANSI_V, modifiers: cmd, reason: "\u{2318}V is Paste in every app."),
        Entry(keyCode: kVK_ANSI_X, modifiers: cmd, reason: "\u{2318}X is Cut in every app."),
        Entry(keyCode: kVK_ANSI_A, modifiers: cmd, reason: "\u{2318}A is Select All in every app."),
        Entry(keyCode: kVK_ANSI_Z, modifiers: cmd, reason: "\u{2318}Z is Undo in every app."),
        Entry(keyCode: kVK_ANSI_Z, modifiers: cmd | shift, reason: "\u{21E7}\u{2318}Z is Redo in every app."),
        Entry(keyCode: kVK_ANSI_S, modifiers: cmd, reason: "\u{2318}S is Save in every app."),
        // Known clashes with other apps, refused so they cannot be recorded by accident.
        Entry(keyCode: kVK_ANSI_R, modifiers: cmd | opt, reason: "\u{2325}\u{2318}R makes Safari reload the page from the server."),
        Entry(keyCode: kVK_ANSI_S, modifiers: cmd | opt, reason: "\u{2325}\u{2318}S is Save All in many apps."),
        Entry(keyCode: kVK_ANSI_I, modifiers: cmd | opt, reason: "\u{2325}\u{2318}I opens the web inspector in Safari and Chrome."),
        Entry(keyCode: kVK_ANSI_J, modifiers: cmd | opt, reason: "\u{2325}\u{2318}J opens Chrome's JavaScript console."),
        Entry(keyCode: kVK_ANSI_F, modifiers: cmd | opt, reason: "\u{2325}\u{2318}F is Find and Replace in many apps."),
        Entry(keyCode: kVK_ANSI_N, modifiers: cmd | opt, reason: "\u{2325}\u{2318}N is New Smart Folder or a new window in many apps."),
        // Greenroom's own View menu command, which a global hotkey would swallow.
        Entry(keyCode: kVK_ANSI_B, modifiers: cmd, reason: "\u{2318}B shows and hides Greenroom's Sessions sidebar."),
    ]

    /// Why this combination cannot be used, or nil when it is free to bind.
    static func reason(for combo: KeyCombo) -> String? {
        entries.first { UInt32($0.keyCode) == combo.keyCode && $0.modifiers == combo.modifiers }?.reason
    }
}
