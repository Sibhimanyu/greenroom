//
//  RoomScreenWindow.swift
//  Greenroom
//
//  The Projector piece at run time (R54; the piece kind is still `.roomScreen` in saved workspaces): a
//  borderless-looking window on the big screen in the room (set as an extended display) that shows the
//  recording, the scene on air, WITHOUT the owner's camera. Pure rules are in RoomScreenRules.
//
//  Where the picture comes from:
//   - a session runs (the program exists): `ProjectorRenderer` draws the live scene again with every camera
//     of the owner's left out, only while this window is placed and not hidden;
//   - otherwise a calm placeholder card (never a capture of the desktop, which could show notes).
//
//  In a room (`placedByRoom`) the window is instead a borderless one over the whole display
//  (RoomAudienceCover.swift), never macOS full screen; the rest below is the everyday Greenroom\u{2019}s.
//
//  Speed: no CGImage, no copy on the way to the window. The newest IOSurface-backed CVPixelBuffer's surface
//  becomes a plain CALayer's contents, once per main-queue turn (`RoomFrameFeeder`). Not an
//  AVSampleBufferDisplayLayer: its image queue froze on the audience screen (2026-11-26). Health goes to os_log
//  (category RoomScreen) every 5 s while open. A real macOS window (R46): title bar see-through over the
//  picture, drag and resize; a piece that fills the display goes into native full screen on it. Once the owner
//  moves, resizes or changes its full screen by hand, `place` leaves it where they put it.
//
import AppKit
import CoreMedia
import CoreVideo
import os

// MARK: - Feeding the layer

/// The feeder itself lives in RoomFrameFeeder.swift (testable on its own).

// MARK: - The view

class RoomScreenView: NSView {
    let displayLayer = CALayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer = CALayer()
        layer?.backgroundColor = NSColor.black.cgColor
        displayLayer.contentsGravity = .resizeAspect
        displayLayer.backgroundColor = NSColor.black.cgColor
        displayLayer.frame = bounds
        displayLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        layer?.addSublayer(displayLayer)
    }

    required init?(coder: NSCoder) { fatalError("not used") }
}

// MARK: - The window and its controller

/// Reports the window's moves, resizes and full-screen changes to `RoomScreen.ownership`.
@MainActor
private final class RoomWindowWatcher: NSObject, NSWindowDelegate {
    func windowDidMove(_ notification: Notification) { RoomScreen.ownership.windowChanged(.moveOrResize) }
    func windowDidResize(_ notification: Notification) { RoomScreen.ownership.windowChanged(.moveOrResize) }
    func windowWillEnterFullScreen(_ notification: Notification) { RoomScreen.ownership.windowChanged(.fullScreenWillChange) }
    func windowWillExitFullScreen(_ notification: Notification) { RoomScreen.ownership.windowChanged(.fullScreenWillChange) }
    func windowDidEnterFullScreen(_ notification: Notification) { RoomScreen.ownership.windowChanged(.fullScreenDidChange) }
    func windowDidExitFullScreen(_ notification: Notification) {
        RoomScreen.ownership.windowChanged(.fullScreenDidChange)
        RoomScreen.applyFrameAfterFullScreen()
    }
}

@MainActor
enum RoomScreen {
    private static var window: NSWindow?
    private static var watcher: RoomWindowWatcher?
    /// Set when the window is a room\u{2019}s.
    private static var cover: RoomAudienceCover?
    /// A room\u{2019}s: the display its plan has this window on. The window\u{2019}s own repairs ask it.
    static var planned: (() -> String?)?
    /// A room\u{2019}s: what the next window waits for before it is seen (`RoomRevealGate`).
    static var reveal = (revision: 0, groundAtOnce: false)
    /// The owner's changes vs ours (R46); a fresh window starts as Greenroom's again.
    fileprivate static var ownership = RoomScreenRules.Ownership()
    /// A frame to set once our own exit from full screen ends (it is ignored mid-animation).
    fileprivate static var frameAfterFullScreen: NSRect?
    private static var feeder: RoomFrameFeeder?
    private static var roomScreenID = ""
    private static var hidden = false
    private static var observer: NSObjectProtocol?
    private static var occlusionObserver: NSObjectProtocol?
    private static var healthTimer: Timer?
    private static let healthLog = Logger(subsystem: AppIdentity.bundleID, category: "RoomScreen")

    /// The program while a session runs; set when it is made and cleared when it is let go (the one lifecycle
    /// the Projector follows: it never reads settling inputs).
    private static weak var program: ProgramCompositor?
    private static var renderer: ProjectorRenderer?

    static var isOpen: Bool { window != nil }
    /// A room is open and places the window itself: the watcher below never moves it.
    static var placedByRoom = false {
        didSet {
            guard placedByRoom else { return }
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
        }
    }
    /// The page\u{2019}s plain ground, for a window made later and still waiting for its picture.
    private(set) static var edge: CGColor?
    /// What shows around the picture on a screen that is not 16 by 9, in a room: the page's own colour.
    static func setEdge(_ color: CGColor) {
        guard placedByRoom else { return }
        edge = color
        guard let view = window?.contentView as? RoomScreenView else { return }
        view.layer?.backgroundColor = color
        view.displayLayer.backgroundColor = color
    }
    /// Where the window really is.
    static var screen: NSScreen? { window?.screen }
    /// It has its display to itself: a room\u{2019}s window covers it, another is in full screen.
    static var isFullScreen: Bool { cover?.fills ?? window?.styleMask.contains(.fullScreen) ?? false }
    /// The room\u{2019}s window was put in front of a picture, or back: the audience\u{2019}s windows step down or up.
    static func keepCovering() { cover?.keep() }
    /// S27 (E2): the audience screen is gone and the Projector waits for one. The window is closed (never moved onto the main
    /// screen); `roomScreenID` keeps the display it was on, so it goes back there, else to the first one that is not the main screen.
    private static var waitingForDisplay = false

    /// Called on the main actor after the window opens or closes by any route (the Stage console's button, the Views
    /// menu, a layout, the display going away), so the coordinator's program-viewer set follows `isOpen`.
    static var onOpenChange: (() -> Void)?

    private static func log(_ line: String) { CoordinatorController.sessionLog("Projector: " + line) }

    // MARK: Coordinator and engine API

    /// Opens the window at `frame` on the display `screenID`, or places it there: native full screen
    /// on that display when the piece fills it, else a window at `frame`
    /// (`RoomScreenRules.placeSteps`). Nothing moves once the owner has moved it by hand.
    ///
    /// `trigger` (R45): an explicit pass (Start, a workspace, Snap Back) puts a Projector the owner moved
    /// back; any other pass leaves it as the owner left it.
    static func place(frame: NSRect, rect: UnitRect, screenID: String, hidden: Bool, trigger: PlacementTrigger = .start) {
        guard !HopProjector.shared.blocksWindow else { return }   // the audience screen is on a hop device: never both (stage-hop.md)
        guard DisplayResolver.screen(forUUID: screenID) != nil else { close(waiting: waitingForDisplay); return }
        roomScreenID = screenID
        // A window of the other sort is never turned into this one.
        if window != nil, (cover != nil) != placedByRoom { close() }
        if placedByRoom { return placeCovering(hidden: hidden) }
        let win = window ?? makeWindow()
        let fullScreen = win.styleMask.contains(.fullScreen)
        let holds = LayoutPlacementRules.ownerMoveHolds(trigger, ownerTookOver: ownership.ownerTookOver)
        if ownership.ownerTookOver, !holds { ownership = RoomScreenRules.Ownership() }
        let steps = RoomScreenRules.placeSteps(rect: rect, pieceFrame: frame, currentFrame: win.frame,
                                               isFullScreen: fullScreen, ownerTookOver: holds)
        // In full screen a frame waits until our exit from it ends (`frameAfterFullScreen`).
        if !fullScreen, case .setFrame(let target)? = steps.first {
            ownership.beginPlacing(); win.setFrame(target, display: false); ownership.endPlacing()
        }
        setHidden(hidden)
        if LayoutPlacementRules.raisesPlacedWindows(trigger), !hidden, !fullScreen { win.orderFrontRegardless() }
        if steps.contains(.enterFullScreen), !hidden, win.isVisible {
            ownership.expectOurFullScreenChange()
            win.toggleFullScreen(nil)
        }
        if steps.contains(.leaveFullScreen) {
            if case .setFrame(let target)? = steps.last { frameAfterFullScreen = target }
            ownership.expectOurFullScreenChange()
            win.toggleFullScreen(nil)
        }
        watchDisplays()
    }

    private static func placeCovering(hidden: Bool) {
        _ = window ?? makeWindow()
        setHidden(hidden)
        cover?.place(on: roomScreenID, hidden: hidden)
    }

    /// Only `place` calls this, with `RoomScreenRules.isHidden`: the layout's hide never reaches it.
    private static func setHidden(_ value: Bool) {
        hidden = value
        guard let window else { return }
        if value {
            window.orderOut(nil)
        } else if !window.isVisible {
            window.orderFrontRegardless()
        }
        syncSource()
    }

    /// The program was made (a session runs) or let go: the picture comes from it, or is the placeholder.
    static func setProgram(_ program: ProgramCompositor?) {
        Self.program = program
        HopProjector.shared.setProgram(program)   // the hop device's picture is drawn from the same program
        syncSource()
    }

    /// The host chose "On a hop device": the window closes, and stays closed (the owner's close, so no layout reopens it).
    static func closeForHop() {
        guard isOpen || waitingForDisplay else { return }
        OwnerClosed.ledger.ownerClosed(.projector)
        close()
    }

    /// R88.2: the Views menu's Projector item. Open: closes it. Closed: opens it filling the first display that is not
    /// the main one (nothing when there is none). A layout that places a Projector takes it over on its next apply.
    static func toggleOnSecondDisplay() {
        if HopProjector.shared.blocksWindow { return }
        if isOpen || waitingForDisplay { OwnerClosed.ledger.ownerClosed(.projector); close(); return }
        guard !DisplayResolver.hasMirroredDisplay(),
              let screen = DisplayResolver.firstSecondaryScreen(),
              let id = DisplayResolver.displayID(of: screen),
              let uuid = DisplayResolver.uuidString(for: id) else { return }
        place(frame: screen.frame, rect: .full, screenID: uuid, hidden: false)
    }

    /// `waiting`: closed only because its display went away (S27): the display watcher stays, to bring it back.
    static func close(waiting: Bool = false) {
        stopSources()
        if !waiting {
            if waitingForDisplay { waitingForDisplay = false; PresentationFeed.shared.setProjectorWaitingForDisplay(false) }
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
        }
        if let occlusionObserver { NotificationCenter.default.removeObserver(occlusionObserver) }
        occlusionObserver = nil
        healthTimer?.invalidate()
        healthTimer = nil
        guard let panel = window else { return }
        cover?.stop()
        cover = nil
        window = nil
        feeder = nil
        panel.delegate = nil
        watcher = nil
        ownership = RoomScreenRules.Ownership()
        frameAfterFullScreen = nil
        panel.orderOut(nil)
        panel.close()
        log("closed.")
        onOpenChange?()
    }

    // MARK: Window

    private static func makeWindow() -> NSWindow {
        let view: RoomScreenView
        let panel: NSWindow
        if placedByRoom, let screen = DisplayResolver.screen(forUUID: roomScreenID) {
            let made = RoomAudienceCover(screen: screen, log: log)
            made.planned = planned
            if let edge { made.view.layer?.backgroundColor = edge; made.view.displayLayer.backgroundColor = edge }
            made.view.holdsBack(until: reveal.revision, groundAtOnce: reveal.groundAtOnce, window: made.window)
            cover = made
            (panel, view) = (made.window, made.view)
        } else {
            (panel, view) = makeTitledWindow()
        }
        let made = RoomFrameFeeder(layer: view.displayLayer)
        feeder = made
        window = panel
        OwnerClosed.ledger.opened(.projector)
        log("opened.")
        watchHealth(panel, made)
        onOpenChange?()
        return panel
    }

    /// The everyday Greenroom\u{2019}s: titled, so it is a real window (native full screen, drag, resize, \u{2303}\u{2318}F). Not
    /// closable: the layout opens and closes it with the meeting.
    private static func makeTitledWindow() -> (NSWindow, RoomScreenView) {
        let panel = RoomsWindows.window(.audience, contentRect: NSRect(x: 0, y: 0, width: 640, height: 360),
                                        styleMask: [.titled, .miniaturizable, .resizable, .fullSizeContentView])
        // The table\u{2019}s row is the room\u{2019}s window: this one is an ordinary window.
        panel.level = .normal
        panel.collectionBehavior = [.fullScreenPrimary, .managed]
        panel.title = RoomScreenRules.title
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.isOpaque = true
        panel.backgroundColor = .black
        panel.hidesOnDeactivate = false
        let watch = RoomWindowWatcher()
        panel.delegate = watch
        watcher = watch
        // Default sharingType (it never sets sharingType; Greenroom's own capture leaves it out through `Visibility.roomScreenReason`): other apps' captures may see it.
        // Greenroom's own capture excludes the whole app, so it never films itself.
        let view = RoomScreenView(frame: NSRect(x: 0, y: 0, width: 640, height: 360))
        panel.contentView = view
        return (panel, view)
    }

    /// So the next freeze is diagnosable: the window server hiding the window, and
    /// every 5 s the frames handed in vs put on the layer
    /// (`log stream --predicate 'category == "RoomScreen"'`).
    private static func watchHealth(_ panel: NSWindow, _ feeder: RoomFrameFeeder) {
        occlusionObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification, object: panel, queue: .main) { _ in
            MainActor.assumeIsolated {
                let visible = panel.occlusionState.contains(.visible)
                log(visible ? "the window server shows it again." : "the window server reports it hidden (occluded).")
            }
        }
        healthTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak feeder] _ in
            MainActor.assumeIsolated {
                guard let feeder, let window else { return }
                let (received, applied) = feeder.takeCounts()
                let visible = window.occlusionState.contains(.visible)
                let screen = window.screen?.localizedName ?? "none"
                let fps = renderer?.takeAchievedFPS() ?? 0
                healthLog.notice("Projector: \(received) frames in, \(applied) shown in 5 s (\(applied / 5) fps shown, \(Int(fps.rounded())) fps drawn); visible \(visible); on \(screen, privacy: .public)")
                if received > 0, applied == 0 { log("frames arrive but none reached the layer in 5 s.") }
            }
        }
    }

    /// The audience screen going away closes the window and the Projector waits for a display (S27, E2); one coming back puts it
    /// on the same display, else the first that is not the main screen. The presenter's share is never touched by either.
    private static func watchDisplays() {
        guard observer == nil, !placedByRoom else { return }
        observer = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { displaysChanged() }
        }
    }

    private static func displaysChanged() {
        let main = CGMainDisplayID()
        let displays: [ProjectorStateRules.Display] = NSScreen.screens.compactMap { screen in
            guard let id = DisplayResolver.displayID(of: screen), let uuid = DisplayResolver.uuidString(for: id) else { return nil }
            return ProjectorStateRules.Display(uuid: uuid, isMain: id == main)
        }
        switch ProjectorStateRules.onDisplaysChanged(open: window != nil, waiting: waitingForDisplay, roomUUID: roomScreenID, displays: displays) {
        case .nothing: break
        case .waitForDisplay:
            log("its display went away; waiting for one.")
            waitingForDisplay = true
            PresentationFeed.shared.setProjectorWaitingForDisplay(true)
            close(waiting: true)
        case .reopen(let uuid):
            guard let screen = DisplayResolver.screen(forUUID: uuid) else { return }
            log("a display is back; the Projector goes there.")
            roomScreenID = uuid
            place(frame: screen.frame, rect: .full, screenID: uuid, hidden: false)
            waitingForDisplay = false
            PresentationFeed.shared.setProjectorWaitingForDisplay(false)
        }
    }

    /// Our own exit from full screen ended: the frame the layout asked for.
    fileprivate static func applyFrameAfterFullScreen() {
        guard let target = frameAfterFullScreen, let win = window else { return }
        frameAfterFullScreen = nil
        ownership.beginPlacing(); win.setFrame(target, display: false); ownership.endPlacing()
    }

    // MARK: Sources

    private static func syncSource() {
        stopSources()
        guard let feeder else { return }
        switch RoomScreenRules.picture(windowOpen: window != nil, hidden: hidden, programExists: program != nil) {
        case .none: return
        case .placeholder:
            if let card = ProjectorRenderer.placeholder() { feeder.show(card, stampedAt: .invalid) }
        case .live:
            guard let program else { return }
            let made = ProjectorRenderer(program: program)
            made.onFrame = { [weak feeder] buffer, time in feeder?.show(buffer, stampedAt: time) }
            made.start()
            renderer = made
        }
    }

    private static func stopSources() {
        renderer?.stop()
        renderer = nil
    }
}
