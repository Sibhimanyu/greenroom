//
//  LabOverlayRules.swift
//
//  The tester's screen is what is being studied, so what floats over it stays only while it is wanted (docs/specs/lab-machines.md,
//  "Over the picture"). `LabOverlayRules` is the pure rule; `LabOverlayVisibility` is its 3 s clock for one machine window.
//
import SwiftUI

enum LabOverlayRules {
    /// How long the controls stay after the last thing that brought them up.
    static let idle: TimeInterval = 3

    /// `awake`: within `idle` of the window opening, the mouse moving over the picture or something new being said.
    /// `captured`: the keyboard and pointer are the tester's, so nothing of ours may sit where they click.
    /// VoiceOver cannot move a mouse to bring the controls back, so they stay.
    static func showsControls(awake: Bool, hovering: Bool, menuOpen: Bool, captured: Bool, voiceOver: Bool) -> Bool {
        if voiceOver || menuOpen { return true }
        if captured { return false }
        return awake || hovering
    }

    /// The window's line of keys: this many windows, then it has been seen enough.
    static let hintShowings = 3
    static let hintSeconds: TimeInterval = 8

    static func offersHint(dismissed: Bool, seen: Int) -> Bool { !dismissed && seen < hintShowings }

    /// A recorded machine's words, in its window's title and on its card. They take the place of a pill over the picture.
    static func recordingWords(starting: Bool, paused: Bool, ms: Int) -> String {
        if starting { return "Starting\u{2026}" }
        return "\(paused ? "Paused" : "Recording") \(LabConsoleRules.clock(ms: ms))"
    }
}

@MainActor
final class LabOverlayVisibility: ObservableObject {
    @Published private(set) var awake = true
    private var timer: Task<Void, Never>?

    func poke() {
        if !awake { awake = true }
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(LabOverlayRules.idle * 1_000_000_000))
            if !Task.isCancelled { self?.awake = false }
        }
    }
}
