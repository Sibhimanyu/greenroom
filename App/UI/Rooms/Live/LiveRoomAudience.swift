//
//  LiveRoomAudience.swift
//  Greenroom Rooms
//
//  The open room's audience screen: the Projector (`RoomScreen`) turned on and off, what is put on it
//  (`RoomAudienceFeed`), and what happens as screens come and go. Nothing here touches the recording or what
//  guests are sent.
//

import AppKit
import CoreVideo
import os
import SwiftUI

@MainActor final class LiveRoomAudience: RoomScreenDesk {
    private let coordinator: CoordinatorController
    /// Something here changed: the room is to be drawn again.
    var changed: () -> Void = {}
    /// Said briefly over the room.
    var say: (String) -> Void = { _ in }

    private lazy var screens: RoomAudienceScreens = {
        let made = RoomAudienceScreens(desk: self)
        made.changed = { [weak self] in self?.changed() }
        made.say = { [weak self] in self?.say($0) }
        made.keep = { [weak self] in self?.keep($0, $1) }
        made.turnedOff = { [weak self] in self?.picture.rest() }
        return made
    }()
    private let picture: LiveAudiencePicture
    private let reactions: RoomReactionsOut
    /// The screens in use for the audience or people: the bar never goes on one.
    var usedScreens: [String] { screens.usedScreens }
    /// The audience's alone: any window of ours may be on your second display.
    var audienceScreens: [String] { screens.audienceScreens }
    /// Day 13: whether the laptop that has the audience screen takes chat.
    private var laptopShowsChat = false
    private var codeImage: (code: String, png: Data?)?
    /// The join card and the question over the screen\u{2019}s page.
    private let cards = RoomOverlay()
    /// A presenter\u{2019}s laptop is on the audience screen and draws the cards itself.
    var laptopDraws = false
    /// Day 29: the laptop whose page shows this Mac\u{2019}s audience picture.
    var laptopPicture: RoomLaptopTake?
    /// Where the Projector was before this room took it, put back when the room closes.
    private var oldPlace: HopRules.Place?
    private let people: LiveRoomPeopleScreens
    private lazy var copies = RoomAudienceCopies()
    /// Who is talking, as the room last read it.
    var talking: () -> Set<String> = { [] }
    /// The room's setup, and how a change of it is kept.
    var setup: (UUID) -> RoomSetup = { _ in RoomSetup() }
    var keep: (UUID, (inout RoomSetup) -> Void) -> Void = { _, _ in }
    private var numberWindows: [String: NSWindow] = [:]
    /// Looks at the real screens while a room is up, in case a notice never came.
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []
    private static let log = Logger(subsystem: AppIdentity.bundleID, category: "RoomScreens")

    init(coordinator: CoordinatorController) {
        self.coordinator = coordinator
        people = LiveRoomPeopleScreens(coordinator: coordinator)
        picture = LiveAudiencePicture(coordinator: coordinator)
        reactions = RoomReactionsOut(coordinator: coordinator)
        reactions.audience = { [weak picture] in picture?.rise($0) }
        Self.current = self
        CoordinatorController.findRoomPictures()
        people.talking = { [weak self] in self?.talking() ?? [] }; people.changed = { [weak self] in self?.changed() }
        AudiencePanel.livePreview = { AnyView(AudiencePreview()) }
        for name in [NSApplication.didChangeScreenParametersNotification, NSWindow.didChangeScreenNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                MainActor.assumeIsolated {
                    if let window = note.object as? NSWindow, ![.room, .bar].contains(RoomsWindows.kind(of: window)) { return }
                    self?.screens.screensMoved()
                }
            })
        }
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screens.sleep() }
        })
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification,
                     NSWorkspace.didWakeNotification] {
            observers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.screens.wake() }
            })
        }
    }

    private func startPolling() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.screens.poll() }
        }
    }

    func laptop(holdsMyScreen: Bool, showsChat: Bool) {
        laptopShowsChat = showsChat
        screens.laptop(holdsMyScreen: holdsMyScreen, live: showsChat)
    }

    // MARK: The desk

    var roomIsOpen: Bool { coordinator.roomIsThere }
    var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    var mainDisplayAsleep: Bool { CGDisplayIsAsleep(CGMainDisplayID()) != 0 }
    var projector: RoomProjectorWindow {
        RoomProjectorWindow(isOpen: RoomScreen.isOpen, screen: Self.uuid(RoomScreen.screen), isFullScreen: RoomScreen.isFullScreen)
    }

    func read() -> RoomDesk {
        let seen: [ScreenSeen] = NSScreen.screens.compactMap { screen in
            guard let id = DisplayResolver.displayID(of: screen),
                  let uuid = DisplayResolver.uuidString(for: id) else { return nil }
            return ScreenSeen(identity: ScreenIdentity(
                uuid: uuid, name: screen.localizedName, vendor: CGDisplayVendorNumber(id),
                model: CGDisplayModelNumber(id), serial: CGDisplaySerialNumber(id)), x: screen.frame.minX,
                              size: screen.frame.width * screen.frame.height)
        }
        let window = RoomsWindows.mains.first { $0.isVisible && !$0.isMiniaturized }
        let bar = RoomsWindows.all(.bar).first { $0.isVisible }
        let builtIn = NSScreen.screens.first { DisplayResolver.displayID(of: $0).map { CGDisplayIsBuiltin($0) != 0 } ?? false }
        let mirrors = Self.mirroredDisplays()
        return RoomDesk(screens: seen, window: Self.uuid(window?.screen), bar: Self.uuid(bar?.screen),
                        builtIn: Self.uuid(builtIn), mirrored: Set(mirrors.map(\.id)), mirrors: mirrors)
    }

    func isThere(_ id: String) -> Bool { DisplayResolver.screen(forUUID: id) != nil }
    func openProjector(on id: String) {
        guard let screen = DisplayResolver.screen(forUUID: id) else { return }
        if HopProjector.shared.place != .thisMac {
            oldPlace = HopProjector.shared.place
            coordinator.chooseRoomScreen(.thisMac)
            RoomSettingsSnapshot.mark([HopRules.Place.defaultsKey], in: coordinator.defaults)
        }
        if RoomScreen.isOpen { RoomScreen.close() }
        RoomScreen.place(frame: screen.frame, rect: .full, screenID: id, hidden: false)
    }

    func closeProjector() { RoomScreen.close() }

    func showPeople(_ displays: [RoomMineDisplay]) { people.show(displays) }
    func showCopies(on ids: [String]) { copies.show(on: ids) }

    func keepRoomInSight() { Self.keepRoomInSight() }

    /// The Dock bounces; nothing comes to the front and nothing takes the keyboard.
    func callAttention() {
        if !Self.roomWindowSeen { NSApp.requestUserAttention(.criticalRequest) }
    }

    @discardableResult func later(_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> () -> Void {
        let item = DispatchWorkItem { MainActor.assumeIsolated { work() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: item)
        return { item.cancel() }
    }

    func log(_ line: String) {
        Self.log.notice("Screens: \(line, privacy: .public)")
        CoordinatorController.sessionLog("Screens: \(line)")
    }

    /// Every display showing the same picture as another, listed or not.
    private static func mirroredDisplays() -> [ScreenMirror] {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        var count: UInt32 = 0
        CGGetOnlineDisplayList(16, &ids, &count)
        return ids.prefix(Int(count)).filter { CGDisplayIsInMirrorSet($0) != 0 }.compactMap { id in
            // Null for the set\u{2019}s main display itself.
            let of = CGDisplayMirrorsDisplay(id)
            guard let uuid = DisplayResolver.uuidString(for: id),
                  let main = DisplayResolver.uuidString(for: of == kCGNullDirectDisplay ? id : of) else { return nil }
            return ScreenMirror(id: uuid, main: main, builtIn: CGDisplayIsBuiltin(id) != 0)
        }
    }

    private static func uuid(_ screen: NSScreen?) -> String? {
        screen.flatMap { DisplayResolver.displayID(of: $0) }.flatMap { DisplayResolver.uuidString(for: $0) }
    }

    private static var roomWindowSeen: Bool {
        NSApp.isActive && RoomsWindows.all { $0 == .room || $0 == .bar }.contains {
            $0.isVisible && !$0.isMiniaturized && $0.occlusionState.contains(.visible)
        }
    }

    // MARK: The room's window

    private static weak var current: LiveRoomAudience?
    /// The room's window was put in front of a picture, with no screen free.
    private static var raised = false

    private static func number(_ uuid: String) -> UInt32? {
        DisplayResolver.screen(forUUID: uuid).flatMap(DisplayResolver.displayID(of:))
    }

    private static var roomWindow: NSWindow? { RoomsWindows.main }

    /// For a share started outside this file: the screens it keeps off, and where it says it cannot.
    static var screensInUse: [String] { current?.usedScreens ?? [] }
    static func tell(_ words: String) { current?.say(words) }

    static func lowerRoom() { raise(roomWindow, false) }

    private static func raise(_ room: NSWindow?, _ up: Bool) {
        guard up != raised, let room else { return }
        raised = up
        room.level = up ? RoomWindowRules.raisedRoom : .normal
        RoomAudienceCover.roomRaised = up; RoomScreen.keepCovering(); current?.copies.keepLevel()
    }

    /// The room's window never stays under the audience or people picture: a free screen, else in front of the
    /// people and chat one. Never moved while it is being dragged.
    static func keepRoomInSight() {
        guard let room = roomWindow, room.isVisible, !room.isMiniaturized,
              !room.styleMask.contains(.fullScreen) else { return }
        let screens = NSScreen.screens.compactMap { screen in
            DisplayResolver.displayID(of: screen).map {
                RoomBarScreen(id: $0, frame: screen.frame, visible: screen.visibleFrame)
            }
        }
        let used = Set((current?.audienceScreens ?? []).compactMap(number))
        switch RoomWindowKeep.decide(window: room.frame, screens: screens, used: used,
                                     laptop: screens.first { CGDisplayIsBuiltin($0.id) != 0 }?.id,
                                     dragging: NSEvent.pressedMouseButtons != 0, people: nil) {
        case .asItIs: raise(room, false)
        case .waits: break
        case .move(let frame):
            room.setFrame(frame, display: true)
            // Moved onto a picture: there was no free screen.
            let covered = screens.contains { used.contains($0.id) && $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) }
            raise(room, covered)
            if covered { room.orderFront(nil) }
        case .inFront:
            raise(room, true)
            room.orderFront(nil)
        }
    }

    func showNumbers(_ numbers: [String: Int], asked: String?) {
        for (id, window) in numberWindows where numbers[id] == nil {
            window.orderOut(nil)
            numberWindows[id] = nil
        }
        for (id, number) in numbers {
            guard let screen = DisplayResolver.screen(forUUID: id) else { continue }
            let side = ScreenNumber.side
            let face = ScreenNumber(number: number, asked: id == asked)
            let origin = NSPoint(x: screen.frame.midX - side / 2, y: screen.frame.midY - side / 2)
            if let window = numberWindows[id] {
                if window.frame.origin != origin { window.setFrameOrigin(origin) }
                (window.contentView as? NSHostingView<ScreenNumber>)?.rootView = face
                continue
            }
            let window = RoomsWindows.window(.screenNumber, contentRect: NSRect(origin: origin, size: NSSize(width: side, height: side)),
                                             styleMask: .borderless)
            window.identifier = NSUserInterfaceItemIdentifier("rooms.screenNumber")
            window.isOpaque = false
            window.backgroundColor = .clear
            window.contentView = NSHostingView(rootView: face)
            window.orderFrontRegardless()
            numberWindows[id] = window
        }
    }

    // MARK: Presses

    func openFromMore() { screens.openFromMore() }
    func closeCard() { screens.closeCard() }
    func turnOff(second: Bool) { screens.turnOff(second: second) }
    func swap() { screens.swap() }

    /// The open room\u{2019}s settings were changed: it acts at once.
    func apply(_ setup: RoomSetup, swapped: Bool) {
        guard screens.roomID != nil else { return }
        if setup.audience != picture.show { picture.set(setup.audience) }
        screens.apply(setup, swapped: swapped)
        changed()
    }

    /// The room closed: the screen is taken off and nothing of this room's stays on the Projector.
    func roomClosed() {
        guard screens.roomID != nil else { return }
        timer?.invalidate()
        timer = nil
        Self.lowerRoom()
        screens.close(); people.roomGone()
        RoomScreen.placedByRoom = false
        reactions.end()
        picture.close()
        cards.clear()
        RoomOverlay.pictures.clear()
        RoomAudienceFeed.shared.overlay = nil
        if let oldPlace { HopProjector.shared.choose(oldPlace) }
        oldPlace = nil
        laptopShowsChat = false; laptopPicture = nil
    }

    /// Day 28: the two "Reactions" switches as the room keeps them, and what rises because of them.
    func write(reactions reacting: RoomReacting, into m: inout RoomModel, roomID id: UUID) {
        let kept = setup(id)
        // Offered wherever the audience screen can be chosen: not while the display only mirrors yours.
        let mirrored = m.audience.map { $0.isMirrored && !$0.known.contains(where: \.isHere) } ?? false
        m.audienceReactions = mirrored ? nil : kept.audienceReactions
        m.recordingReactions = kept.recordingReactions
        reactions.follow(reacting, screen: kept.audienceReactions, recording: kept.recordingReactions,
                         shown: kept.shownReactions)
    }

    var actions: RoomAudienceActions {
        var a = RoomAudienceActions()
        screens.wire(&a)
        a.mineWindow = { [weak self] role, press in self?.people.press(role, press); self?.changed() }
        a.press = { [weak self] part in
            guard let self else { return }
            self.picture.press(part)
            if let roomID = self.screens.roomID {
                let rules = self.screens.rules
                let told = RoomAudienceRules.told(rules.uses, choosing: self.picture.show.wanted,
                                                  noScreen: rules.screens.isEmpty && !rules.mirrored && !rules.someMirrored)
                let pictures = RoomPictureStore(appData: AppIdentity.supportFolder).pictures(of: roomID)
                self.keep(roomID) { [show = self.picture.show] in
                    $0.audience = show
                    RoomPictureRules.remember(&$0, pictures)
                    if let told { $0.uses = told }
                }
                if told != nil { self.screens.apply(self.setup(roomID), swapped: false) }
            }
            self.changed()
        }
        a.blank = { [weak self] in self?.picture.blank(); self?.changed() }
        a.setJoinCard = { [weak self] on in QuestionsService.shared.showJoinCard = on; self?.changed() }
        a.takeOffChat = { [weak self] id in self?.picture.takeOff(id); self?.changed() }
        a.showChat = { [weak self] id in self?.picture.putBack(id); self?.changed() }
        return a
    }

    // MARK: Drawing the room

    /// Fills the model's audience screen, and keeps what is on the screen up to date. `m` holds the room's
    /// questions already.
    func write(into m: inout RoomModel, roomID id: UUID, up isUp: Bool) {
        if screens.roomID != id {
            // The room alone places the audience screen.
            RoomScreen.placedByRoom = true
            cards.wake = { RoomAudienceFeed.shared.pictureArrived() }
            RoomAudienceFeed.shared.overlay = cards
            let stored = setup(id)
            picture.open(id, show: stored.audience)
            screens.open(id, setup: stored)
        }
        if screens.follow(up: isUp) { startPolling() }

        let service = QuestionsService.shared
        let askReason = RoomAudienceRules.codeBlocked(
            guestReason: nil,   // step 9: questions work with guests
            questionsOn: m.room.questionsOn,
            signInReason: coordinator.roomSignedIn ? nil : RoomPeopleRules.questionsSignedOut,
            recording: m.isRecording || m.questionsTaken, hasCode: m.code != nil && service.joinLink != nil)

        var audience = RoomAudience()
        screens.write(into: &audience)
        audience.mineWindows = people.shut.windows(audience.known)
        audience.drawnHere = screens.isUpHere
        let kept = setup(id)
        // Chosen elsewhere: a recording that took the screen\u{2019}s place, or the message\u{2019}s button.
        if kept.audience != picture.show { picture.set(kept.audience) }
        audience.pictures = RoomPictureStore(appData: AppIdentity.supportFolder).pictures(of: id)
        audience.picture = RoomPictureRules.forScreen(kept, audience.pictures)
        // Your own share counts once its picture is there.
        let sharing = m.sharer.map { !$0.isYou || coordinator.program?.projectorScreen() != nil } ?? false
        let facts = RoomAudienceFacts(
            roomPicture: isUp,
            sharing: sharing,
            board: m.boardUp,
            separateRecording: m.separate != nil && (sharing || m.cameraOn || m.onStage.contains(where: \.cameraOn)),
            people: m.cameraOn || m.hasRemote,
            remote: m.hasRemote,
            chat: RoomAudienceRules.chatThere(hasRemote: m.hasRemote, lines: m.chat),
            questionsOn: m.room.questionsOn,
            questionsReason: coordinator.roomSignedIn ? nil : RoomPeopleRules.questionsSignedOut,
            questionWaits: !m.questions.isEmpty, questionUp: m.questionOnScreen != nil,
            askReason: askReason, picture: audience.picture != nil)
        picture.again = { [weak self] in self?.changed() }
        let on = screens.rules.on
        picture.write(into: &audience, from: m, facts: facts, on: on != nil, talking: talking(),
                      laptopChat: laptopShowsChat, display: NSScreen.screens.first { Self.uuid($0) == on }?.frame.size,
                      laptop: laptopPicture)
        screens.follow(layout: picture.show.layout.word)
        overlay(&audience, m, hasCode: askReason == nil, questionUp: facts.questionUp)
        // Before any window of this pass is put up. An empty private display is a plain desktop, and ours open there.
        RoomFloatingWindow.keepOff(audience: screens.audienceScreens,
                                   second: screens.rules.mine.first { !$0.pieces.isEmpty }?.id)
        m.audience = audience
    }

    /// Day 29: the join card and the shown question over whatever is up (`RoomOverlayRules`).
    private func overlay(_ audience: inout RoomAudience, _ m: RoomModel, hasCode: Bool, questionUp: Bool) {
        let service = QuestionsService.shared
        var over = RoomOverlayRules.Facts()
        over.askedJoin = service.showJoinCard
        over.questionsOn = m.room.questionsOn
        over.screenUp = screens.isUpHere
        over.laptopDraws = laptopDraws
        if hasCode, let code = service.code, let link = service.joinLink, let address = service.joinAddress {
            if codeImage?.code != code { codeImage = (code, QRCodeImage.pngData(link)) }
            over.join = .init(address: address, code: code, qrPNG: codeImage?.png)
        }
        if service.code != nil { over.question = service.shown.map { .init(text: $0.text, name: $0.name, noAskerLine: RoomTeamQuestionRules.noAskerLine($0)) } }
        over.layoutShowsQuestion = picture.layoutShowsQuestion
        over.ground = picture.pageGround
        // The screen\u{2019}s and every other finished picture\u{2019}s, told at one moment.
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let now = ProcessInfo.processInfo.systemUptime
        cards.set(RoomOverlayRules.show(over), reduced: reduced, at: now)
        RoomOverlay.pictures.set(RoomOverlayRules.picture(over), reduced: reduced, at: now)
        let can = RoomOverlayRules.canShowJoin(over)
        audience.joinCard = can ? over.askedJoin : nil
        audience.joinCardBy = can ? service.joinCardByLine : nil
        audience.questionIsUp = audience.questionIsUp || (questionUp && (over.screenUp || over.laptopDraws))
        audience.laptopCards = RoomOverlayRules.laptop(over)
        let off = RoomOverlayRules.switchTurnsOff(over)
        // Not while the room is being drawn: the service publishes.
        if off || service.roomJoinCardCanShow != can {
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    service.roomJoinCardCanShow = can
                    if off { service.showJoinCard = false }
                }
            }
        }
    }

    /// The second display draws the room as it is now, with the room's own presses.
    func present(_ m: RoomModel, actions: RoomActions) { people.update(m, actions: actions) }
}

/// The other audience displays: each a window filling it with the Projector\u{2019}s own picture.
@MainActor private final class RoomAudienceCopies {
    private var windows: [String: NSWindow] = [:]

    func keepLevel() { for window in windows.values { window.level = RoomAudienceCover.level } }
    func show(on ids: [String]) {
        defer { keepLevel() }
        for (id, window) in windows where !ids.contains(id) {
            window.orderOut(nil)
            window.contentView = nil
            windows[id] = nil
        }
        for id in ids {
            guard let screen = DisplayResolver.screen(forUUID: id) else { continue }
            if let window = windows[id] {
                if window.frame != screen.frame { window.setFrame(screen.frame, display: true) }
                continue
            }
            let window = RoomsWindows.window(.audienceCopy, contentRect: screen.frame, styleMask: .borderless)
            window.identifier = NSUserInterfaceItemIdentifier("rooms.audienceCopy")
            // Over the menu bar and the Dock (the table's level): the whole display is the audience\u{2019}s.
            window.backgroundColor = .black
            window.contentView = AudiencePreviewView(frame: NSRect(origin: .zero, size: screen.frame.size), every: 1.0 / 30)
            window.setFrame(screen.frame, display: false)
            window.orderFrontRegardless()
            windows[id] = window
        }
    }
}

/// The card's live view: the last picture put on the audience screen.
private struct AudiencePreview: NSViewRepresentable {
    func makeNSView(context: Context) -> AudiencePreviewView { AudiencePreviewView() }
    func updateNSView(_ view: AudiencePreviewView, context: Context) {}
}

private final class AudiencePreviewView: NSView {
    private var timer: Timer?
    private var every: TimeInterval = 0.1

    convenience init(frame: NSRect, every: TimeInterval) {
        self.init(frame: frame)
        self.every = every
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.contentsGravity = .resizeAspect
        timer?.invalidate()
        timer = window == nil ? nil : Timer.scheduledTimer(withTimeInterval: every, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                // A copy rests while unseen; the Projector itself never does.
                guard let self, RoomsSeenTicks.isSeen(self.window) else { return }
                guard let frame = RoomAudienceFeed.shared.lastFrame else { self.layer?.contents = nil; return }
                guard let surface = CVPixelBufferGetIOSurface(frame)?.takeUnretainedValue() else { return }
                self.layer?.contents = surface
            }
        }
    }
}
