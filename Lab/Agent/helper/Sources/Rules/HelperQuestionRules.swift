//
//  HelperQuestionRules.swift
//
//  What Lab does that macOS would ask the person about (PROTOCOL.md 6.19), and that no command may therefore do before
//  the question has been answered. A session never brings one up: the set-up window raises them, and what was not
//  raised or not allowed is refused in words. Pure; the callers read what macOS says without making it ask.
//
import Foundation

enum QuestionRules {
    /// `NSPasteboard.accessBehavior`, macOS 15.4 on. Reading asks the person every time unless it always may.
    enum Pasteboard { case asks, alwaysAllow, alwaysDeny }

    static func readClipboard(_ pasteboard: Pasteboard) -> ControlFailure? {
        pasteboard == .alwaysAllow ? nil : ControlFailure("permission", "macOS would ask the tester first. On that Mac, set Greenroom Lab Helper to Allow under System Settings \u{2192} Privacy & Security \u{2192} Paste from Other Apps.")
    }

    /// `AEDeterminePermissionToAutomateTarget` without asking: -1744 it would ask, -1743 the person said no.
    static func logOut(_ status: Int32) -> ControlFailure? {
        switch status {
        case -1744: ControlFailure("permission", "macOS has not asked about logging out yet. Open Greenroom Lab on that Mac.")
        case -1743: ControlFailure("permission", "Logging out is not allowed on that Mac. Turn it on under System Settings \u{2192} Privacy & Security \u{2192} Automation.")
        default: nil
        }
    }

    /// macOS has no way to ask whether the Downloads folder may be read, so the set-up's reading of it is remembered.
    static func downloads(asked: Bool) -> ControlFailure? {
        asked ? nil : ControlFailure("permission", "macOS has not asked about the Downloads folder yet. Open Greenroom Lab on that Mac.")
    }
}
