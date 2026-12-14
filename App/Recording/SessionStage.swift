import Foundation

// SessionStage: the picture's lifetime (docs/specs/session-phase.md, follow-up).
//
// The stage (the compositor that draws screen + camera) and the program that films it live and die with a session or a
// preview. Before this module the coordinator spelled "make the stage, then the program, then push the whiteboard page,
// then watch its status" in `ensureStage` and the reverse in `stopStage`, in two private functions that callers reached
// from five places (a meeting's picture step, Record mode's, Home's preview, the shape preview's host, End). The order
// matters (the program must exist before the whiteboard page is pushed, or the Stage has the whiteboard mode without the
// page: studio-recording R70), so it lives in one place with a test over it.
//
//     ensure() -> Stage?     the one stage, made on first ask (idempotent); nil when the graphics system said no
//     stop()                 sidecars let go, users told, the stage stopped and forgotten, its state reset
//     cameraUIDs             which cameras the stage holds while a session runs (nil: the idle preview's first camera)
//     shouldReport(error)    a stage problem is said once per distinct message
//
// What it cannot own comes through the `SessionStageHost` seam: building the real compositor, the program, the
// whiteboard page, the status observers and everything that listens to the stage. Foundation only, so the tests
// drive it with a fake host and a fake stage.

@MainActor
protocol SessionStageHost: AnyObject {
    associatedtype Stage: AnyObject
    /// The real compositor, or nil when the graphics system said no.
    func makeStage() -> Stage?
    /// The program that films the stage (studio-recording R65). Runs with `stage` already set.
    func makeProgram(for stage: Stage)
    /// The whiteboard's page into the stage when the whiteboard is the share (R70): after the program, never before.
    func pushWhiteboardPage(to stage: Stage)
    /// Replaces the status observers (the camera seen, the green screen, the last error, the camera cuts).
    func bindStageObservers(to stage: Stage)
    /// Before the stage goes: the screen-permission watch, the drawing tools and the camera director let go.
    func releaseStageSidecars()
    /// The stage's users let go of it: Home's preview and the program.
    func releaseStageUsers()
    func stop(_ stage: Stage)
    /// After the stage is gone: setup event, observers, what the stage published back to its defaults.
    func resetStageState()
}

@MainActor
final class SessionStage<Host: SessionStageHost> {

    /// Weak: a host that is gone makes `ensure` answer nil and `stop` forget the stage without telling anyone.
    private weak var host: Host?
    private(set) var stage: Host.Stage?
    /// The cameras the stage holds right now, while a session runs. Nil means "the first camera only", which is what
    /// Start and the idle preview open.
    var cameraUIDs: [String]?
    private var lastReportedError: String?

    init(host: Host) { self.host = host }

    /// The one stage, made on first ask. Nil only when the compositor could not be made.
    func ensure() -> Host.Stage? {
        if let stage { return stage }
        guard let host, let made = host.makeStage() else { return nil }
        stage = made
        host.makeProgram(for: made)
        host.pushWhiteboardPage(to: made)
        host.bindStageObservers(to: made)
        return made
    }

    /// Stops the picture and lets every camera and the screen capture go. Safe with no stage (the sidecars still go).
    func stop() {
        host?.releaseStageSidecars()
        guard let stage else { return }
        host?.releaseStageUsers()
        host?.stop(stage)
        self.stage = nil
        cameraUIDs = nil
        lastReportedError = nil
        host?.resetStageState()
    }

    /// True the first time a message is seen (until the stage stops): plain words for what the compositor could not do
    /// are shown once per distinct message.
    func shouldReport(_ message: String) -> Bool {
        guard message != lastReportedError else { return false }
        lastReportedError = message
        return true
    }
}
