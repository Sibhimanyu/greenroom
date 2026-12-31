//
//  LiveRoomShareKept.swift
//  Greenroom Rooms
//
//  The live side of "Share your screen?": the facts the card is decided from, the answers done through the share\u{2019}s
//  own presses, what is kept, and the small still. App only.
//

import AppKit
import Combine
import SwiftUI

/// The menu bar\u{2019}s row while a room waits for its answer.
@MainActor enum RoomShareMenu { static var words: String? }

@MainActor final class LiveRoomShareKept: RoomShareKeptHands {
    private unowned let coordinator: CoordinatorController
    private let visit: RoomVisit
    private let actions: () -> RoomActions
    /// The room as last drawn.
    private var latest: RoomModel?
    private var room: UUID?
    private lazy var presses: RoomShareKeptPresses = .init(hands: self)

    private let redraw: () -> Void
    private let taken: () -> [String]
    /// The message drawn is "... is back.", so its buttons are ours.
    private var offering = false
    private var bySystem: AnyCancellable?

    init(_ coordinator: CoordinatorController, _ visit: RoomVisit, redraw: @escaping () -> Void,
         taken: @escaping () -> [String],
         actions: @escaping () -> RoomActions) {
        self.redraw = redraw
        self.taken = taken
        self.coordinator = coordinator
        self.visit = visit
        self.actions = actions
        RoomShareStills.live = { AnyView(RoomShareStill(subject: $0)) }
    }

    /// The room has just come up. True: the card has the recording.
    func open(_ saved: SavedRoom) -> Bool {
        room = saved.id
        latest = nil
        RoomScreenAccess.kept.readAgain()
        let records = presses.open(saved.setup?.share, record: saved.recordOnOpen)
        // Asked once. A meeting that ends with nothing shared leaves it so; sharing turns it on again (`keep`).
        visit.library.keep(saved.id) { $0.share?.atEnd = false }
        return records
    }

    /// The room closed: its question goes with it, even when the same room is opened next.
    func end() {
        presses.end()
        (latest, room, offering) = (nil, nil, false)
        RoomShareMenu.words = nil
    }

    /// The beat\u{2019}s model, with the card on it; what is really shared is kept with the room.
    func shown(_ made: RoomModel) -> RoomModel {
        guard room == made.room.id, visit.openID == room else {
            presses.end()
            RoomShareMenu.words = nil
            return made
        }
        latest = made
        var next = made
        next.shareAsk = presses.follow()
        RoomShareMenu.words = next.shareAsk?.pill
        offerBack(&next)
        keep(made.room.id)
        return next
    }

    func wire(_ a: inout RoomActions) {
        presses.redraw = redraw   // the answer shows at once, not at the next beat
        a.shareAsk = { [weak self] in
            RoomScreenAccess.kept.readAgain()
            self?.presses.press($0)
        }
        // Every Stop of the room\u{2019}s (window, bar, keys, web) is this one. Forgotten first: stopping draws the room.
        let stop = a.stopShare
        a.stopShare = { [weak self] in
            self?.stoppedByHand()
            stop()
        }
        // macOS\u{2019}s own Stop sharing comes round the actions.
        bySystem = NotificationCenter.default.publisher(for: .roomShareStoppedBySystem)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.stoppedByHand() } }
        // After `saying`: "... is back." is answered here, every other message as before.
        let (first, second) = (a.toastButton, a.toastSecondButton)
        a.toastButton = { [weak self] in
            guard let self, self.offering else { return first() }
            self.dropLossLine()
            RoomScreenAccess.kept.readAgain()
            self.presses.shareAgain()
        }
        a.toastSecondButton = { [weak self] in
            guard let self, self.offering else { return second() }
            self.dropLossLine()
            self.presses.notAgain()
        }
        a.shareStep = { [weak self] in self?.shareStep($0) }
        a.shareFacts = { [weak self] in self?.shareFacts(windows: $0) ?? RoomShareFacts() }
    }

    /// The lines said when what you shared went away.
    private static let lossLines = [RoomShareWatch.unpluggedWords, RoomWindowWords.closed]

    private func dropLossLine() {
        if let text = visit.state.toast?.text, Self.lossLines.contains(text) { visit.state.toast = nil }
    }

    /// In the one message place, over the line that said it went, and behind everything that asks.
    private func offerBack(_ next: inout RoomModel) {
        offering = false
        guard let words = presses.again(sharedNow),
              next.toast.map({ Self.lossLines.contains($0.text) }) ?? true,
              RoomModel.saysAgain(asking: next.asking, countdown: next.countdown)
        else { return }
        next.toast = RoomToast(text: words, button: RoomShareAgain.button, second: RoomShareAgain.notNow)
        offering = true
    }

    /// Not the room ending with your screen still on, nor a screen that was unplugged: those are offered again.
    private func stoppedByHand() {
        presses.forget()
        guard let room, sharedNow != nil else { return }
        visit.library.keep(room) { $0.share?.atEnd = false }
    }

    private func keep(_ id: UUID) {
        // Not the screen the capture moved to while yours was being pulled out.
        guard sharedNow != nil, let now = presses.back.last else { return }
        visit.library.keep(id) { $0.share = RoomKeptShare.kept($0.share, sharing: now) }
    }

    // MARK: What the card is decided from

    private var sharing: Bool {
        let kind = coordinator.shareTarget.kind
        return coordinator.roomIsOpen && (kind.capturesScreen || kind == .whiteboard)
    }
    private var live: Bool {
        sharing && (coordinator.stage?.status.screenLive == true || coordinator.shareTarget.kind == .whiteboard)
    }

    func shareFacts(windows: Bool) -> RoomShareFacts {
        let allowed = RoomScreenAccess.kept.answer
        return RoomShareFacts(
            displays: LocalDeviceResolver.activeDisplays().map {
                RoomShareDisplay(id: $0.id, name: Self.name($0.id), isMain: $0.isMain)
            },
            windows: windows && allowed ? ShareTarget.windows().map {
                RoomWindowChoice(id: String($0.id), app: $0.appName, title: $0.title, appID: $0.bundleID)
            } : [],
            allowed: allowed,
            someoneElseShares: latest.map { m in
                m.someoneShares || m.people.contains { $0.isSharing && !$0.isYou }
            } ?? false,
            sharing: sharing, live: live,
            recording: coordinator.isRecording || coordinator.recordingCountdown != nil,
            choosing: latest?.windowChooser != nil,
            trouble: visit.state.notice?.kind == .cameraBlocked, taken: taken(),
            sharedWindow: coordinator.shareTarget.kind == .window ? String(coordinator.roomSharedWindow) : nil)
    }

    private static func name(_ uuid: String) -> String {
        DisplayResolver.screen(forUUID: uuid)?.localizedName ?? "This screen"
    }

    var sharedNow: RoomKeptShare? {
        guard live else { return nil }
        let target = coordinator.shareTarget
        switch target.kind {
        case .whiteboard: return RoomKeptShare(what: .whiteboard)
        case .display:
            guard let uuid = coordinator.stage?.capturedDisplayUUID else { return nil }
            return RoomKeptShare(what: .screen, display: uuid, name: Self.name(uuid))
        case .window, .app:
            guard !target.appBundleID.isEmpty else { return nil }
            return RoomKeptShare(what: .window, appID: target.appBundleID, app: target.appName, title: target.windowTitle)
        case .presentation, .nothing: return nil
        }
    }

    // MARK: What an answer does

    func shareStep(_ step: RoomShareStep) {
        let a = actions()
        switch step {
        case .screen(let uuid):
            coordinator.chooseRoomDisplay(uuid)
            a.share()
        case .window(let id):
            a.chooseOneWindow()
            a.chooseWindow(id)
        case .whiteboard: a.shareWhiteboard()
        case .chooseWindow: a.chooseOneWindow()
        case .stopShare: a.stopShare()
        case .record: record()
        }
    }

    private func record() {
        // Where a guest may not be added into a recording, it still waits for them.
        let waits = !RoomPeopleRules.addsGuestWhileRecording(.standard)
        switch visit.state.guests {
        case .wanted where waits && coordinator.roomZoomReady: visit.state.guests = .wanted(thenRecord: true)
        case .joining where waits: visit.state.guests = .joining(thenRecord: true)
        default: visit.record()
        }
    }
}
