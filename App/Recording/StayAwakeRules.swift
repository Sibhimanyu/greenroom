import Foundation

/// The one decision behind "the Mac never sleeps while recording": from the session phase, should a power
/// assertion be held right now. Pure; `StayAwake` applies it.
// Spec: crash-safe-recording R14 (the Mac stays awake while a take is open)
enum StayAwakeRules {

    /// True while a take's recorder is open: rolling or paused (a paused take still has its files open, and the
    /// person is still in the session). False in every other state: idle, a countdown or start still running
    /// (no take yet), the file closing (the take has ended), and ended.
    static func shouldStayAwake(_ phase: SessionPhase) -> Bool {
        phase.isRecording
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
}
