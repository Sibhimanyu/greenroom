//
//  MeetingSurfaceOwner.swift
//  Greenroom
//
//  The one `MeetingSurface` value of the running meeting, and the people who
//  talk to it. The two controllers that draw the surfaces are static enums, so
//  the value lives here instead of in the coordinator: every trigger calls
//  `send`, and the controllers draw what `model` says. Spec:
//  docs/specs/meeting-surface.md (R13).
//
//  Jobs besides holding the value:
//  - the settle: a cover or desktop change waits half a second, then
//    `settleElapsed` (a new change while it waits starts the wait again). It
//    debounces a window dragged across the screen; it only runs in a live meeting,
//    since window reports mean nothing during a start or an end (R56);
//  - the open watch: a wanted window that has not reported itself is opening, not
//    gone; one shot, `windowOpenTimedOut`, if it never does (R56);
//  - a morph that no animation is running (a minimise with nothing to animate,
//    a go-live) is finished on the next turn, so both surfaces are never left up;
//  - `syncWindowFacts`: the window's own state (covered, on another desktop,
//    minimised, gone) read from the window and turned into events by the model
//    (`events(for:)`), from every window notification. There is no polling.
//
import AppKit
import os

@MainActor
enum MeetingSurfaceOwner {

    private(set) static var model = MeetingSurface()

    /// The meeting is live: there is a surface to show.
    static var isLive: Bool { model.isLive }

    /// The person put the Bar up themselves (collapse, close then shrink, toggle,
    /// the speaker tile, started small while alone). A layout pass must not undo it.
    static var personChoseTheBar: Bool { model.isLive && model.reopenTarget == .bar }

    /// A layout pass may order the window front (see `MeetingSurface.layoutMayRaiseWindow`).
    static var layoutMayRaiseWindow: Bool { model.layoutMayRaiseWindow }

    /// Read for the share state (R11.2).
    static weak var coordinator: CoordinatorController?

    private static var settleTimer: Timer?
    private static var openWatch: Timer?
    private static var morphFinishQueued = false

    static let settleSeconds: TimeInterval = 0.5
    static let openWatchSeconds: TimeInterval = 3

    /// Tells the model, then draws what it says.
    static func send(_ event: MeetingSurface.Event) {
        // A room that is a call has no meeting window and no bar: the rooms window is the surface.
        if coordinator?.roomIsOpen == true { return }
        let before = model
        model.apply(event, sharesNothing: coordinator?.shareTarget.sharesNothing ?? false)
        guard model != before else { return }
        if model.isSettling { armSettle() } else { disarmSettle() }
        if model.windowOpening { armOpenWatch() } else { disarmOpenWatch() }
        if model.isMorphing { queueMorphFinishIfNoneRuns() }
        MeetingControlBarController.render()
        // An open recording panel follows the surface to its other host (studio-recording R14.6).
        RecordingPanelController.shared.surfaceChanged()
    }

    // MARK: Settle

    private static func armSettle() {
        settleTimer?.invalidate()
        let timer = Timer(timeInterval: settleSeconds, repeats: false) { _ in
            MainActor.assumeIsolated {
                settleTimer = nil
                send(.settleElapsed)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        settleTimer = timer
    }

    private static func disarmSettle() {
        settleTimer?.invalidate()
        settleTimer = nil
    }

    // MARK: Open watch

    private static func armOpenWatch() {
        guard openWatch == nil else { return }
        let timer = Timer(timeInterval: openWatchSeconds, repeats: false) { _ in
            MainActor.assumeIsolated {
                openWatch = nil
                // The window may have opened without a notification reaching us: look first.
                syncWindowFacts()
                if model.windowOpening { send(.windowOpenTimedOut) }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        openWatch = timer
    }

    private static func disarmOpenWatch() {
        openWatch?.invalidate()
        openWatch = nil
    }

    // MARK: Morph

    /// Every morph the model owes is finished by the animation that ran it. A
    /// morph with no animation (nothing to draw, no Bar to land on) has nobody
    /// to say so: it is finished on the next turn, by which time a real morph
    /// has started if there is one.
    private static func queueMorphFinishIfNoneRuns() {
        guard !morphFinishQueued else { return }
        morphFinishQueued = true
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                morphFinishQueued = false
                if model.isMorphing, !MeetingControlBarController.morphRunning { send(.morphFinished) }
            }
        }
    }

    // MARK: The window's own state

    /// Reads the window's own state and sends the events the model derives from it (none unless live).
    static func syncWindowFacts() {
        let facts = ParticipantGridWindowController.windowFacts
        for event in model.events(for: MeetingSurface.WindowFacts(exists: facts.exists, minimised: facts.minimised,
                                                                  elsewhere: facts.elsewhere, covered: facts.covered)) {
            send(event)
        }
    }

    // MARK: Facts for the flow

    /// What is on screen, read once: the only place the flow's static flags (the Bar's morph and install,
    /// the window's open / hidden / placed forms, the model) are read. The coordinator adds the session's
    /// own facts; `MeetingSurface.movePlan` and friends decide from the snapshot (R76).
    static func screenFacts() -> MeetingSurface.Facts {
        var facts = MeetingSurface.Facts()
        facts.morphHeading = MeetingControlBarController.morphTarget
        facts.barInstalled = MeetingControlBarController.isInstalled
        facts.windowOpen = ParticipantGridWindowController.meetingWindowIsOpen
        facts.windowHidden = ParticipantGridWindowController.meetingWindowIsHidden
        facts.placedFull = ParticipantGridWindowController.isPlacedFull
        facts.meetingIsSlot = ParticipantGridWindowController.isSlot
        facts.live = model.isLive
        facts.windowInSight = !model.isLive || model.surface == .window
        facts.reopenIsWindow = model.reopenTarget == .window
        return facts
    }

    // MARK: Ending

    /// The meeting is over (or never started): no surface, no timers.
    static func reset() {
        disarmSettle()
        disarmOpenWatch()
        morphFinishQueued = false
        send(.sessionEnded)
    }

    #if DEBUG
    private static let logger = Logger(subsystem: AppIdentity.bundleID, category: "meeting-surface")
    static func debugLog(_ line: String) { logger.notice("\(line, privacy: .public)") }
    #endif
}
