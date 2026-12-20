//
//  NotesRules.swift
//  Greenroom
//
//  ONE answer to "may a note be taken now, and if not, why" (owner, 2026-12-16: notes only while a recording is
//  happening, in Stage mode, Record mode and a meeting alike). It reads the take's state (`RecordingPhase`): a note or a
//  marker is stamped against the recording's clock, so it needs a take that is open (rolling or paused). Every surface
//  (the console's Notes card, the notes bar, the Meeting panel, the menu bar, the shortcut, the co-host page) and the
//  action itself (`SessionNotes`, a co-host's note arriving) read this one function; nobody copies the condition.
//
//  Foundation only (and `RecordingPhase`); the tests compile this file as it is.
//
//  Spec: stage-mode.md S10.25.
//
import Foundation

enum NotesRules {

    static let startRecordingReason = LiveTruthRules.notesOpenFirst

    /// Why a note or marker cannot be taken now; nil when the take is open (rolling or paused). Between takes (`tookBefore`) it says "restarts".
    static func block(_ phase: RecordingPhase, tookBefore: Bool = false) -> String? {
        LiveTruthRules.notesBlock(open: phase.isRecording, tookBefore: tookBefore)
    }

    /// Why a button that OPENS notes (menu bar, bar cell, shortcut) cannot run. Closing what is open is always fine.
    static func openBlock(_ phase: RecordingPhase, isOpen: Bool, tookBefore: Bool = false) -> String? {
        isOpen ? nil : block(phase, tookBefore: tookBefore)
    }

    /// The take closed while words were typed and not sent: they are kept as a note of that take.
    static func keepsUnsent(was: RecordingPhase, now: RecordingPhase, draft: String) -> Bool {
        was.isRecording && !now.isRecording && !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// What the notes box says before anything is typed: where the note will land.
    static func prompt(clock: String) -> String { "Type feedback. It is saved with the recording at \(clock)." }
}
