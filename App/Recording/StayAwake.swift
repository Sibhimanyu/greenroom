import Foundation

/// Owns the power assertion that keeps the Mac (and its display) awake while a take is open. The coordinator calls
/// `update(phase:)` after every phase change, so the hold follows the same single source as the take's life, not
/// any window. Begin is idempotent (a second begin is still one hold), end happens exactly once, and a process
/// that dies loses its assertion with it. Closing a MacBook's lid with no external display still sleeps it: macOS
/// does not let an assertion override clamshell sleep.
// Spec: crash-safe-recording R14
@MainActor
final class StayAwake {
    /// The hold. `begin` hands back a token; `end` takes it back. The default is `ProcessInfo`; tests pass a fake.
    struct Hold {
        var begin: () -> NSObjectProtocol
        var end: (NSObjectProtocol) -> Void

        static func system(reason: String) -> Hold {
            Hold(
                begin: {
                    ProcessInfo.processInfo.beginActivity(
                        options: [.userInitiated, .idleSystemSleepDisabled, .idleDisplaySleepDisabled],
                        reason: reason)
                },
                end: { ProcessInfo.processInfo.endActivity($0) })
        }

        static let system = Hold.system(reason: "Greenroom is recording")
        /// The editor's save (editor-redesign R94).
        static let editorSave = Hold.system(reason: "Greenroom is saving an edit")
        /// A shared session going up to WorkDrive (docs/specs/workdrive-sharing.md W23).
        static let shareUpload = Hold.system(reason: "Greenroom is uploading a shared session")
    }

    private let hold: Hold
    private let log: (String) -> Void
    private let beginLine: String
    private let endLine: String
    private var token: NSObjectProtocol?

    var isHolding: Bool { token != nil }

    init(hold: Hold = .system, log: @escaping (String) -> Void,
         beginLine: String = "Keeping the Mac awake while recording.",
         endLine: String = "The Mac may sleep again (the take ended).") {
        self.hold = hold
        self.log = log
        self.beginLine = beginLine
        self.endLine = endLine
    }

    /// The editor's save: held while it runs.
    func update(editorSaving: Bool) {
        switch StayAwakeRules.step(holding: isHolding, editorSaving: editorSaving) {
        case .begin: begin()
        case .end: end()
        case .nothing: break
        }
    }

    func update(phase: SessionPhase) {
        switch StayAwakeRules.step(holding: isHolding, phase: phase) {
        case .begin: begin()
        case .end: end()
        case .nothing: break
        }
    }

    func begin() {
        guard token == nil else { return }
        token = hold.begin()
        log(beginLine)
    }

    func end() {
        guard let t = token else { return }
        token = nil
        hold.end(t)
        log(endLine)
    }
}
