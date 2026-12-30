//
//  LabAnnounce.swift
//
//  What VoiceOver is told when something changes that is only seen: a mark, a machine that stops answering, the recording
//  starting or stopping. The words are pure; `post` sends them.
//
import AppKit

enum LabAnnounce {
    /// The words for a change of the recording's state. nil: nothing to say.
    static func recording(from old: LabTakeState, to new: LabTakeState) -> String? {
        switch (old, new) {
        case (.paused, .recording): return "Recording resumed"
        case (.starting, .recording), (.idle, .recording): return "Recording started"
        case (.recording, .paused): return "Recording paused"
        case (.recording, .saving), (.paused, .saving): return "Recording stopped"
        default: return nil
        }
    }

    static func notResponding(_ machine: String, inputPaused: Bool) -> String {
        "\(machine) isn\u{2019}t responding" + (inputPaused ? ". Input paused." : "")
    }

    static let markRemoved = "Mark removed"

    /// `polite`: waits for what VoiceOver is saying (Skydive's thoughts, which come often).
    @MainActor static func post(_ text: String, polite: Bool = false) {
        guard let app = NSApp else { return }
        NSAccessibility.post(element: app.keyWindow ?? app.mainWindow ?? app as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: (polite ? NSAccessibilityPriorityLevel.medium : .high).rawValue])
    }
}
