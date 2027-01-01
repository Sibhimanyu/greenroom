//
//  LiveRoomControls.swift
//  Greenroom Rooms
//
//  The live side of the room's controls: keys, "Which window?", marks and the microphones' levels.
//

import AppKit
import Combine
import SwiftUI

/// macOS has not allowed Screen Recording: what the room's line says, and where its button goes.
enum RoomScreenRefusal {
    static let words = "Allow Screen Recording for \(AppIdentity.appName), then reopen it."
    static let button = "Open Settings"

    static func openSettings() {
        let pane = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        if let url = URL(string: pane) { NSWorkspace.shared.open(url) }
    }
}

@MainActor final class LiveRoomControls {
    /// "Which window?" while it is up.
    private(set) var chooser: RoomWindowChooser?
    private var watch = RoomWindowWatch()
    private var movedDesktop = false
    private var slides = RoomSlideShow()
    private var bag: Set<AnyCancellable> = []
    let meter = LiveMicMeter()
    var keyOnce = RoomKeyOnce()
    /// The share key\u{2019}s question is on its way up.
    var askingShare = false
    /// When a key last put someone at the door on screen.
    var doorShownAt: TimeInterval?
    var keyAsks = RoomKeyAsks()

    /// What the store lends: the open room's line at the bottom, and a redraw.
    var say: (String, String) -> Void = { _, _ in }
    var unsay: ((String) -> Bool) -> Void = { _ in }
    var redraw: () -> Void = {}
    var sharingStopped: () -> Void = {}

    init() {
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
            .sink { [weak self] _ in self?.movedDesktop = true }.store(in: &bag)
        NotificationCenter.default.publisher(for: .roomSharedWindowClosed).receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.sharingStopped()
                // A new window of the same app may be its slide show: asked, never taken.
                if self.slides.closed(Self.windowLists()) { return self.redraw() }
                self.say(RoomWindowWords.closed, RoomWindowWords.another)
            }.store(in: &bag)
    }

    func reset() {
        chooser = nil
        watch = RoomWindowWatch()
        slides = RoomSlideShow()
        movedDesktop = false
        meter.stop()
    }

    /// The room's beat: is the shared window still being drawn?
    func look(_ coordinator: CoordinatorController) {
        defer { movedDesktop = false }
        lookForSlides(coordinator)
        // While a show is asked about or shown, the first window being off screen is expected.
        guard slides.offer == nil, coordinator.roomShowReturn == nil, coordinator.shareTarget.kind == .window, let window = coordinator.capturedWindowID,
              let info = (CGWindowListCopyWindowInfo([.optionIncludingWindow], window) as? [[String: Any]])?.first else {
            watch = RoomWindowWatch()
            unsay { $0 == RoomWindowWords.outOfSight }
            return
        }
        let was = watch.isOutOfSight
        watch.look(onScreen: info[kCGWindowIsOnscreen as String] as? Bool == true, movedDesktop: movedDesktop)
        guard watch.isOutOfSight != was else { return }
        if watch.isOutOfSight {
            say(RoomWindowWords.outOfSight, RoomWindowWords.another)
        } else {
            unsay { $0 == RoomWindowWords.outOfSight }
        }
    }

    /// Only while one window is shared, or a question about it is up.
    private func lookForSlides(_ coordinator: CoordinatorController) {
        let shared = coordinator.shareTarget.kind == .window ? coordinator.roomSharedWindow : 0
        guard shared != 0 || slides.offer != nil else { return }
        let asked = slides.offer
        if slides.look(shared: shared, first: coordinator.roomShowReturn?.id, Self.windowLists()) {
            _ = coordinator.returnFromRoomShow()
        }
        if slides.offer != asked { redraw() }
    }

    private static func windowLists() -> RoomSlideShow.Look {
        func list(_ option: CGWindowListOption) -> [SlideShowFollow.Window] {
            let raw = CGWindowListCopyWindowInfo([option, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
            return raw.compactMap { info in
                guard let id = info[kCGWindowNumber as String] as? CGWindowID,
                      let pid = info[kCGWindowOwnerPID as String] as? pid_t,
                      let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                      let frame = CGRect(dictionaryRepresentation: bounds) else { return nil }
                return SlideShowFollow.Window(id: id, pid: pid, layer: info[kCGWindowLayer as String] as? Int ?? -1, frame: frame)
            }
        }
        var look = RoomSlideShow.Look(onScreen: list(.optionOnScreenOnly), all: list(.optionAll))
        for screen in NSScreen.screens {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { continue }
            let frame = CGDisplayBounds(CGDirectDisplayID(number.uint32Value))
            look.displays.append(frame)
            if screen.safeAreaInsets.top > 0 { look.insets[frame] = screen.safeAreaInsets.top }
        }
        return look
    }

    func write(into m: inout RoomModel, _ coordinator: CoordinatorController) {
        m.windowChooser = chooser
        m.keyAsks = keyAsks
        m.slideShowOffer = slides.offer != nil
        let devices = LiveRoomDevices.shared.microphones
        let main = coordinator.micDeviceUID.isEmpty ? (MicrophoneTap.shownDefault.uid ?? "") : coordinator.micDeviceUID
        m.extraMics = devices.filter { $0.id != main }.map {
            RoomDeviceChoice(id: $0.id, name: Self.short($0.name), isChosen: coordinator.extraMicUIDs.contains($0.id))
        }
    }

    /// The other microphones in the recording card, each with what it hears now.
    func extraSounds(_ coordinator: CoordinatorController, muted: Bool) -> [RoomSoundLine] {
        (coordinator.recorder?.extraMics ?? []).map {
            RoomSoundLine(text: muted ? "\($0.name): silent while you\u{2019}re muted" : $0.name,
                          level: muted ? nil : meter.level($0.uid))
        }
    }

    func wire(_ a: inout RoomActions, _ coordinator: CoordinatorController, share: @escaping () -> Void) {
        a.keyAskDone = { [weak self] in
            self?.keyAsks = RoomKeyAsks()
            self?.redraw()
        }
        a.openPeopleSee = { [weak self] in
            self?.keyAsks.peopleSee = true
            self?.redraw()
        }
        RoomParticipantsTile.live = { open in AnyView(LiveRoomParticipantsTile(open: open)) }
        a.markMoment = { [weak self, weak coordinator] in
            guard let self, let coordinator, coordinator.isRecording, let folder = coordinator.sessionFolder,
                  let ms = coordinator.recorder?.elapsedMilliseconds else { return }
            self.say(RoomMarks.add(atMs: ms, in: folder) ? "Marked at \(RoomsClock.mmss(ms / 1000))."
                     : "That moment couldn\u{2019}t be saved. Mark it again.", "OK")
        }
        // The store's answer only puts the line away; this one also goes where the button says.
        let answer = a.toastButton
        a.toastButton = { [weak coordinator] in
            let toSettings = coordinator.map { LiveRoomStore.shared($0).current?.toast?.button == RoomScreenRefusal.button }
            answer()
            if toSettings == true { RoomScreenRefusal.openSettings() }
        }
        a.chooseOneWindow = { [weak self] in
            guard let self else { return }
            guard StageCompositor.screenRecordingGranted else {
                StageCompositor.requestScreenRecordingAccess()
                return self.say(RoomScreenRefusal.words, RoomScreenRefusal.button)
            }
            // Never one of Greenroom Rooms' own: `windows()` leaves this app's out.
            self.chooser = RoomWindowChooser(windows: ShareTarget.windows().map {
                RoomWindowChoice(id: String($0.id), app: $0.appName, title: $0.title, appID: $0.bundleID)
            })
            self.redraw()
        }
        a.closeWindowChooser = { [weak self] in
            self?.chooser = nil
            self?.redraw()
        }
        a.chooseWindow = { [weak self, weak coordinator] id in
            guard let self, let coordinator, let window = self.chooser?.windows.first(where: { $0.id == id }) else { return }
            self.chooser = nil
            share()   // the room's own start: it puts away a laptop's screen first
            if coordinator.startRoomWindowShare(windowID: CGWindowID(window.id) ?? 0, appID: window.appID, app: window.app,
                                                title: window.title) {
                self.watch = RoomWindowWatch()
                self.unsay(RoomWindowWords.all)
            }
            self.redraw()
        }
        a.showSlideShow = { [weak self, weak coordinator] in
            guard let self, let coordinator, let id = self.slides.accept() else { return }
            share()
            if coordinator.showRoomSlides(id) { self.unsay(RoomWindowWords.all) }
            else { self.say(RoomWindowWords.closed, RoomWindowWords.another) }
            self.redraw()
        }
        a.keepWindow = { [weak self, weak coordinator] in
            guard let self else { return }
            self.slides.keep()
            // Nothing is kept when the first window has gone: say so.
            if coordinator?.shareTarget.kind != .window { self.say(RoomWindowWords.closed, RoomWindowWords.another) }
            self.redraw()
        }
        a.micLevel = { [weak self] id in self?.meter.level(id) }
        a.meterMics = { [weak self, weak coordinator] on in
            guard let self, let coordinator else { return }
            self.meter.menu(on, coordinator)
        }
    }

    private static func short(_ name: String) -> String {
        name.hasSuffix(" Microphone") ? String(name.dropLast(11)) : name
    }
}

/// Listens to the chosen microphone and the ones recorded beside it, only while their levels are on screen.
/// No other microphone is opened.
@MainActor final class LiveMicMeter {
    private let taps = ExtraMicTaps()
    private let heard = LockedBox<[String: (level: Double, at: TimeInterval)]>([:])
    private var menus = 0
    private var card = false
    private var listening: [String] = []

    func menu(_ on: Bool, _ coordinator: CoordinatorController) {
        menus = max(0, menus + (on ? 1 : -1))
        follow(coordinator)
    }

    func card(_ on: Bool, _ coordinator: CoordinatorController) {
        guard on != card else { return }
        card = on
        follow(coordinator)
    }

    func stop() {
        menus = 0; card = false; listening = []
        taps.stop()
        heard.store([:])
    }

    /// `""` is "Same as the Mac".
    func level(_ uid: String) -> Double? {
        let key = uid.isEmpty ? (MicrophoneTap.shownDefault.uid ?? "") : uid
        guard let last = heard.load()[key], ProcessInfo.processInfo.systemUptime - last.at < 0.5 else { return nil }
        return last.level
    }

    private func follow(_ coordinator: CoordinatorController) {
        guard menus > 0 || card else { return stop() }
        let main = coordinator.micDeviceUID.isEmpty ? (MicrophoneTap.shownDefault.uid ?? "") : coordinator.micDeviceUID
        let wanted = ([main] + coordinator.extraMicUIDs.filter { $0 != main }).filter { id in
            LiveRoomDevices.shared.microphones.contains { $0.id == id }
        }
        guard wanted != listening else { return }
        listening = wanted
        let heard = heard
        taps.start(wanted.map { ExtraMicRules.Pick(uid: $0, name: $0) }, deliver: { pick, samples, _ in
            let peak = samples.reduce(Float(0)) { max($0, abs($1)) }
            let level = RoomRecordingRules.level(decibels: SoundCheckRules.decibels(peak: peak)) ?? 0
            var all = heard.load()
            all[pick.uid] = (level, ProcessInfo.processInfo.systemUptime)
            heard.store(all)
        }, log: { _ in })
    }
}

extension LiveRoomStore {
    static func openMicSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") else { return }
        NSWorkspace.shared.open(url)
    }

    /// A question is waiting for its answer: no key acts, and the menu greys them.
    var roomKeyBlocked: Bool {
        deleteQuestion != nil || send != nil || phonePairing || askingAccess || current?.sheet != nil
            || current?.windowChooser != nil || NSApp.modalWindow != nil || NSApp.keyWindow?.attachedSheet != nil
            || controls.askingShare
    }

    /// The room window is what you are looking at.
    private var roomIsInSight: Bool {
        guard NSApp.isActive, let window = MainWindow.current else { return false }
        return window.isVisible && !window.isMiniaturized && window.occlusionState.contains(.visible)
    }

    func bringRoomForward() {
        if sharingBar.leftRunning { sharingBar.openRoom() }
        show(.room)
        SwiftUIActions.openWindow?(id: MainWindow.sceneID)
        MainWindow.current?.deminiaturize(nil)
        coordinator.bringMainWindowForward()
    }

    /// The window goes and the room stays, as the small bar. If the bar cannot come up, the window does.
    func leaveRunning() {
        visit.state.closeAsked = false
        visit.state.menuOpen = false
        sharingBar.leaveRunning()
        sync()
        if !sharingBar.isBar { bringRoomForward() }
    }

    /// The Dock, Command-Tab: a room left running opens again. False when none was.
    @discardableResult func openLeftRoom() -> Bool {
        guard sharingBar.leftRunning else { return false }
        change { sharingBar.openRoom() }
        return true
    }

    /// The first person at the door is on screen by name: on the bar, the People window or the room.
    private func knockInSight(_ m: RoomModel) -> Bool {
        guard let knock = m.knocks.first(where: { $0.helper == nil && !$0.lettingIn }) else { return false }
        // A click on the menu\u{2019}s "Let In <name>" has just read the name.
        if NSApp.currentEvent?.type == .leftMouseUp { return true }
        if m.isOut(.people) { return true }
        if island.names(knock.id) { return true }
        return !sharingBar.isBar && page == .room && roomIsInSight && m.card == .people && m.shownTab == .people
    }

    private func showDoor(_ m: RoomModel) {
        controls.doorShownAt = ProcessInfo.processInfo.systemUptime
        if sharingBar.isBar {
            if m.menuOpen { actions.toggleMenu() }
            actions.popOut(.people)
        } else {
            bringRoomForward()
            actions.showDoor()
        }
    }

    /// The room window comes forward with the question; the answer is given there or in the share\u{2019}s own menu.
    private func askToShare() {
        controls.askingShare = true
        // A turn later: a question is never run from inside the key\u{2019}s own handler.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            defer { self.controls.askingShare = false }
            guard self.openID != nil else { return }
            self.bringRoomForward()
            let name = self.actions.shareFacts(false).screen(self.coordinator.screenCaptureDisplayUUID)?.name
            let answer = RoomAskFirst.shareScreen(name).run()
            guard self.current?.iAmSharing == false else { return }
            if answer == 0 { self.actions.share() }
            if answer == 1 {
                self.controls.keyAsks.shareChoices = true
                self.sync()
            }
        }
    }

    /// A room's key, pressed from the menu bar or (`anywhere`) system-wide. Never with a dialog up; the menu\u{2019}s
    /// Command keys never while typing either.
    func press(_ key: RoomKey, anywhere: Bool = false) {
        // The same shortcut again answers the question in the toolbar; held down or clicked in a menu it does not.
        if let asked = current?.confirm, RoomConfirmRules.isItsKey(key, asked),
           anywhere || NSApp.currentEvent.map({ $0.type == .keyDown && !$0.isARepeat }) == true {
            guard RoomConfirmRules.answers(key, asked, now: Date()) else { return }
            return asked.kind == .endRoom ? actions.confirmClose() : actions.confirmStop()
        }
        let responder = NSApp.keyWindow?.firstResponder
        let typing = !anywhere && responder is NSTextView
        guard let model = current, RoomKeyRules.allowed(roomOpen: true, typing: typing, dialogUp: roomKeyBlocked)
        else { return }
        // A keystroke heard twice, by the system and by the menu, acts once. A click is never one.
        if anywhere || NSApp.currentEvent?.type == .keyDown,
           !controls.keyOnce.take(key, from: anywhere ? .anywhere : .menu, at: ProcessInfo.processInfo.systemUptime) { return }
        let shown = controls.doorShownAt.map { ProcessInfo.processInfo.systemUptime - $0 }
        guard let pressed = RoomKeyRules.pressByKey(
            key, in: model, actions: actions, knockInSight: knockInSight(model), sinceShown: shown,
            askShare: { [weak self] in self?.askToShare() }, showDoor: { [weak self] in self?.showDoor(model) })
        else { return RoomKeyRules.whyNothing(key, in: model).map(sayOfTheKey) ?? () }
        let stops = key == .record && model.isRecording && model.countdown == nil
        // A question this key brings up on the bar takes Return and Escape.
        let ends = key == .end
        if stops || ends { controls.keyAsks.stop = sharingBar.isBar }
        let said = NSApp.isActive ? nil : RoomKeyRules.said(key, in: model)
        pressed()
        // The next person\u{2019}s name has to be seen: a second press right behind does not let them in.
        if key == .letIn { controls.doorShownAt = ProcessInfo.processInfo.systemUptime }
        // One question, one place: on the bar while you share, else in the room\u{2019}s window, brought forward.
        if (stops || ends) && !sharingBar.isBar && current?.sheet != nil && (page != .room || !roomIsInSight) { bringRoomForward() }
        if let said { sayOfTheKey(said) }
    }

    private func sayOfTheKey(_ words: String) {
        if sharingBar.isBar { saying.sayBriefly(words); sync() } else { ToastController.show(words, kind: .info) }
    }
}
