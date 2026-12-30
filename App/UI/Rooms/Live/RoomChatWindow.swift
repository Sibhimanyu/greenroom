//
//  RoomChatWindow.swift
//  Greenroom Rooms
//
//  The chat's own window, and the people's: the same floating panel. Over other apps, on every Space; opening it
//  takes no focus. Others never see it, as the screen capture leaves this app's windows out (StageScreenSource),
//  unless you press its pill (People, Chat, Questions: `RoomShareSeen`). It remembers its place and size on each
//  display.
//

import AppKit
import SwiftUI

@MainActor final class RoomFloatingWindow: NSObject, NSWindowDelegate {
    nonisolated static let chatIdentifier = "rooms.chat"
    nonisolated static let peopleIdentifier = "rooms.people"
    static let corner = RoomsFrost.windowCorner

    nonisolated static let chatPlacesKey = "rooms.chatWindow.places"
    nonisolated static let peoplePlacesKey = "rooms.participantsWindow.places"
    nonisolated static let recordingPlacesKey = "rooms.recordingWindow.places"
    nonisolated static let questionsPlacesKey = "rooms.questionsWindow.places"
    nonisolated static let feedbackPlacesKey = "rooms.feedbackWindow.places"
    nonisolated static let audiencePlacesKey = "rooms.audienceWindow.places"
    nonisolated static let reactionsPlacesKey = "rooms.reactionsWindow.places"

    struct Kind {
        let identifier: String
        let title: String
        let placesKey: String
        let size: CGSize
        let smallest: CGSize
        /// Its page has one height, so it opens that tall; a list keeps the height it was left at.
        var fits = false
        /// Has the pill that shows it on your share (the table's `mayBeShared`). Not the recording and audience
        /// windows: they hold the shared picture itself, which would be a tunnel of screens.
        var offersSeen = false
        var window: RoomWindowKind { offersSeen ? .sharedPanel : .panel }
        /// Only pictures: a drag anywhere on it moves it. Else its top row does.
        var dragsAnywhere = false
        /// A press let go on its header leaves a line in the log: what it did, or nothing (`did`).
        var tellsPresses = false
    }
    static let chat = Kind(identifier: chatIdentifier, title: "Chat", placesKey: chatPlacesKey,
                           size: RoomChatPlacement.size, smallest: RoomChatPlacement.smallest,
                           offersSeen: true)
    static let people = Kind(identifier: peopleIdentifier, title: RoomPanel.people.title, placesKey: peoplePlacesKey,
                             size: RoomChatPlacement.size, smallest: RoomChatPlacement.smallest, offersSeen: true)

    /// Where the next one opens, while your second display is left empty.
    static var preferred: NSScreen?

    /// The one note of which displays are showing the audience screen or your second display. No window of ours opens
    /// there, and one that is up moves off as a display comes into use (`RoomBarPlacement.window`).
    private static var audienceOn: Set<UInt32> = []
    private static var secondOn: UInt32?
    private static let all = NSHashTable<RoomFloatingWindow>.weakObjects()

    static func keepOff(audience: [String], second: String?) {
        func id(_ uuid: String) -> UInt32? {
            DisplayResolver.screen(forUUID: uuid).flatMap(DisplayResolver.displayID(of:))
        }
        let before = used
        audienceOn = Set(audience.compactMap(id))
        secondOn = second.flatMap(id)
        guard used != before else { return }
        for window in all.allObjects { window.moveOff(before: before) }
    }

    private static var used: Set<UInt32> { audienceOn.union(secondOn.map { [$0] } ?? []) }

    /// `wanted`, unless it is in use; then the toolbar's choice.
    private static func allowed(_ wanted: NSScreen) -> NSScreen {
        let screens = NSScreen.screens
        let id = RoomBarPlacement.window(
            wanted: displayID(wanted), laptop: screens.map(displayID).first { CGDisplayIsBuiltin($0) != 0 },
            present: screens.map(displayID), audience: audienceOn, second: secondOn)
        return screens.first { displayID($0) == id } ?? wanted
    }

    private static func displayID(_ screen: NSScreen) -> UInt32 { DisplayResolver.displayID(of: screen) ?? 0 }

    private func moveOff(before: Set<UInt32>) {
        guard let panel, !panel.isResizing, !panel.isPressed, let screen = panel.screen,
              RoomBarPlacement.movesOff(Self.displayID(screen), used: Self.used, before: before) else { return }
        let target = Self.allowed(screen)
        guard target != screen else { return }
        let had = RoomChatPlacement.saved(panel.frame, screen: screen.visibleFrame)
        panel.setFrame(RoomChatPlacement.frame(saved: had, screen: target.visibleFrame, size: panel.frame.size,
                                               smallest: kind.smallest), display: true)
        overlay.follow()
    }

    /// Closing it brings what it shows back into the room.
    var closedByPerson: () -> Void = {}
    /// A window whose place the room keeps, not the Mac: where it opens on a screen, and where it now is.
    var keptFrame: ((CGRect) -> CGRect)?
    /// The frame, the screen's, and whether a person has sized it.
    var keepFrame: ((CGRect, CGRect, Bool) -> Void)?
    /// For a window that fits what it holds: an edge is being dragged (its size), and was let go (from, to, screen).
    var resizing: ((CGSize) -> Void)?
    var sizedByEdge: ((CGRect, CGRect, CGRect) -> Void)?
    /// Being moved to its kept frame: the frames on the way are nobody's choice.
    private var placing = false
    /// Everyone came to see it, or no longer can.
    var outChanged: (Bool) -> Void = { _ in }
    var isOut: Bool { shown.look.out }

    /// Borderless, for its round corners; it still takes typing, and ⌘W.
    private final class Panel: RoomsMadePanel {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
        override func performClose(_ sender: Any?) { _ = delegate?.windowShouldClose?(self) }
        /// A window with no close button of AppKit\u{2019}s has its Close (\u{2318}W) greyed out unless it says otherwise.
        override func validateMenuItem(_ item: NSMenuItem) -> Bool {
            item.action == #selector(NSWindow.performClose(_:)) || super.validateMenuItem(item)
        }

        var dragsAnywhere = false
        /// Where its header's buttons are, once drawn.
        var controls: CGRect?
        private let drag = RoomWindowDrag()
        private let resize = RoomWindowResize()
        /// An edge is held: nothing else may set the frame.
        var isResizing: Bool { resize.isOn }
        /// A drag of an edge sized it, and was let go: from this frame.
        var sized: (CGRect) -> Void = { _ in }
        private var before = CGRect.zero
        /// A button of the mouse is down in it: it does not change its own size or place until it is let go, or what
        /// is pressed goes from under the pointer.
        private(set) var isPressed = false
        /// A press on the header was let go without moving the window: where, from the top left. Told before the page.
        var headerLetGo: ((CGPoint) -> Void)?
        /// Kept here: a hosting view as the content puts the window's own `minSize` back to nothing.
        var smallest = CGSize.zero

        /// The window is going: the pointer is nobody's edge any more.
        func letGoOfPointer() { resize.point(nil) }

        override func sendEvent(_ event: NSEvent) {
            notePress(event)
            // First: what hears the press let go, an edge's drag too, may size the window.
            switch event.type {
            case .leftMouseDown, .rightMouseDown, .otherMouseDown: isPressed = true
            case .leftMouseUp, .rightMouseUp, .otherMouseUp: isPressed = false
            default: break
            }
            // The sheets over a shown window wait, as for any live resize.
            if resize.takes(event, of: self, smallest: smallest, began: {
                before = frame
                NotificationCenter.default.post(name: NSWindow.willStartLiveResizeNotification, object: self)
            }, ended: { sized(before) }) { return }
            if drag.takes(event, of: self, anywhere: dragsAnywhere, controls: controls, send: { super.sendEvent($0) }) { return }
            let top = CGPoint(x: event.locationInWindow.x, y: frame.height - event.locationInWindow.y)
            if event.type == .leftMouseUp, top.y >= 0, top.y <= RoomHeaderPress.height { headerLetGo?(top) }
            super.sendEvent(event)
        }
    }

    private final class Host: NSHostingView<AnyView> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    private let kind: Kind
    private var panel: Panel?
    /// What the header press just let go has done, as its owner says.
    private var acted: String?
    private var host: Host?
    private var sizedByPerson = false
    private let shown = RoomSeenShown()
    private var number = 0
    private var place: RoomSeenPlace?
    private let overlay = RoomSeenOverlay()

    init(_ kind: Kind) {
        self.kind = kind
        super.init()
        Self.all.add(self)
    }

    var isUp: Bool { panel != nil }
    var panelWindow: NSWindow? { panel }

    /// Opens it, or draws it again.
    func show(_ page: AnyView) {
        var framed = AnyView(page.ignoresSafeArea().roomsMenuHost().roomsBase().environment(\.roomsFrostable, true)
            .environment(\.roomsOnGlass, true))
        if kind.offersSeen {
            framed = AnyView(RoomSeenFrame(shown: shown, page: framed,
                                           press: { [weak self] in
                                               self?.did("the share pill")
                                               self.map { RoomFrost.seen.press($0.number) }
                                           },
                                           placed: { [weak self] in self?.placed($0) }))
        }
        if kind.fits {
            framed = AnyView(framed.environment(\.roomsFitWindow) { [weak self] short in self?.grow(by: short) })
        }
        if let host {
            host.rootView = framed
            return
        }
        let screen = Self.allowed(Self.preferred ?? NSApp.keyWindow?.screen ?? NSScreen.main ?? NSScreen.screens[0])
        let frame = keptFrame?(screen.visibleFrame)
            ?? RoomChatPlacement.frame(saved: places[Self.number(screen)], screen: screen.visibleFrame,
                                       size: kind.size, smallest: kind.smallest)
        let made = RoomsWindows.make(Panel.self, kind.window, contentRect: frame,
                                     styleMask: [.borderless, .resizable, .nonactivatingPanel])
        made.title = kind.title
        made.identifier = NSUserInterfaceItemIdentifier(kind.identifier)
        // Our own drag (`Panel`): AppKit's needs a view that says it can be moved by, and a page has none.
        made.isMovableByWindowBackground = false
        made.dragsAnywhere = kind.dragsAnywhere
        if kind.tellsPresses { made.headerLetGo = { [weak self] at in self?.headerLetGo(at) } }
        made.hidesOnDeactivate = false
        made.tabbingMode = .disallowed
        made.becomesKeyOnlyIfNeeded = true
        made.appearance = NSAppearance(named: .aqua)
        made.smallest = kind.smallest
        made.hasShadow = true
        let host = Host(rootView: framed)
        // The window keeps its own size, not what the page would like.
        host.sizingOptions = []
        made.contentView = host
        // Said while the app is not in front and the panel not key, so an edge can show its pointer.
        made.acceptsMouseMovedEvents = true
        host.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways,
                                                                   .inVisibleRect], owner: host, userInfo: nil))
        made.sized = { [weak self] was in
            guard let self, let sized = self.sizedByEdge, let panel = self.panel, let screen = panel.screen
            else { self?.resized(); return }
            sized(was, panel.frame, screen.visibleFrame)
            self.takeKeptFrame(smooth: true)
            panel.invalidateShadow()
        }
        made.setFrame(frame, display: false)
        // After the content, which would undo it: for whatever else asks.
        made.minSize = kind.smallest
        made.delegate = self
        panel = made
        self.host = host
        sizedByPerson = false
        RoomFrost.install(in: made, ground: Brand.quiet)
        Self.round(made)
        made.orderFrontRegardless()
        made.invalidateShadow()
        // Not in the picture until its pill is pressed, whatever was chosen for other windows.
        number = made.windowNumber
        if number > 0 {
            ShareVisibleWindows.remove(number)
            if kind.offersSeen { RoomFrost.seen.opened(number, name: kind.identifier) { [weak self] in self?.drawn($0) } }
        }
    }

    var isResizing: Bool { panel?.isResizing == true }

    /// A button of the window did its work; the owner says which.
    func did(_ what: String) { acted = what }

    private func headerLetGo(_ at: CGPoint) {
        acted = nil
        guard let panel else { return }
        let size = panel.frame.size, onButtons = panel.controls?.contains(at) == true
        let pill = shown.look.pill.map { "\($0)" } ?? "none", out = shown.look.out
        // A moment later: the page acts after it has heard the press let go.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self else { return }
            CoordinatorController.sessionLog(RoomHeaderPress.words(window: self.kind.title, did: self.acted, at: at,
                                                                   size: size, onButtons: onButtons, pill: pill, out: out))
        }
    }

    /// What it holds may ask for another size: taken at once it does, unless a button is down in the window.
    func followKeptSize() {
        guard let panel, !placing, !panel.isPressed, let screen = panel.screen,
              let want = keptFrame?(screen.visibleFrame),
              abs(want.width - panel.frame.width) > 0.5 || abs(want.height - panel.frame.height) > 0.5 else { return }
        takeKeptFrame(smooth: true)
    }

    /// The window takes its kept frame.
    func takeKeptFrame(smooth: Bool = false) {
        guard let panel, !panel.isResizing, !panel.isPressed, let screen = panel.screen ?? NSScreen.main, let frame = keptFrame?(screen.visibleFrame)
        else { return }
        // The size taken now is not one you gave: only your own next drag of its edge is.
        sizedByPerson = false
        guard smooth, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            panel.setFrame(frame, display: true, animate: false)
            panel.invalidateShadow()
            overlay.follow()
            return
        }
        placing = true
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.22
            panel.animator().setFrame(frame, display: true)
        }, completionHandler: {
            MainActor.assumeIsolated { [weak self] in
                self?.placing = false
                self?.panel?.invalidateShadow()
                self?.overlay.follow()
            }
        })
    }

    /// Takes it off your share, if it is on it.
    func hideFromShare() {
        RoomFrost.seen.setAside(number)
    }

    private func drawn(_ look: RoomSeenLook) {
        let was = shown.look.out
        shown.look = look
        guard let panel else { return }
        RoomFrost.show(panel)
        overlayAgain()
        if look.out != was { outChanged(look.out) }
    }

    private func placed(_ place: RoomSeenPlace) {
        // A turn later: it is said while the page is being laid out.
        DispatchQueue.main.async { [weak self] in
            self?.place = place
            self?.panel?.controls = place.frame
            self?.overlayAgain()
        }
    }

    private func overlayAgain() {
        guard let panel, shown.look.out, let place else { return overlay.hide() }
        let number = number
        overlay.show(over: panel, controls: AnyView(RoomSeenCluster(
            state: shown.look.pill, markOnly: place.markOnly, press: { RoomFrost.seen.press(number) },
            putBack: place.putBack, close: place.close)), at: place.frame)
    }

    /// Asked for again while it is already up: it comes to the top, so a press is never answered by nothing.
    func front() {
        guard let panel else { return }
        if !panel.isResizing, let moved = RoomChatPlacement.brought(
            panel.frame, screens: NSScreen.screens.sorted { !Self.used.contains(Self.displayID($0))
                && Self.used.contains(Self.displayID($1)) }.map(\.visibleFrame)) {
            panel.setFrame(moved, display: true)
        }
        panel.orderFrontRegardless()
        overlay.follow()
    }

    /// Gone without saying the person closed it.
    func close() {
        guard let panel else { return }
        remember()
        // Off the list before anything else.
        RoomFrost.seen.closed(number)
        overlay.hide()
        let wasOut = shown.look.out
        shown.look = RoomSeenLook()
        place = nil
        panel.delegate = nil
        panel.letGoOfPointer()
        // Not ours before it leaves the screen: what hears it go must find no window here.
        self.panel = nil
        host = nil
        placing = false
        panel.orderOut(nil)
        if wasOut { outChanged(false) }
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        close()
        closedByPerson()
        return false
    }

    /// The page is taller or shorter than the window: it follows, until a person has set its height.
    private func grow(by short: CGFloat) {
        // A turn later: it is said while the page is being laid out.
        DispatchQueue.main.async { [weak self] in
            guard let self, let panel = self.panel, !panel.isResizing, !panel.isPressed, let screen = panel.screen, !self.sizedByPerson, abs(short) >= 1
            else { return }
            let fitted = RoomChatPlacement.fitted(panel.frame, height: panel.frame.height + short,
                                                  screen: screen.visibleFrame, smallest: self.kind.smallest)
            if abs(fitted.height - panel.frame.height) >= 1 { panel.setFrame(fitted, display: true) }
        }
    }

    // The sheets over a shown window follow it themselves (`RoomSeenFollow`).
    func windowDidMove(_ notification: Notification) { if !placing { remember() } }
    func windowDidResize(_ notification: Notification) {
        if let panel, panel.isResizing { resizing?(panel.frame.size) }
    }
    func windowDidEndLiveResize(_ notification: Notification) { resized() }

    private func resized() {
        sizedByPerson = true
        remember()
        panel?.invalidateShadow()
    }

    private func remember() {
        guard let panel, panel.isVisible, let screen = panel.screen else { return }
        if let keepFrame { return keepFrame(panel.frame, screen.visibleFrame, sizedByPerson) }
        var all = places
        all[Self.number(screen)] = RoomChatPlacement.saved(panel.frame, screen: screen.visibleFrame)
        UserDefaults.standard.set(all, forKey: kind.placesKey)
    }

    private var places: [String: [Double]] {
        UserDefaults.standard.dictionary(forKey: kind.placesKey) as? [String: [Double]] ?? [:]
    }

    private static func number(_ screen: NSScreen) -> String {
        String((screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0)
    }

    private static func round(_ window: NSWindow) {
        guard let frame = window.contentView?.superview else { return }
        let radius = corner
        frame.wantsLayer = true
        frame.layer?.cornerRadius = radius
        frame.layer?.cornerCurve = .continuous
        frame.layer?.masksToBounds = true
        // A layer's corners do not clip a blur of what is behind the window; its mask does.
        let side = radius * 2 + 1
        let mask = NSImage(size: NSSize(width: side, height: side), flipped: false) { rect in
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        mask.resizingMode = .stretch
        for case let blur as NSVisualEffectView in frame.subviews { blur.maskImage = mask }
    }
}

extension RoomFloatingWindow {
    nonisolated static let questionsIdentifier = "rooms.questionsPanel"
    nonisolated static let feedbackIdentifier = "rooms.feedbackPanel"
    nonisolated static let audienceIdentifier = "rooms.audiencePanel"
    nonisolated static let reactionsIdentifier = "rooms.reactionsPanel"
    nonisolated static let facesIdentifier = "rooms.faces"
    static let faces = Kind(identifier: facesIdentifier, title: RoomPanel.faces.title, placesKey: "rooms.facesWindow.places",
                            size: RoomFacesRules.smallest, smallest: RoomFacesRules.smallest, offersSeen: true, dragsAnywhere: true,
                            tellsPresses: true)
    static let questions = Kind(identifier: questionsIdentifier, title: RoomPanel.questions.title,
                                placesKey: questionsPlacesKey, size: RoomChatPlacement.size,
                                smallest: RoomChatPlacement.smallest, offersSeen: true)
    static let feedback = Kind(identifier: feedbackIdentifier, title: RoomPanel.feedback.title,
                               placesKey: feedbackPlacesKey, size: RoomChatPlacement.size,
                               smallest: RoomChatPlacement.smallest)
    static let audience = Kind(identifier: audienceIdentifier, title: RoomPanel.audience.title,
                               placesKey: audiencePlacesKey, size: CGSize(width: 368, height: 620),
                               smallest: CGSize(width: 320, height: 240), fits: true)
    static let reactions = Kind(identifier: reactionsIdentifier, title: RoomPanel.reactions.title,
                                placesKey: reactionsPlacesKey, size: RoomChatPlacement.size,
                                smallest: RoomChatPlacement.smallest)
}

/// How this window is drawn, for its page.
@MainActor private final class RoomSeenShown: ObservableObject {
    @Published var look = RoomSeenLook()
}

private struct RoomSeenFrame: View {
    @ObservedObject var shown: RoomSeenShown
    let page: AnyView
    let press: () -> Void
    let placed: (RoomSeenPlace) -> Void

    var body: some View {
        page.environment(\.roomsSeen, RoomsSeen(look: shown.look, press: press, placed: placed))
    }
}
