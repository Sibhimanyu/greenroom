//
//  LiveRoomPeopleScreen.swift
//  Greenroom Rooms
//
//  A screen of yours: an ordinary window (title bar, macOS's three buttons) that opens filling its display, without
//  taking the keyboard or coming in front. After that only you move or size it, and where you leave it is kept per
//  room, screen and display. A full screen left that way is asked back only once the displays are still
//  (`RoomMineFull`). One a display, each with its own pieces. The recording and the share leave it out, as
//  all of Greenroom's windows.
//

import AppKit
import SwiftUI

/// Every private display\u{2019}s window, kept as the rules say.
@MainActor final class LiveRoomPeopleScreens {
    var talking: () -> Set<String> = { [] }
    private let coordinator: CoordinatorController
    private var windows: [String: LiveRoomPeopleScreen] = [:]
    private var model: RoomModel?
    private var actions = RoomActions()
    private var displays: [RoomMineDisplay] = []
    /// The windows you closed.
    private(set) var shut = RoomMineShut()
    /// A window was closed by you: the cards say so.
    var changed: () -> Void = {}

    init(coordinator: CoordinatorController) { self.coordinator = coordinator }

    func update(_ m: RoomModel, actions: RoomActions) {
        model = m
        self.actions = actions
        for window in windows.values { window.update(m, actions: actions) }
    }

    func show(_ displays: [RoomMineDisplay]) {
        self.displays = displays
        shut.plugged { DisplayResolver.screen(forUUID: $0) != nil }
        for (id, window) in windows where !displays.contains(where: { $0.id == id }) || shut.isShut(id) {
            window.show(on: nil)
            windows[id] = nil
        }
        // Left empty, one stays the plain desktop, and our pop-out windows open there.
        RoomFloatingWindow.preferred = displays.first { $0.pieces.isEmpty }
            .flatMap { DisplayResolver.screen(forUUID: $0.id) }
        for display in displays where !shut.isShut(display.id) {
            let window = windows[display.id] ?? LiveRoomPeopleScreen(coordinator: coordinator, display: display)
            window.talking = { [weak self] in self?.talking() ?? [] }
            window.closedByPerson = { [weak self] in self?.close(display.id) }
            window.display = display
            if windows[display.id] == nil {
                windows[display.id] = window
                if let model { window.update(model, actions: actions) }
            }
            window.show(on: DisplayResolver.screen(forUUID: display.id))
        }
    }

    /// A press on the card of one screen of yours.
    func press(_ role: String, _ press: RoomMineWindowPress) {
        let mine = (model?.audience?.known ?? []).filter { $0.isHere && $0.role == role }.map(\.id)
        for id in mine {
            switch press {
            case .open:
                shut.open(id)
                show(displays)
                windows[id]?.front()
            case .show: windows[id]?.front()
            case .close: close(id)
            }
        }
    }

    private func close(_ display: String) {
        shut.shut(display)
        show(displays)
        changed()
    }

    func roomGone() {
        shut.roomGone()
        show([])
        model = nil
    }
}

@MainActor final class LiveRoomPeopleScreen {
    fileprivate final class State: RoomWindowState {
        @Published var people = RoomPeopleWindowContent()
        let pictures = RoomLivePictures()
        @Published var shared = false
        @Published var title = ""
        @Published var isFull = false
        var shown: [String: Int] = [:]
    }

    private struct Root: View {
        @ObservedObject var state: State
        var body: some View {
            if let model = state.model {
                VStack(spacing: 0) {
                // The window\u{2019}s buttons have a strip of their own; in full screen there is none.
                if !state.isFull {
                    Text(state.title).font(.rooms(.small, .semibold)).foregroundStyle(Brand.muted).lineLimit(1)
                        .frame(maxWidth: .infinity).padding(.horizontal, 90).frame(height: LiveRoomPeopleScreen.bar)
                        .allowsHitTesting(false)
                }
                SecondDisplayView(model: model, actions: state.actions, people: state.people, pictures: state.pictures,
                                  recording: AnyView(recording(model)), shared: state.shared,
                                  appeared: { state.shown[$0, default: 0] += 1 },
                                  left: { state.shown[$0, default: 0] -= 1 })
                    .roomsMenuHost()
                }
                .background { ZStack { Brand.ground; RoomWindowGrab() } }
                .background { RoomsWindowChrome(height: LiveRoomPeopleScreen.bar) }
                .ignoresSafeArea()
            }
        }

        let coordinator: CoordinatorController

        /// The recorded picture and its choices. While the recording is your view, picking a layout (or its own
        /// window) makes it separate, so your view becomes the grid.
        private func recording(_ model: RoomModel) -> some View {
            var actions = state.actions
            if model.separate == nil {
                let separate = actions.recordSeparately
                let choose = actions.chooseRecordingMode, popOut = actions.recordingPanelPopOut
                actions.chooseRecordingMode = { separate(true); choose($0) }
                actions.recordingPanelPopOut = { separate(true); popOut() }
            }
            return RoomRecordingPanel(model: model, actions: actions) { LiveRoomPicture(coordinator: coordinator) }
                .environment(\.roomsNextPicture, LiveRoomNextPicture.handed(coordinator))
        }
    }

    private final class Host<Content: View>: NSHostingView<Content> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    /// Who is talking, from the room's own clock.
    var talking: () -> Set<String> = { [] }
    private let converter = RoomFrameConverter<CVPixelBuffer> { $0 }
    private let ownQueue = DispatchQueue(label: "rooms.secondDisplay.own", qos: .userInitiated)
    private var makingOwn = false
    private let coordinator: CoordinatorController
    fileprivate let state = State()
    private var window: NSWindow?
    private lazy var keeper = Keeper(self)
    /// Where this window\u{2019}s place is kept (`RoomMineWindowRules.key`): the screen the display has now.
    private var placeKey: String {
        guard let model = latest?.model else { return "" }
        let role = model.audience?.known.first { $0.id == display.id }?.role ?? ""
        return RoomMineWindowRules.key(room: model.room.id, role: role, display: display.id)
    }
    /// You moved or sized it yourself this time: it is left where you have it.
    private var movedByYou = false
    /// A drag of yours began: its last move can be said after the mouse is up.
    fileprivate var dragging = false
    private static let placesKey = "rooms.myScreen.places"
    var closedByPerson: () -> Void = {}
    static let bar: CGFloat = 44
    private var clock: RoomsSeenTicks?
    private var screen: NSScreen?
    /// You are leaving full screen yourself: only then is that kept.
    fileprivate var leftByYou = false
    /// Set while a kept full screen is being put back: what macOS does to the window meanwhile is not remembered.
    private var restoring: Task<Void, Never>?
    fileprivate var enteredFull = false

    /// Which display this is, and what it holds.
    var display: RoomMineDisplay
    private var latest: (model: RoomModel, actions: RoomActions)?
    /// A person\u{2019}s card on this display, never the one in the room.
    private let card = RoomWindowCard()

    init(coordinator: CoordinatorController, display: RoomMineDisplay) {
        self.coordinator = coordinator
        self.display = display
        card.changed = { [weak self] in self?.draw() }
    }

    /// The display it is on now, which you may have dragged it to, is in the share.
    private var isShared: Bool {
        RoomFrost.seen.share.shows(display: window?.screen.flatMap(Self.uuid) ?? display.id)
    }

    /// The room as it is now, and its presses.
    func update(_ m: RoomModel, actions: RoomActions) {
        latest = (m, actions)
        draw()
        place()
    }

    /// The screen it fills, or none.
    func show(on screen: NSScreen?) {
        self.screen = screen
        draw()
        place()
    }

    /// The room as this display has it: its own pieces and layout, and its own choice of them.
    private func draw() {
        guard var (m, actions) = latest else { return }
        let id = display.id
        m.audience?.ticked = display.pieces
        m.audience?.peopleDisplayID = id
        m.room.setup?.mineLayout = display.own
        m.room.setup?.uses?.pieces = display.pieces
        let showOn = actions.audience.showOn
        actions.audience.pieces = { showOn(id, .mine($0, own: $1)) }
        state.shared = isShared
        if state.shared { card.forget() }
        var pressed = card.actions(actions, room: m)
        pressed.closeCard = pressed.closePerson
        // Remove asks, and Message writes, in the room\u{2019}s own window: it comes to the front with them.
        let menu = actions.personMenu, unfold = actions.unfold
        pressed.personMenu = { [weak self] id, entry in
            menu(id, entry)
            guard entry == .remove || entry == .message else { return }
            unfold()
            self?.coordinator.bringMainWindowForward()
        }
        state.actions = pressed
        state.show(card.model(m))
    }

    private func place() {
        let ticked = state.model?.audience?.ticked ?? []
        guard let screen, let model = state.model, !ticked.isEmpty else { return close() }
        // Pictures are asked of the meeting only while the tiles are here.
        demand(ticked.contains(.speaker) || ticked.contains(.everyone))
        if let window {
            // Yours to move and size: only one that no display shows any of is brought back.
            if !window.styleMask.contains(.fullScreen),
               let back = RoomMineWindowRules.rescued(window.frame, own: screen.visibleFrame,
                                                      screens: NSScreen.screens.map(\.frame), movedByYou: movedByYou) {
                window.setFrame(back, display: true)
                CoordinatorController.sessionLog("Screens: had to put my screen back on its display.")
            }
            name(window, model)
        } else {
            open(on: screen, model)
        }
        refresh()
    }

    private func name(_ window: NSWindow, _ model: RoomModel) {
        let role = model.audience?.known.first { $0.id == display.id }?.given ?? .mine("")
        let title = RoomScreenRoles.title(role, in: (model.room.setup ?? RoomSetup()).myScreens)
        state.title = title
        guard window.title != title else { return }
        window.title = title
        NSApp.changeWindowsItem(window, title: title, filename: false)
    }

    private func open(on screen: NSScreen, _ model: RoomModel) {
        (movedByYou, dragging) = (false, false)
        let kept = RoomMineWindowRules.Kept(stored: Self.places[placeKey])
        var free: [String: CGRect] = [:]
        for one in NSScreen.screens {
            if let id = Self.uuid(one) { free[id] = one.visibleFrame }
        }
        free[display.id] = screen.visibleFrame
        // Kept full: an ordinary window filling the display it was on, until it is asked into full screen.
        let filled = kept.flatMap { $0.full ? screen.visibleFrame : nil }
        let frame = filled ?? RoomMineWindowRules.opening(kept, own: display.id, free: free) ?? screen.visibleFrame
        let made = RoomsWindows.window(.myScreen, contentRect: frame,
                                       styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView])
        made.identifier = NSUserInterfaceItemIdentifier("rooms.peopleScreen")
        made.tabbingMode = .disallowed
        made.appearance = NSAppearance(named: .aqua)
        made.isRestorable = false
        let host = Host(rootView: Root(state: state, coordinator: coordinator))
        host.sizingOptions = []
        made.contentView = host
        made.minSize = RoomMineWindowRules.smallest
        RoomsWindowChrome.apply(to: made, height: Self.bar)
        made.setFrame(frame, display: false)
        made.delegate = keeper
        window = made
        // Behind what you work in, and without the keyboard.
        made.order(.below, relativeTo: 0)
        NSApp.addWindowsItem(made, title: made.title, filename: false)
        name(made, model)
        if kept?.full == true { restoreFullScreen(made) }
        clock = RoomsSeenTicks(made) { [weak self] in self?.refresh() }
    }

    private func restoreFullScreen(_ made: NSWindow) {
        enteredFull = false
        restoring = Task { @MainActor [weak self, weak made] in
            let pause = { try? await Task.sleep(nanoseconds: UInt64(RoomMineFull.check * 1_000_000_000)) }
            await pause()
            guard await DisplayMonitor.shared.awaitQuiet(quietFor: RoomMineFull.still, timeout: 60),
                  !Task.isCancelled, let self, let window = made else { self?.restoring = nil; return }
            let home = window.frame
            var asks = 0, waits = 0
            var step = RoomMineFull.Step.ask
            while true {
                switch step {
                case .ask:
                    asks += 1
                    waits = 0
                    self.enteredFull = false
                    // You got there first.
                    if !window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) } else { self.enteredFull = true }
                case .wait: waits += 1
                case .leave, .putBack:
                    if step == .putBack {
                        if window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
                        window.setFrame(home, display: true)
                        self.state.isFull = false
                        CoordinatorController.sessionLog("Screens: full screen did not take; my screen is an ordinary window.")
                    }
                    self.restoring = nil
                    return
                }
                await pause()
                if Task.isCancelled { return }
                step = RoomMineFull.after(full: window.styleMask.contains(.fullScreen), entered: self.enteredFull,
                                          home: !LayoutResolver.differs(window.frame, from: home, tolerance: 0.5), asks: asks, waits: waits)
            }
        }
    }

    /// You moved, sized or left it yourself: what you do stands.
    fileprivate func stopRestoring() {
        restoring?.cancel()
        restoring = nil
    }

    /// Asked for from its card.
    func front() {
        guard let window else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }

    private func close() {
        demand(false)
        stopRestoring()
        guard let window else { return }
        clock?.stop()
        clock = nil
        // Not ours before it goes: what it says on the way is nobody\u{2019}s choice.
        window.delegate = nil
        self.window = nil
        NSApp.removeWindowsItem(window)
        window.close()
        state.isFull = false
        state.pictures.clear()
        state.shown = [:]
        converter.reset()
        makingOwn = false
    }

    /// A move or a size just said: kept only if it is yours.
    fileprivate func changed() {
        guard let window else { return }
        let event = NSApp.currentEvent
        let clicked = event.map { $0.window === window && [.leftMouseDown, .leftMouseUp, .keyDown].contains($0.type)
            && ProcessInfo.processInfo.systemUptime - $0.timestamp < 1 } ?? false
        guard RoomMineWindowRules.byYou(liveResize: window.inLiveResize, mouseDown: NSEvent.pressedMouseButtons != 0,
                                        clicked: clicked || dragging) else { return }
        if NSEvent.pressedMouseButtons == 0 { dragging = false }
        movedByYou = true
        remember()
    }

    /// Where it was left, for the next time. `full` nil: as it is kept, with the place it now has.
    fileprivate func remember(full: Bool? = nil) {
        if restoring != nil && full != true { return }
        // With its display going, macOS moves it: that is nobody\u{2019}s choice either.
        guard let window, window.isVisible, !window.isMiniaturized, DisplayResolver.screen(forUUID: display.id) != nil,
              let screen = window.screen,
              let on = Self.uuid(screen) else { return }
        var all = Self.places
        var kept = RoomMineWindowRules.Kept(stored: all[placeKey])
            ?? .init(at: RoomChatPlacement.saved(screen.visibleFrame, screen: screen.visibleFrame), on: on)
        if let full { kept.full = full }
        // In full screen, or on its way, its frame is the display\u{2019}s, not one you gave it.
        if full == nil && !state.isFull && !window.styleMask.contains(.fullScreen) {
            kept.at = RoomChatPlacement.saved(window.frame, screen: screen.visibleFrame)
            kept.on = on
            kept.full = false
        }
        all[placeKey] = kept.stored
        UserDefaults.standard.set(all, forKey: Self.placesKey)
    }

    private static var places: [String: Any] { UserDefaults.standard.dictionary(forKey: placesKey) ?? [:] }

    private static func uuid(_ screen: NSScreen) -> String? {
        DisplayResolver.displayID(of: screen).flatMap(DisplayResolver.uuidString(for:))
    }

    private final class Keeper: NSObject, NSWindowDelegate {
        private weak var owner: LiveRoomPeopleScreen?
        init(_ owner: LiveRoomPeopleScreen) { self.owner = owner }

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            owner?.closedByPerson()
            return false
        }
        func windowDidMove(_ notification: Notification) { owner?.changed() }
        func windowDidResize(_ notification: Notification) { owner?.changed() }
        func windowDidEndLiveResize(_ notification: Notification) { owner?.changed() }
        func windowWillEnterFullScreen(_ notification: Notification) { owner?.state.isFull = true }
        func windowDidEnterFullScreen(_ notification: Notification) {
            owner?.enteredFull = true
            owner?.remember(full: true)
        }
        func windowDidFailToEnterFullScreen(_ window: NSWindow) { owner?.state.isFull = false }
        func windowWillMove(_ notification: Notification) {
            // Said only for a move of yours.
            owner?.stopRestoring()
            owner?.dragging = true
        }
        func windowWillStartLiveResize(_ notification: Notification) { owner?.stopRestoring() }
        func windowWillExitFullScreen(_ notification: Notification) {
            owner?.state.isFull = false
            owner?.leftByYou = false
            // A press or a key just now: your own leaving, not macOS dropping it.
            if let event = NSApp.currentEvent, [.leftMouseDown, .leftMouseUp, .keyDown].contains(event.type),
               ProcessInfo.processInfo.systemUptime - event.timestamp < 1 {
                owner?.stopRestoring()
                owner?.leftByYou = true
            }
        }
        func windowDidExitFullScreen(_ notification: Notification) {
            guard owner?.leftByYou == true else { return }
            owner?.remember(full: false)
            owner?.remember()
        }
    }

    private var demanding = false

    private func demand(_ wanted: Bool) {
        guard wanted != demanding else { return }
        demanding = wanted
        if wanted { RoomPeopleScreenDemand.askers.insert("people screen \(display.id)") }
        else { RoomPeopleScreenDemand.askers.remove("people screen \(display.id)") }
        coordinator.syncDirectorFeed()
    }

    private func refresh() {
        if window != nil && isShared != state.shared { draw() }
        guard window != nil, let model = state.model else { return }
        let content = RoomPeopleScreenContent.from(model, talking: [])
        let roster = state.shared ? [:]
            : Dictionary(model.people.filter { !$0.isAway }.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let next = RoomPeopleWindowContent(people: RoomPeopleWindowRules.people(model, talking: talking()), roster: roster,
                                           door: content.door, doorWaits: content.doorWaits, doors: content.doors,
                                           comesStraightIn: content.comesStraightIn)
        if next != state.people { state.people = next }
        // Covered by other windows, it is not drawn again for nobody.
        guard RoomsSeenTicks.isSeen(window) else { return }

        let seen = demanding ? next.people.filter { $0.hasCamera && state.shown[$0.id, default: 0] > 0 } : []
        state.pictures.keep(Set(seen.map(\.id)))
        // Night 6, 5: a direct guest's number is the one link's to give.
        var asked: [UInt32: String] = [:]
        for person in seen where !person.isYou {
            if let id = RoomPeopleScreenContent.pictureID(person.id, direct: coordinator.oneLinkID) { asked[id] = person.id }
        }
        converter.offer(coordinator.program?.newestPeopleFrames() ?? [:], wanted: Set(asked.keys)) { [weak self] made in
            guard let self else { return }
            var pictures: [String: CVPixelBuffer] = [:]
            for (id, picture) in made { if let person = asked[id] { pictures[person] = picture } }
            self.state.pictures.show(pictures)
            RoomPictureCount.shared.add(.people, pictures.count)
        }
        if let you = seen.first(where: \.isYou), !makingOwn, let stage = coordinator.stage {
            makingOwn = true
            nonisolated(unsafe) let source = stage
            ownQueue.async { [weak self] in
                nonisolated(unsafe) let picture = source.latestCameraPicture(slot: 0)
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        guard let self, self.makingOwn else { return }
                        self.makingOwn = false
                        if let picture { self.state.pictures.show([you.id: picture]); RoomPictureCount.shared.add(.people) }
                    }
                }
            }
        }
    }
}
