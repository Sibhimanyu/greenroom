//
//  LabKeyMapping.swift
//
//  `LabChord` (the shortcut table, pure) as SwiftUI's own types, so the menu, the toolbar and the tiles all take their keys
//  from `LabShortcutRules` and none spells a key twice.
//
import SwiftUI

extension LabKey {
    var keyEquivalent: KeyEquivalent {
        switch self {
        case .character(let c): return KeyEquivalent(Character(c))
        case .rightArrow: return .rightArrow
        case .leftArrow: return .leftArrow
        case .upArrow: return .upArrow
        case .downArrow: return .downArrow
        case .space: return .space
        case .escape: return .escape
        }
    }
}

extension LabModifiers {
    var eventModifiers: EventModifiers {
        var m: EventModifiers = []
        if contains(.command) { m.insert(.command) }
        if contains(.shift) { m.insert(.shift) }
        if contains(.option) { m.insert(.option) }
        if contains(.control) { m.insert(.control) }
        return m
    }
}

extension LabCommand {
    /// nil for a command with no key, and for held keys (push to talk is the room's own key handling).
    var keyboardShortcut: KeyboardShortcut? {
        guard let chord, !isHold else { return nil }
        return KeyboardShortcut(chord.labKey.keyEquivalent, modifiers: chord.modifiers.eventModifiers)
    }

    /// The shortcut only when it is a real menu key (⌘ in it): bare keys (M, D) are the room's own and must not steal typing.
    var menuShortcut: KeyboardShortcut? { isMenuKey ? keyboardShortcut : nil }

    /// "  ⌘R" style hint appended to a title where the key cannot be a menu key equivalent.
    var keyHint: String { chord.map { "  " + $0.display } ?? "" }
}
