import Foundation

/// The one decision behind "the Mac never sleeps while recording": from the session phase, should a power
/// assertion be held right now. Pure; `StayAwake` applies it.
// Spec: crash-safe-recording R14 (the Mac stays awake while a take is open)
enum StayAwakeRules {

    /// True while a take's recorder is open or its files are still being written: rolling, paused (a paused take
    /// still has its files open) and saving (sleeping while the file closes could leave it unfinished). False in
    /// every other state: idle, a countdown or start still running (no take yet), and saved or ended.
    static func shouldStayAwake(_ phase: SessionPhase) -> Bool {
        phase.isRecording || phase.isSavingRecording
    }

    /// What `StayAwake` must do to get from what it holds to what the rule wants.
    enum Step: Equatable { case begin, end, nothing }

    static func step(holding: Bool, phase: SessionPhase) -> Step {
        switch (holding, shouldStayAwake(phase)) {
        case (false, true): return .begin
        case (true, false): return .end
        default: return .nothing
        }
    }

    /// The editor's save holds the Mac awake too (a long save must not be cut short by sleep): held exactly while it runs.
    // Spec: editor-redesign R94
    static func shouldStayAwake(editorSaving: Bool) -> Bool { editorSaving }

    static func step(holding: Bool, editorSaving: Bool) -> Step {
        switch (holding, shouldStayAwake(editorSaving: editorSaving)) {
        case (false, true): return .begin
        case (true, false): return .end
        default: return .nothing
        }
    }
}
