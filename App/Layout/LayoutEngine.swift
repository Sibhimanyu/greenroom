//
//  LayoutEngine.swift
//  Greenroom
//
//  Applies a LayoutTemplate: the one place that knows how a piece (Meeting,
//  Chat, an App) gets onto a screen. Start, Snap Back, Apply now and a display
//  plugged in or pulled out all come through here, so there is exactly one set
//  of rules (.context/layout-creator-plan.md section 3). A layout edited
//  mid-meeting no longer re-tiles by itself (R45): Snap Back places it.
//
//  The arithmetic - which variant, frames in both coordinate spaces, who grows
//  into the gap when the Meeting hides, how a neighbour fits around a window
//  Zoom made bigger - is pure and lives in LayoutResolver (tested). This file is
//  the AppKit half: screens, windows, apps.
//
//  Nothing is cached. Every call resolves the template against the displays as
//  they are at that moment.
//
//  When a window may move at all is LayoutPlacementRules' (R45): placed once,
//  re-placed only by Start, choosing a workspace or Snap Back; a display coming
//  or going opens only what is missing; a window the owner moved stays put and one
//  the owner closed stays closed; placing never activates an app. The engine keeps
//  a record of the frame it last put each piece at (`placedFrames`) so it can tell
//  a window the owner moved from one it placed, and numbers each run of placing
//  (`runs`) so a late window never lands on top of a newer decision.
//
import AppKit

@MainActor
final class LayoutEngine {

    typealias Resolution = LayoutResolver.Result
    typealias Placed = LayoutResolver.Placed

    private let chat: ZoomChatBridge
    private let log: (String) -> Void

    init(chat: ZoomChatBridge, log: @escaping (String) -> Void) {
        self.chat = chat
        self.log = log
    }

    // MARK: Where each piece was put (R45)

    /// The frame each piece's window had right after Greenroom last placed it,
    /// read back from the window (an app may clamp what it was asked for). Apps
    /// in Accessibility coordinates, Greenroom's own windows in AppKit ones; each
    /// piece is always read the same way (`currentFrame`).
    private var placedFrames: [UUID: CGRect] = [:]
    /// Pieces whose window we placed, whether or not its frame could be read back.
    private var placedPieces: Set<UUID> = []
    /// Each placing run's number: a late window checks its run is still the newest before it moves.
    private var runs = PlacementRun()

    /// A run starts: every earlier one that is still waiting for a window is stale from now on.
    /// `carryingOver` (Snap Back): the apps still launching or parked for a full-screen display stay wanted, and the
    /// desktop watch goes on. Choosing another workspace (`false`) cancels them.
    private func beginRun(carryingOver: Bool = false) -> Int {
        if carryingOver { return runs.beginCarryingOver() }
        pendingApps.removeAll()
        stopWatchingDesktop()
        return runs.begin()
    }

    /// The session is over or the layout is gone: nothing that is still waiting may move a window.
    func cancelPlacementRuns() {
        runs.cancelAll()
        landingRun.cancelAll()
        pendingApps.removeAll()
        stopWatchingDesktop()
    }

    /// What the piece's window frame reads as now.
    private func reading(_ piece: LayoutPiece) -> LayoutPlacementRules.FrameReading {
        switch piece.kind {
        case .chat:
            guard ChatWindowController.isOpen, let frame = ChatWindowController.currentWindow?.frame else { return .noWindow }
            return .frame(frame)
        case .app(let app):
            if AppCatalog.isBuiltInBrowser(app.bundleID) {
                return BrowserWindowController.visibleFrame.map { .frame($0) } ?? .noWindow
            }
            let running = !NSRunningApplication.runningApplications(withBundleIdentifier: app.bundleID).isEmpty
            // Without Accessibility an open app's window cannot be read: a window we placed is still placed
            // (a dragged Chrome must not read as one that never opened and be put back).
            guard AppWindowManager.hasAccessibilityPermission else { return running ? .unreadable : .noWindow }
            guard let window = AppWindowManager.frontWindow(ofAppWithBundleID: app.bundleID) else { return .noWindow }
            return AppWindowManager.frame(of: window).map { .frame($0) } ?? .unreadable
        case .recordingPanel:
            return RecordingPanelController.shared.floatingFrame.map { .frame($0) } ?? .noWindow
        case .meeting, .view, .roomScreen:
            return .noWindow
        }
    }

    private func pieceName(_ piece: LayoutPiece) -> String {
        if case .app(let app) = piece.kind { return AppCatalog.displayName(forBundleID: app.bundleID) ?? app.bundleID }
        if case .recordingPanel = piece.kind { return "The Recording panel" }
        return "The chat"
    }

    private func recordPlacement(_ piece: LayoutPiece) {
        placedPieces.insert(piece.id)
        if case .frame(let frame) = reading(piece) { placedFrames[piece.id] = frame } else { placedFrames[piece.id] = nil }
    }

    /// Where this piece's window stands: never placed, still placed, or moved by hand.
    private func placementState(_ piece: LayoutPiece) -> PlacedWindowState {
        LayoutPlacementRules.state(reading: reading(piece), placed: placedFrames[piece.id], wasPlaced: placedPieces.contains(piece.id))
    }

    /// The frames of a resolution. R45: nothing grows into the Meeting's gap, hidden or not; a gap is accepted.
    private func tileFrames(_ r: Resolution) -> [UUID: LayoutFrames] {
        LayoutResolver.frames(of: r, meetingHidden: false)
    }

    // MARK: Resolving

    static func connectedScreens() -> [LayoutScreen] {
        let mainID = CGMainDisplayID()
        return NSScreen.screens.compactMap { screen in
            guard let did = DisplayResolver.displayID(of: screen), let uuid = DisplayResolver.uuidString(for: did) else { return nil }
            return LayoutScreen(id: uuid, name: screen.localizedName, visibleFrame: screen.visibleFrame, isMain: did == mainID)
        }
    }

    /// `logNotes` is for the moments a layout is actually applied; the loops that
    /// ask every second pass false, or the log would repeat a fallback forever.
    func resolve(_ template: LayoutTemplate, logNotes: Bool = false) -> Resolution {
        let primaryHeight = DisplayResolver.mainDisplayScreen()?.frame.height ?? 0
        let viewsCanOpen = LayoutResolver.viewsCanOpen(viewsEnabled: MeetingViewPieces.enabled,
                                                       meetingWindowOnly: MeetingViewWindows.meetingWindowOnly)
        let screens = Self.connectedScreens()
        let template = LayoutResolver.substitutingMeetingForActiveSpeaker(
            template, viewsCanOpen: viewsCanOpen, connectedExtras: LayoutResolver.connectedExtras(template, screens: screens))
        let result = LayoutResolver.resolve(template, screens: screens, primaryHeight: primaryHeight)
        if logNotes { result.notes.forEach(log) }
        return result
    }

    func screen(of placed: Placed) -> NSScreen? { DisplayResolver.screen(forUUID: placed.screen.id) }

    // MARK: Questions the coordinator asks

    /// The display a Meeting piece fills (the participants form), if the layout
    /// has one right now.
    func referenceScreen(_ template: LayoutTemplate) -> NSScreen? {
        guard let meeting = resolve(template).meeting, meeting.fillsDisplay else { return nil }
        return screen(of: meeting)
    }

    /// The Meeting piece when it is a window in a rectangle, not a whole display.
    func placedMeeting(_ template: LayoutTemplate) -> Placed? {
        resolve(template).meeting.flatMap { $0.fillsDisplay ? nil : $0 }
    }

    /// Whether the placed meeting surfaces (the Meeting window in a rectangle, or
    /// any view) start hidden: any one flagged "Starts hidden" hides them all.
    func startsHidden(_ template: LayoutTemplate) -> Bool {
        resolve(template).placed.contains { placed in
            if case .meeting(let fills, let hidden) = placed.piece.kind { return !fills && hidden }
            // A Self view's own "Starts hidden" hides only itself (selfViewStartsHidden).
            if case .view(let view, let hidden) = placed.piece.kind { return hidden && SelfViewVisibility.joinsTogetherHide(view) }
            return false
        }
    }

    /// Something \u{2325}\u{2318}Z can hide: a Meeting window in a rectangle, or a view.
    func hasPlacedSurface(_ template: LayoutTemplate) -> Bool {
        let r = resolve(template)
        return placedMeeting(template) != nil || !r.views.isEmpty
    }

    /// The layout places a Meeting window piece (in a rectangle or filling a display):
    /// the meeting goes live on the Meeting window there, not on the Bar.
    func placesMeeting(_ template: LayoutTemplate) -> Bool {
        resolve(template).meeting != nil
    }

    /// View pieces are placed and drawn: the layout has some, and they are switched on.
    func viewPieces(_ template: LayoutTemplate) -> [Placed] {
        MeetingViewPieces.enabled ? resolve(template).views : []
    }

    /// Where the layout puts one view right now (grown into a gap while the
    /// others are hidden is not a thing: views go away together), or nil.
    func viewFrame(_ template: LayoutTemplate, _ view: MeetingView) -> (frame: NSRect, screen: NSScreen?)? {
        guard let placed = viewPieces(template).first(where: { $0.piece.kind.view == view }) else { return nil }
        return (placed.frames.ns, screen(of: placed))
    }

    /// Where Greenroom's meeting window goes, and in which form. nil when the
    /// layout has no Meeting piece: the caller opens the free window.
    func meetingTarget(_ template: LayoutTemplate) -> (screen: NSScreen, form: ParticipantGridWindowController.Form)? {
        guard let meeting = resolve(template).meeting, let screen = screen(of: meeting) else { return nil }
        // A Meeting that fills a display is the Zoom-style meeting window filling
        // that display's visible area, not the old reference panel with the rail
        // (owner, 2026-11-24: "the true Zoom UI we made").
        return (screen, .placed(meeting.fillsDisplay ? screen.visibleFrame : meeting.frames.ns))
    }

    /// The Chat piece's frame now.
    func chatFrame(_ template: LayoutTemplate) -> NSRect? {
        let r = resolve(template)
        guard let piece = r.chat else { return nil }
        return tileFrames(r)[piece.piece.id]?.ns
    }

    /// Where the Greenroom Browser piece is, for a page opened later (Cues).
    func builtInBrowserFrame(_ template: LayoutTemplate) -> NSRect? {
        resolve(template).apps.first { AppCatalog.isBuiltInBrowser($0.piece.kind.app?.bundleID ?? "") }?.frames.ns
    }

    // MARK: Apps

    /// Start: one task per App piece that opens at start. `all` is the manual
    /// "open the layout's apps" - every piece, whatever its Open at Start says.
    /// Each app is placed once, when its window first appears (however late), and
    /// is not activated (R45) unless `activates` (the owner's own "Open This
    /// Layout's Apps"); Start hands focus over once, at its end.
    func openApps(_ template: LayoutTemplate, all: Bool = false, activates: Bool = false) {
        let r = resolve(template, logNotes: true)
        let frames = tileFrames(r)
        let run = beginRun()
        let isCurrent: @MainActor () -> Bool = { [weak self] in self?.runs.isCurrent(run) ?? false }
        for placed in r.apps {
            guard let app = placed.piece.kind.app, all || app.opensAtStart,
                  let frame = frames[placed.piece.id] else { continue }
            let name = AppCatalog.displayName(forBundleID: app.bundleID) ?? app.bundleID
            let minimised = Visibility.opensMinimised(piece: placed.piece)
            let work: @MainActor () async -> Void = { [self] in
                openingPieces.insert(placed.piece.id)
                defer { openingPieces.remove(placed.piece.id) }
                log("Opening \(name)\u{2026}")
                if let line = await MainPaneManager.openWindow(bundleID: app.bundleID, url: app.url, frame: frame,
                                                               activates: activates, isCurrent: isCurrent) {
                    log(line)
                }
                guard isCurrent() else { return }
                recordPlacement(placed.piece)
                // The eye badge off: placed, then out of the way.
                if minimised { await MainPaneManager.minimiseFrontWindow(bundleID: app.bundleID, isCurrent: isCurrent) }
            }
            if waitsForDesktop(placed, name: name, run: run, work: work) { continue }
            Task { await work() }
        }
    }

    /// Snap Back: every App piece's front window back in its frame. Launches
    /// nothing; an app that is not running is left alone.
    func repositionApps(_ template: LayoutTemplate) async {
        let r = resolve(template, logNotes: true)
        let frames = tileFrames(r)
        let run = beginRun(carryingOver: true)
        let isCurrent: @MainActor () -> Bool = { [weak self] in self?.runs.isCurrent(run) ?? false }
        for placed in r.apps {
            guard let app = placed.piece.kind.app, let frame = frames[placed.piece.id] else { continue }
            // Still launching or parked from the start: that open places it (carried over), a second pass would only race it.
            if openingPieces.contains(placed.piece.id) || pendingApps.contains(where: { $0.pieceID == placed.piece.id }) { continue }
            let name = AppCatalog.displayName(forBundleID: app.bundleID) ?? app.bundleID
            let work: @MainActor () async -> Void = { [self] in
                if let line = await MainPaneManager.repositionFrontWindow(bundleID: app.bundleID, frame: frame, isCurrent: isCurrent) {
                    log(line)
                }
                guard isCurrent() else { return }
                recordPlacement(placed.piece)
            }
            if waitsForDesktop(placed, name: name, run: run, work: work) { continue }
            await work()
        }
    }

    /// Snap Back, after everything is back in its frame: the workspace's windows come to the top, once
    /// (R45.9). Apps first, the one that had the focus last if it is in the workspace, else the largest;
    /// then Greenroom's own windows, which take no focus. Nothing is launched or unminimised.
    func raiseWorkspace(_ template: LayoutTemplate) async {
        let r = resolve(template)
        let run = runs.number
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        func area(_ p: Placed) -> CGFloat { p.frames.ns.width * p.frames.ns.height }
        let apps = r.apps.filter { placed in
            !Visibility.opensMinimised(piece: placed.piece) && !openingPieces.contains(placed.piece.id)
                && !pendingApps.contains { $0.pieceID == placed.piece.id }
        }.sorted { a, b in
            let fa = a.piece.kind.app?.bundleID == front, fb = b.piece.kind.app?.bundleID == front
            return fa == fb ? area(a) < area(b) : fb
        }
        for placed in apps {
            guard runs.isCurrent(run), let bundleID = placed.piece.kind.app?.bundleID else { return }
            if AppCatalog.isBuiltInBrowser(bundleID) {
                if BrowserWindowController.isOpen { BrowserWindowController.activate() }
            } else if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
                AppWindowManager.raiseFrontWindow(of: app)
            } else { continue }
            try? await Task.sleep(nanoseconds: 80_000_000)   // one app is in front before the next is asked
        }
        guard runs.isCurrent(run) else { return }
        var own: [NSWindow?] = r.views.compactMap { $0.piece.kind.view }.map { MeetingViewWindows.panel(for: $0) }
        if r.chat != nil, ChatWindowController.isOpen { own.append(ChatWindowController.currentWindow) }
        if r.recordingPanel != nil { own.append(RecordingPanelController.shared.floatingWindow) }
        if r.meeting != nil, MeetingSurfaceOwner.layoutMayRaiseWindow { own.append(ParticipantGridWindowController.meetingWindow) }
        for case let window? in own where window.isVisible && !window.isMiniaturized { window.orderFrontRegardless() }
        log("Snap Windows Back: the workspace is in place and on top (\(apps.count) app\(apps.count == 1 ? "" : "s")). Nothing is held there.")
    }

    /// `open: false` is Snap Back, a display change and a live edit: re-place
    /// what is there. `open: true` also opens the apps (Apply now with another
    /// layout). The Chat moves if it is open; the Meeting is the coordinator's,
    /// because it depends on whose window the picture is in.
    func apply(_ template: LayoutTemplate, open: Bool) async {
        if open {
            openApps(template)
        } else {
            await repositionApps(template)
        }
        if ChatWindowController.isOpen, let frame = chatFrame(template) {
            ChatWindowController.setFrame(frame)
            if let chat = resolve(template).chat { recordPlacement(chat.piece) }
        }
    }

    /// End Session: closes the App pieces that say so. Only windows Greenroom
    /// opened itself - the browser is ours, and a Chromium browser's session
    /// window is remembered by id. Other apps are never closed.
    /// `only`: close just these apps (Record closes what its own Get ready opened); nil closes every one that says so.
    func closeApps(_ template: LayoutTemplate, only: Set<String>? = nil) async {
        var seen = Set<String>()
        for piece in template.allPieces {
            guard let app = piece.kind.app, app.closesOnStop, only?.contains(app.bundleID) ?? true,
                  seen.insert(app.bundleID).inserted else { continue }
            if AppCatalog.isBuiltInBrowser(app.bundleID) {
                if BrowserWindowController.isOpen {
                    BrowserWindowController.close()
                    log("Closed the Greenroom Browser window.")
                }
            } else if AppCatalog.isBrowser(app.bundleID),
                      let line = await ChromeWindowManager.closeSessionWindow(bundleID: app.bundleID) {
                log(line)
            }
        }
    }

    /// The end of a start: the largest App piece on the main display is what the
    /// teacher works in, so it takes focus. The one focus hand-off a layout makes
    /// (R45): no other trigger gets here.
    func activateLargestApp(_ template: LayoutTemplate, after trigger: PlacementTrigger) {
        guard LayoutPlacementRules.handsFocusToMainApp(trigger),
              let largest = LayoutResolver.largestAppOnMain(resolve(template)),
              let bundleID = largest.piece.kind.app?.bundleID,
              !Visibility.opensMinimised(piece: largest.piece) else { return }
        if AppCatalog.isBuiltInBrowser(bundleID) {
            BrowserWindowController.activate()
        } else {
            NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first?.activate()
        }
    }

    // MARK: Chat and Meeting (Greenroom's own windows)

    /// Puts the Chat and Greenroom's meeting window where the layout wants them.
    /// The chat moves only if it is open: it is opened at the join, and one the
    /// teacher closed is not brought back. The Meeting piece that fills a display
    /// needs no placing here: the participants window opens on that display by
    /// itself.
    ///
    /// `trigger` (R45): Start, a switch and Snap Back place everything, a hand-moved
    /// Projector and a window the owner closed included. Every other pass (a display
    /// coming or going, the Meeting coming back) only opens a piece that is not open
    /// yet and that the owner did not close: it moves or raises nothing already up.
    func placeMeetingAndChat(_ template: LayoutTemplate, hidden: Bool, trigger: PlacementTrigger) {
        let r = resolve(template, logNotes: LayoutPlacementRules.isExplicit(trigger))
        if LayoutPlacementRules.isExplicit(trigger) { OwnerClosed.ledger.explicitPass() }
        LayoutShareChoice.record(r, pushing: ShareOpening.pushesToOpenWindows(trigger))   // how each window opens, before they open
        let frames = tileFrames(r)
        defer { landOwnWindows(r, frames: frames, trigger: trigger, hidden: hidden) }
        if let piece = r.chat, let frame = frames[piece.piece.id]?.ns, ChatWindowController.isOpen,
           LayoutPlacementRules.shouldPlace(trigger, placementState(piece.piece)) {
            ChatWindowController.setFrame(frame)
            if LayoutPlacementRules.raisesPlacedWindows(trigger) { ChatWindowController.currentWindow?.orderFrontRegardless() }
            recordPlacement(piece.piece)
        }
        placeViews(r, frames: frames, hidden: hidden, trigger: trigger)
        placeRecordingPanel(r, frames: frames, trigger: trigger)
        placeRoomScreen(r, frames: frames, layoutHidden: hidden, trigger: trigger)
        // The Meeting window: a placing pass the owner asked for puts it back. Any
        // other pass leaves it; one that is not there yet is made at its rectangle
        // by the follow loop (ParticipantGridWindowController.refresh).
        let meetingState: PlacedWindowState = ParticipantGridWindowController.meetingWindowIsOpen ? .placed : .neverPlaced
        guard LayoutPlacementRules.shouldPlace(trigger, meetingState) else { return }
        guard let meeting = r.meeting else { return }
        let frame = meeting.fillsDisplay ? screen(of: meeting)?.visibleFrame ?? meeting.frames.ns : meeting.frames.ns
        if hidden, !meeting.fillsDisplay {
            ParticipantGridWindowController.hide()
        } else {
            // Snap Back never leaves it hidden; a placing pass never switches desktops.
            ParticipantGridWindowController.show(takingYouThere: false)
            ParticipantGridWindowController.place(frame: frame)
        }
    }

    /// A Record session's own windows (layouts-builder R55): the pieces `LayoutPieceModeRules` keeps in a recording. Today
    /// that is the Recording panel; the Meeting window, chat and Zoom views are skipped (a recording has no meeting). The
    /// same call serves Get ready and Snap Back, so they agree. App windows go through `openApps` / `repositionApps`.
    func placeRecordWindows(_ template: LayoutTemplate, trigger: PlacementTrigger) {
        let r = resolve(template, logNotes: LayoutPlacementRules.isExplicit(trigger))
        if LayoutPlacementRules.isExplicit(trigger) { OwnerClosed.ledger.explicitPass() }
        // How each window opens (and which apps leave the recording), as the meeting's pass does.
        LayoutShareChoice.record(r, pushing: ShareOpening.pushesToOpenWindows(trigger))
        let frames = tileFrames(r)
        defer { landOwnWindows(r, frames: frames, trigger: trigger, hidden: false) }
        if let panel = r.recordingPanel,
           LayoutPieceModeRules.isActive(kind: panel.piece.kind, inRecord: true) {
            placeRecordingPanel(r, frames: frames, trigger: trigger)
        }
        // A Self view piece places Record's self-view window at the piece's frame (the Coordinator owns the window and
        // the session-only choice; see RecordSelfViewRules.workspaceChoice). Nothing else changes when there is none.
        if let piece = r.views.first(where: { $0.piece.kind.view == .selfView }),
           LayoutPieceModeRules.isActive(kind: piece.piece.kind, inRecord: true),
           let frame = frames[piece.piece.id]?.ns,
           RecordSelfViewRules.workspaceChoice(explicitPass: LayoutPlacementRules.isExplicit(trigger)) != nil {
            onSelfViewPlaced?(frame)
        }
    }

    /// Record: a workspace's Self view piece was placed at this frame (an explicit pass).
    var onSelfViewPlaced: ((NSRect) -> Void)?

    /// The view pieces: each opens at its rectangle, or is re-placed there. Hidden
    /// (\u{2325}\u{2318}Z, "Starts hidden"), they stay away, together with the Meeting window.
    private func placeViews(_ r: Resolution, frames: [UUID: LayoutFrames], hidden: Bool, trigger: PlacementTrigger) {
        guard MeetingViewPieces.enabled else { return }
        // Only a pass the owner asked for decides hidden or shown; any other leaves the views as they are (R45.9).
        let hidden = LayoutPlacementRules.isExplicit(trigger) ? hidden : MeetingViewWindows.hiddenTogether
        MeetingViewWindows.setHiddenTogether(hidden)
        for placed in r.views {
            guard let view = placed.piece.kind.view, let frame = frames[placed.piece.id]?.ns else { continue }
            var away = hidden
            if view == .selfView, case .view(_, let startsHidden) = placed.piece.kind {
                away = SelfViewVisibility.hidden(startsHidden: startsHidden, hiddenTogether: hidden)
            }
            // Hiding is not placing: a view that should be away goes, whatever the pass.
            if away { MeetingViewWindows.hide(view); continue }
            let state: PlacedWindowState = MeetingViewWindows.isOpen(view) ? .placed : .neverPlaced
            guard LayoutPlacementRules.shouldPlace(trigger, state, ownerClosed: OwnerClosed.ledger.contains(.view(view))) else { continue }
            MeetingViewWindows.place(view, frame: frame, hidden: false)
        }
    }

    /// The Recording panel (layouts-builder R51): opens as a window of its own at its rectangle at Start, and
    /// is re-placed by the same passes as the Chat; one the owner moved stays, one the owner closed stays closed.
    /// Popped out, nothing opens (never a second copy). In the Meeting window's side column, a pass the owner asked for
    /// moves it out to its rectangle (studio-recording R135); a quiet pass leaves it.
    private func placeRecordingPanel(_ r: Resolution, frames: [UUID: LayoutFrames], trigger: PlacementTrigger) {
        guard let placed = r.recordingPanel, let frame = frames[placed.piece.id]?.ns else { return }
        let panel = RecordingPanelController.shared
        guard WindowListRules.opensAsOwnWindow(sideOpen: panel.sideOpen, poppedOpen: panel.poppedOpen,
                                               explicitPass: LayoutPlacementRules.isExplicit(trigger)),
              LayoutPlacementRules.shouldPlace(trigger, placementState(placed.piece),
                                               ownerClosed: OwnerClosed.ledger.contains(.recordingPanel)) else { return }
        if panel.sideOpen { panel.leaveSideColumn() }
        panel.show(takeKey: false, at: frame)
        recordPlacement(placed.piece)
    }

    /// The Projector: opens on its display at its rectangle, stays up from Start to Stop whatever the
    /// layout's hide does (it is the room's view, not the owner's), and closes when the layout has none, the second display is gone or it
    /// is mirrored (no second slot then; `RoomScreenRules.placement`). A display coming back opens it again,
    /// unless the owner closed it; one the owner moved by hand is put back only by an explicit pass.
    private func placeRoomScreen(_ r: Resolution, frames: [UUID: LayoutFrames], layoutHidden: Bool, trigger: PlacementTrigger) {
        // An open room says which display (`RoomScreenPlan`); a layout neither moves nor closes its window.
        guard !RoomScreen.placedByRoom else { return }
        guard let room = r.roomScreen, let frame = frames[room.piece.id]?.ns else {
            // No slot for it right now: only a pass that places, or a display change, closes it.
            if LayoutPlacementRules.isExplicit(trigger) || trigger == .displaysConnectedOrDisconnected { RoomScreen.close() }
            return
        }
        let state: PlacedWindowState = RoomScreen.isOpen ? .placed : .neverPlaced
        guard LayoutPlacementRules.shouldPlace(trigger, state, ownerClosed: OwnerClosed.ledger.contains(.projector)) else { return }
        RoomScreen.place(frame: frame, rect: room.piece.rect, screenID: room.screen.id,
                         hidden: RoomScreenRules.isHidden(layoutHidden: layoutHidden), trigger: trigger)
    }

    // MARK: Landing on the desktop, not over a full-screen app (Rule 2, owner 2026-12-15)

    /// Windows of other apps that wait until their display shows its desktop: a pending first placement.
    private struct PendingApp {
        let run: Int
        let pieceID: UUID
        let displayUUID: String
        let name: String
        let work: @MainActor () async -> Void
    }
    private var pendingApps: [PendingApp] = []
    /// Pieces whose open is running now (launching, waiting for a window).
    private var openingPieces: Set<UUID> = []
    private var desktopObserver: NSObjectProtocol?
    /// Numbers the passes that land our own windows, so a late sweep of an old pass does nothing.
    private var landingRun = PlacementRun()
    /// Windows of ours already landed or decided for this pass.
    private var landed: Set<ObjectIdentifier> = []

    private func displayName(_ screen: NSScreen) -> String { screen.localizedName }

    /// The display a frame mostly sits on.
    private func screenHolding(_ frame: NSRect) -> NSScreen? {
        NSScreen.screens.max { a, b in
            let ia = a.frame.intersection(frame), ib = b.frame.intersection(frame)
            return ia.width * ia.height < ib.width * ib.height
        }.flatMap { $0.frame.intersects(frame) ? $0 : nil }
    }

    /// Another app's window on a display that shows a full-screen app waits (no public way to pick its Space)
    /// and is placed once, when the display shows its desktop. Returns true when it was parked.
    private func waitsForDesktop(_ placed: Placed, name: String, run: Int, work: @escaping @MainActor () async -> Void) -> Bool {
        guard let screen = screen(of: placed) else { return false }
        let full = DesktopLanding.displayIsFullScreen(screen)
        let landing = WindowLandingRules.landing(trigger: .start, displayIsFullScreen: full, owner: .otherApp)
        log(WindowLandingRules.logLine(window: name, display: displayName(screen), landing: landing))
        guard landing == .wait else { return false }
        if pendingApps.isEmpty { log(WindowLandingRules.waitingNotice(display: displayName(screen))) }
        pendingApps.append(PendingApp(run: run, pieceID: placed.piece.id, displayUUID: placed.screen.id, name: name, work: work))
        watchDesktop()
        return true
    }

    private func watchDesktop() {
        guard desktopObserver == nil else { return }
        desktopObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: DesktopLanding.desktopChanged, object: nil, queue: .main) { [weak self] _ in
            // The Space animation is still running when this arrives, and the display can take a moment to report its
            // desktop: look again at about 1.5 s and 3 s while anything is still waiting, then stop.
            for delay in [0.6, 1.5, 3.0] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    MainActor.assumeIsolated { if self?.pendingApps.isEmpty == false { self?.releasePendingApps() } }
                }
            }
        }
    }

    private func stopWatchingDesktop() {
        if let desktopObserver { NSWorkspace.shared.notificationCenter.removeObserver(desktopObserver) }
        desktopObserver = nil
    }

    /// A desktop came into view: the pending windows whose display now shows its desktop are placed, once.
    private func releasePendingApps() {
        var stillWaiting: [PendingApp] = []
        for pending in pendingApps {
            guard runs.isCurrent(pending.run) else { continue }   // a carried-over run still counts
            if let screen = DisplayResolver.screen(forUUID: pending.displayUUID), DesktopLanding.displayIsFullScreen(screen) {
                stillWaiting.append(pending)
            } else {
                log("\(pending.name): the display shows its desktop now, placing it.")
                Task { await pending.work() }
            }
        }
        pendingApps = stillWaiting
        if stillWaiting.isEmpty { stopWatchingDesktop() }
    }

    /// Decides, logs and carries out where each of our own windows lands. A pass the owner asked for sends a window
    /// on a display showing a full-screen app to that display's ordinary desktop and brings the desktop into
    /// view; windows opened a moment later by that pass (views open half a second apart, the Meeting window by
    /// the follow loop) are caught by two sweeps. Any other pass only says where a window opens.
    private func landOwnWindows(_ r: Resolution, frames: [UUID: LayoutFrames], trigger: PlacementTrigger, hidden: Bool, sweep: Int? = nil) {
        if sweep == nil {
            _ = landingRun.begin()
            landed.removeAll()
            if LayoutPlacementRules.isExplicit(trigger) {
                let pass = landingRun.number
                for delay in [1.2, 3.5] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                        MainActor.assumeIsolated {
                            guard let self, self.landingRun.isCurrent(pass) else { return }
                            self.landOwnWindows(r, frames: frames, trigger: trigger, hidden: hidden, sweep: pass)
                        }
                    }
                }
            }
        }
        var targets: [(name: String, window: NSWindow?, frame: NSRect?)] = []
        if let chat = r.chat { targets.append(("The chat", ChatWindowController.isOpen ? ChatWindowController.currentWindow : nil, frames[chat.piece.id]?.ns)) }
        for placed in r.views {
            guard let view = placed.piece.kind.view else { continue }
            targets.append(("The \(view.title) view", MeetingViewWindows.panel(for: view), frames[placed.piece.id]?.ns))
        }
        if let panel = r.recordingPanel { targets.append(("The Recording panel", RecordingPanelController.shared.floatingWindow, frames[panel.piece.id]?.ns)) }
        if let meeting = r.meeting, !hidden {
            let frame = meeting.fillsDisplay ? screen(of: meeting)?.visibleFrame : meeting.frames.ns
            targets.append(("The Meeting window", ParticipantGridWindowController.meetingWindow, frame))
        }
        var fullScreen: [CGDirectDisplayID: Bool] = [:]
        for target in targets {
            guard let window = target.window, window.isVisible, let frame = target.frame, let screen = screenHolding(frame),
                  let id = DisplayResolver.displayID(of: screen), !landed.contains(ObjectIdentifier(window)) else { continue }
            let full = fullScreen[id] ?? DesktopLanding.displayIsFullScreen(screen)
            fullScreen[id] = full
            let landing = WindowLandingRules.landing(trigger: trigger, displayIsFullScreen: full, owner: .ownWindow)
            // Windows on an ordinary desktop are left to the pass; they are said once on the pass the owner asked for.
            if landing == .desktop {
                if sweep == nil, LayoutPlacementRules.isExplicit(trigger) {
                    log(WindowLandingRules.logLine(window: target.name, display: displayName(screen), landing: landing))
                }
                continue
            }
            landed.insert(ObjectIdentifier(window))
            log(WindowLandingRules.logLine(window: target.name, display: displayName(screen), landing: landing))
            DesktopLanding.land(window, at: window.frame, landing: landing, display: displayName(screen), log: log)
        }
    }

    /// Opens the Chat piece at its frame: the join of a class.
    func openChat(_ template: LayoutTemplate) {
        guard let frame = chatFrame(template) else { return }
        ChatWindowController.show(chat: chat, frame: frame)
        if let piece = resolve(template).chat { recordPlacement(piece.piece) }
    }

    /// The chat button on the meeting window: the layout's chat if there is one,
    /// else a window opened on demand and left where it lands.
    func revealChat(_ template: LayoutTemplate?) {
        if ChatWindowController.isOpen {
            ChatWindowController.reveal()
        } else {
            ChatWindowController.show(chat: chat, frame: template.flatMap { chatFrame($0) })
            if let piece = template.flatMap({ resolve($0).chat }) { recordPlacement(piece.piece) }
        }
    }
}

/// The windows the owner closed this session (`ClosedByOwner`). Written by the windows' own close paths,
/// read by the engine, cleared by an explicit pass and when the session ends.
@MainActor
enum OwnerClosed {
    static var ledger = ClosedByOwner()
}
