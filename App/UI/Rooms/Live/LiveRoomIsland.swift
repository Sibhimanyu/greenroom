//
//  LiveRoomIsland.swift
//  Greenroom Rooms
//
//  The open room\u{2019}s news and questions on the island at the top of the screen (day 31): what is up is
//  `RoomIslandDesk`\u{2019}s to say, the panel is NotchStatusController\u{2019}s. Also which display it is on, the recorded
//  picture in the count down, and what each of its buttons does.
//

import AppKit
import SwiftUI

@MainActor final class LiveRoomIsland {
    private var desk = RoomIslandDesk()
    /// The turn the room was last drawn with.
    private var told = RoomTurn.nothing
    private var toldWarning: RoomClosedWarning?
    private var clock: Task<Void, Never>?
    private weak var store: LiveRoomStore?
    /// The room window or the bar, and the displays that show the audience screen.
    private var keptOff: Set<UInt32> = []
    /// When the card up now came, so a press meant for the display before does nothing.
    private var came: (key: String, at: TimeInterval) = ("", 0)
    private var steady = IslandSteadyButtons()

    private var island: NotchStatusController { .shared }
    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// A new look at the room: whose turn it is to ask, for the model before anything draws it.
    func turn(_ m: RoomModel) -> RoomTurn {
        desk.take(m, at: Self.now)
        (told, toldWarning) = (desk.turn, desk.closedWarning)
        return told
    }

    /// Put on the model with `turn`.
    var closedWarning: RoomClosedWarning? { desk.closedWarning }

    func showAgain() -> Set<RoomProblem.Kind> { desk.showAgain() }

    /// The room is drawn again when what the desk says of it changed by itself.
    private func tell() {
        if desk.turn != told || desk.closedWarning != toldWarning { store?.sync() }
    }

    /// The room as it is now; `turn` has looked at it.
    func present(_ m: RoomModel, store: LiveRoomStore) {
        self.store = store
        let coordinator = store.coordinator
        let ask = m.audience?.ask.map(\.id)
        keptOff = Set((store.audience.audienceScreens + [ask].compactMap { $0 }).compactMap(Self.display))
        island.roomsScreen = { [weak self] in self?.screen() }
        island.model.still = { [weak coordinator] still in
            switch still {
            case .recorded:
                return (coordinator?.consolePreview.feed.image ?? coordinator?.myViewPreview.feed.image)
                    .map { AnyView(RoomsFilledPicture(Image(nsImage: $0))) }
            case .share(let subject): return AnyView(RoomShareStill(subject: subject))
            }
        }
        island.model.recordedPicture = { [weak coordinator] in
            AnyView(Group { if let coordinator { IslandRecordedPicture(coordinator: coordinator) } })
        }
        island.model.onRoomPress = { [weak self] key, press in self?.press(press, on: key) }
        island.setCountdownLook(m.countsDownToAnotherPicture ? IslandCountdownLook(layout: m.layoutLine) : nil)
        // The picture is made while the island shows it, whatever the room\u{2019}s window does.
        LiveRoomPictureDemand.shared.bar(up: m.countsDownToAnotherPicture, coordinator)
        show()
        start()
    }

    /// The room went.
    func clear() {
        clock?.cancel()
        clock = nil
        desk.clear()
        (told, toldWarning) = (.nothing, nil)
        came = ("", 0)
        steady = IslandSteadyButtons()
        island.setCountdownLook(nil)
        island.showRoom(nil)
        island.model.onRoomPress = nil
        island.model.still = nil
        island.model.recordedPicture = nil
        island.roomsScreen = nil
        LiveRoomPictureDemand.shared.barGone()
    }

    /// The door\u{2019}s card with this person\u{2019}s name is on the screen.
    func names(_ id: String) -> Bool {
        guard let card = desk.card, island.roomShowing == card.key else { return false }
        return card.buttons.contains { $0.press == .letIn(id) }
    }

    private func start() {
        guard clock == nil else { return }
        clock = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 200_000_000)
                self?.tick()
            }
        }
    }

    private func tick() {
        let key = desk.card?.key
        let after = desk.tick(at: Self.now, showing: key != nil && island.roomShowing == key,
                              held: island.pointerOnIsland, voiceOver: NSWorkspace.shared.isVoiceOverEnabled,
                              dialog: RoomAskingNow.up > 0)
        show()
        // The share\u{2019}s turn comes by time too (the displays\u{2019} three seconds, the moment after an answer).
        tell()
        if let after { run(after) }
    }

    private func show() {
        let card = desk.card
        if let card, card.key != came.key { came = (card.key, Self.now) }
        steady.see(card, at: Self.now)
        island.showRoom(card)
    }

    private func press(_ press: IslandCardPress, on key: String) {
        guard steady.takes(at: Self.now) else { return }
        // Two displays are asked about one after the other: a second press meant for the first does nothing.
        if key.hasPrefix("display|"), store?.current?.audience?.ask?.at ?? 1 > 1, came.key == key,
           Self.now - came.at < 0.6 { return }
        if press == .close {
            if let own = desk.close(key, at: Self.now) { run(own) }
        } else {
            run(press)
            desk.answered(key)
        }
        show()
        tell()
    }

    private func run(_ press: IslandCardPress) {
        guard let store, let m = store.current else { return }
        let isBar = store.sharingBar.isBar
        let full = store.actions
        // Over another app a panel opens in its own window and the room stays folded.
        let a = isBar ? full.openingTheRoom(for: m) : full
        /// What opens in the room\u{2019}s window brings it forward; the island never does by itself.
        func open(_ then: () -> Void) {
            if isBar { NSApp.activate(ignoringOtherApps: true) } else { store.bringRoomForward() }
            then()
        }
        switch press {
        case .fixProblem: open { a.fixProblem() }
        case .dismissProblem: a.dismissProblem()
        case .letIn(let id): a.letIn(id)
        case .notNow(let id): a.notNow(id)
        case .letAll(let ids): a.letAllIn(ids)
        case .seeDoor: open { if isBar { full.popOut(.people) } else { a.showDoor() } }
        case let .letHelper(id, role): if let role = RoomRole(rawValue: role) { a.helperAdmit(id, role) }
        case .tellCallEnding: a.tellCallEnding()
        case .copyLink: a.copyLink()
        case .closeCallEnding: a.closeCallEnding()
        case .closeCallOnAgain: a.closeCallOnAgain()
        case .showLaptop: a.showLaptop()
        case .laptopNotNow: a.laptopNotNow()
        case .cableYes: a.audience.cableYes()
        case .cableNotNow: a.audience.cableNotNow()
        case .helperOK(let id): a.helperNoteOK(id)
        case .showSlideShow: a.showSlideShow()
        case .keepWindow: a.keepWindow()
        case .showQuestions: open { a.chooseTab(.questions) }
        case .showPeople: open { a.chooseTab(.people) }
        case .toast:
            // The clip\u{2019}s "Show" opens it in Recordings.
            if let toast = m.toast, toast.still { NSApp.activate(ignoringOtherApps: true) }
            a.toastButton()
        case .toastSecond: a.toastSecondButton()
        case .watchSaved: open { a.unfold(); a.watchSaved() }
        case .showInFinder(let id): a.showInFinder(id)
        case .dismissSaved: a.dismissSaved()
        case .close: break   // the desk says what an x runs (`press`)
        case let .displayShow(id, role): a.audience.pickDisplay(nil); a.audience.give(id, RoomScreenRole(word: role))
        case .displayPick(let id): a.audience.pickDisplay(id)
        case .displayNotNow(let id): a.audience.pickDisplay(nil); a.audience.displayNotNow(id)
        case .displayLater: a.audience.pickDisplay(nil); a.audience.displayLater()
        case .closeMirrored: a.audience.dismissQuestion()
        case .seeDisplays:
            open { full.popOut(.audience) }
        // The window list is in the room: it comes up, unfolded, on the room\u{2019}s page.
        case .share(.chooseWindow): open { full.showRoom(); if isBar { full.unfold() }; a.shareAsk(.chooseWindow) }
        case .share(let choice): a.shareAsk(choice)
        }
    }

    // MARK: Which display

    /// Where the bar is, else the room\u{2019}s window, else the main one; never one with the audience screen.
    private func screen() -> NSScreen? {
        let screens = NSScreen.screens
        let id = { (screen: NSScreen?) in screen.flatMap(DisplayResolver.displayID(of:)) }
        let room = RoomsWindows.main.flatMap { $0.isVisible ? $0.screen : nil }
        let chosen = IslandPlace.display(bar: id(store?.sharingBar.barScreen), room: id(room), main: CGMainDisplayID(),
                                         audience: keptOff, present: screens.compactMap { id($0) })
        return screens.first { id($0) == chosen } ?? screens.first
    }

    private static func display(_ uuid: String) -> UInt32? {
        DisplayResolver.screen(forUUID: uuid).flatMap(DisplayResolver.displayID(of:))
    }
}

/// What the recording will record, as the recording\u{2019}s own compositor makes it.
private struct IslandRecordedPicture: View {
    @ObservedObject private var feed: ProgramPreviewFeed

    init(coordinator: CoordinatorController) { feed = coordinator.consolePreview.feed }

    var body: some View {
        if feed.shape != nil { RoomsLiveSurface(source: feed, fit: .fill(fromTop: 0.5)).allowsHitTesting(false) }
        else { Brand.stageDark }
    }
}
