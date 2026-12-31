//
//  RoomLaptops.swift
//  Greenroom Rooms
//
//  Laptops in the open room: whose screen goes up, which is asked about, the one that drops and comes back, and the
//  audience screen plugged into one of them. What it remembers is the visit's (`RoomVisitState`: sharedLaptop,
//  lostLaptop, laptopShows, cable), and only this writes it. Foundation only, so the tests drive it with fakes.
//

import Foundation

/// Day 29: the chosen laptop\u{2019}s page shows this Mac\u{2019}s audience picture (`RoomLaptopFeed`).
struct RoomLaptopTake: Equatable {
    var slot: Int
    /// The screen shared on the audience screen is that laptop\u{2019}s own.
    var yours: Bool
    /// The pixels of the display it is on, as its page says.
    var shape: CGSize?
}

/// What the laptops need of the engine.
@MainActor protocol RoomLaptopEngine: AnyObject {
    var roomFacts: RoomEngineFacts { get }
    var shareTarget: ShareTarget { get }
    var roomLaptopAsked: Bool { get }
    var roomGuestSharing: String? { get }
    /// Guests whose screens arrive over the room\u{2019}s own link, and the one shown.
    var roomGuestScreens: [RoomLaptopShows.Laptop] { get }
    var roomGuestShown: Int? { get }
    func showRoomGuest(_ slot: Int?)
    func shareRoomLaptop(_ slot: Int)
    func stopRoomShare()
    func nameRoomLaptop(overGuest: Bool?)
    func log(_ line: String)
}

/// The presenters' line (`PresenterRTC`).
@MainActor protocol RoomLaptopLine: AnyObject {
    var presenters: [HotSwitchRules.Presenter] { get }
    /// Left without a goodbye: may be back.
    var away: [HotSwitchRules.Presenter] { get }
    var picturedSlots: Set<Int> { get }
    var onAirSlot: Int? { get }
    var bigReports: [Int: StageBigReport] { get }
    var presenterCode: String? { get }
    func removePresenter(slot: Int?)
    func showOnLaptop(chosen: Int?, ask: Int, chat: [StageSideLine], cards: RoomOverlayRules.Show)
    /// Told to pages that have not joined yet.
    func laptopNext(_ wanted: Bool)
}

@MainActor final class RoomLaptops {
    private let engine: RoomLaptopEngine
    private let line: RoomLaptopLine
    private let visit: RoomVisit
    var now: () -> Date

    var redraw: () -> Void = {}
    var say: (String) -> Void = { _ in }
    /// A line that goes by itself.
    var sayBriefly: (String) -> Void = { _ in }
    /// Your own screen makes way for a laptop: that was your press.
    var youPicked: () -> Void = {}
    /// The audience screen on this Mac, as the room last drew it.
    var screen: () -> RoomAudience? = { nil }
    var holdMyScreen: (_ held: Bool, _ showsChat: Bool) -> Void = { _, _ in }
    /// The chosen laptop is on the audience screen and its page draws the cards.
    var cardsOnLaptop: (_ draws: Bool) -> Void = { _ in }
    var pictureOnLaptop: (RoomLaptopTake?) -> Void = { _ in }
    var turnOnMyScreen: (String) -> Void = { _ in }
    var turnOffMyScreen: () -> Void = {}

    init(engine: RoomLaptopEngine, line: RoomLaptopLine, visit: RoomVisit, now: @escaping () -> Date = Date.init) {
        self.engine = engine
        self.line = line
        self.visit = visit
        self.now = now
    }

    private var closing: Bool { visit.openID == nil }
    private var present: [HotSwitchRules.Presenter] { engine.roomLaptopAsked ? line.presenters : [] }
    private static func name(_ laptop: HotSwitchRules.Presenter) -> String { laptop.name.isEmpty ? "Presenter" : laptop.name }

    /// A laptop's screen is what is shared.
    var isShared: Bool {
        engine.roomFacts.isOpen && engine.shareTarget.kind == .presentation && !line.presenters.isEmpty
    }

    /// What is on the screen now.
    private var sharedNow: RoomLaptopShows.Shared {
        let kind = engine.shareTarget.kind
        if engine.roomFacts.isOpen && (kind.capturesScreen || kind == .whiteboard) { return .yourScreen }
        if kind == .presentation { return .laptop(slot: line.onAirSlot ?? 0) }
        if let slot = engine.roomGuestShown { return .laptop(slot: slot) }
        if let name = engine.roomGuestSharing { return .guest(name) }
        return .nothing
    }

    /// The laptop whose screen is shared.
    private var onAir: HotSwitchRules.Presenter? {
        engine.shareTarget.kind == .presentation ? line.presenters.first { $0.slot == line.onAirSlot } : nil
    }

    private func remember(_ laptop: HotSwitchRules.Presenter) {
        visit.state.sharedLaptop = laptop.name
        visit.state.sharedWho = laptop.who
        visit.state.sharedNamesakes = laptop.who.isEmpty
            ? Set(line.presenters.filter { $0.name == laptop.name && $0.slot != laptop.slot }.map(\.slot)) : []
        visit.state.lostLaptop = nil
    }

    /// Who is here or expected back, looked at before anything is made of it.
    private func look() {
        visit.state.presence.step(here: present, away: engine.roomLaptopAsked ? line.away : [],
                                  reports: line.bigReports, now: now())
    }

    /// "Their screen is no longer shown", held while they may be on their way back.
    private func sayGone() {
        guard let held = visit.state.heldGone else { return }
        if onAir?.key == held.who || closing { visit.state.heldGone = nil; return }
        guard now().timeIntervalSince(held.at) >= HotSwitchRules.Passes.backSeconds else { return }
        visit.state.heldGone = nil
        sayBriefly(held.words)
    }

    private func lose(_ name: String) {
        // One still on screen that only stopped sharing is not one that comes back.
        let stayed = onAir.map { [$0.slot] } ?? []
        let who = visit.state.sharedWho
        visit.state.lostLaptop = (who.isEmpty ? name : who, now(), visit.state.sharedNamesakes.union(stayed))
        visit.state.sharedLaptop = nil
    }

    // MARK: On the room's beat

    /// The laptop on screen dropping, and coming back within a minute with nothing else shared since.
    func follow() {
        guard engine.roomFacts.isUp else { return }
        // Hers was in the picture as this was looked at; the host taking it down forgets the name.
        let was = engine.shareTarget.kind == .presentation ? visit.state.sharedLaptop : nil
        let wasWho = visit.state.sharedWho.isEmpty ? was ?? "" : visit.state.sharedWho
        look()
        followGuest()
        showArriving()
        let presenters = line.presenters
        let empty = engine.shareTarget.kind == .presentation && onAir == nil
        // Gone from the line, or nobody where it was (it left, or reloaded between two beats): it is lost.
        let who = visit.state.sharedWho
        if let name = visit.state.sharedLaptop,
           empty || !presenters.contains(where: { who.isEmpty ? $0.name == name : $0.who == who }) { lose(name) }
        // The laptop on screen left, its picture come or not: nobody takes its place.
        if empty { engine.stopRoomShare() }
        // Something else is up, whoever put it there: no laptop\u{2019}s name is kept to put up over it later.
        switch sharedNow {
        case .laptop: if engine.roomGuestShown != nil { forget() }
        case .nothing: visit.state.sharedLaptop = nil
        case .yourScreen, .guest: forget()
        }
        if let onAir { remember(onAir) }
        if let lost = visit.state.lostLaptop,
           let back = presenters.first(where: {
               !lost.others.contains($0.slot) && line.picturedSlots.contains($0.slot)
                   && RoomPeopleRules.restoresShare(lost: lost.name, returned: $0.key,
                                                    secondsAgo: now().timeIntervalSince(lost.at))
           }) {
            engine.shareRoomLaptop(back.slot)
            remember(back)
        }
        // Said last: one that is back already has not gone.
        let others = visit.state.lostLaptop?.others ?? []
        let arriving = presenters.filter { line.picturedSlots.contains($0.slot) && !others.contains($0.slot) }.map(\.name)
        if !closing, let words = RoomLaptopShows.gone(was: was, now: onAir?.name, arriving: arriving,
                                                      recording: engine.roomFacts.isRecording) {
            let expected = visit.state.presence.reconnecting.contains(wasWho) || line.away.contains { $0.key == wasWho }
            if expected { visit.state.heldGone = (words, wasWho, now()) } else { sayBriefly(words) }
        }
        sayGone()
        engine.nameRoomLaptop(overGuest: nil)
    }

    /// The guest\u{2019}s screen that was up: they stopped or left, the host put something of their own there, or a
    /// call guest started to share.
    private func followGuest() {
        guard let was = visit.state.shownGuest, engine.roomGuestShown != was.slot else { return }
        visit.state.shownGuest = nil
        let hostTook = engine.shareTarget.kind != .nothing
        engine.showRoomGuest(nil)
        // Theirs went by itself: said as a laptop\u{2019}s is.
        if !closing, !hostTook, !engine.roomGuestScreens.contains(where: { $0.slot == was.slot }), let words = RoomLaptopShows.gone(was: was.name, now: nil, arriving: [],
                                                                 recording: engine.roomFacts.isRecording) {
            sayBriefly(words)
        }
    }

    private func putUp(_ guest: RoomLaptopShows.Laptop) {
        forget()
        engine.showRoomGuest(guest.slot)
        visit.state.shownGuest = guest
    }

    /// Day 12: a laptop that shares goes up by itself when nothing else is shared, and is asked about when something is.
    private func showArriving() {
        guard !closing else { return }
        // Guests\u{2019} screens go by the same rule as laptops\u{2019}.
        let guests = engine.roomGuestScreens
        let arriving = present.filter { line.picturedSlots.contains($0.slot) }.map {
            RoomLaptopShows.Laptop(slot: $0.slot, name: Self.name($0))
        } + guests
        var next = visit.state.laptopShows
        let actions = next.step(pictured: arriving, shared: sharedNow)
        visit.state.laptopShows = next
        if let why = next.held { engine.log(why) }
        for action in actions {
            switch action {
            case .show(let laptop):
                if guests.contains(laptop) { putUp(laptop) } else { engine.shareRoomLaptop(laptop.slot) }
            case .takeDown:
                engine.log("The laptop stopped sharing or left: its screen is off the stage.")
                // The loss is still noted, for a laptop that comes back.
                if let name = visit.state.sharedLaptop { lose(name) }
                engine.stopRoomShare()
            }
        }
    }

    /// Day 13: what the laptops and this Mac's screen say now, taken into which of them has the audience screen.
    func stepCable() {
        guard engine.roomFacts.isUp && !closing else { return }
        look()
        let list = visit.state.presence.entries.map {
            RoomLaptopCable.Laptop(slot: $0.presenter.slot, name: Self.name($0.presenter), report: $0.report,
                                   who: $0.presenter.who, reconnecting: $0.reconnecting,
                                   hidden: $0.presenter.hidden)
        }
        let mine = screen()
        var cable = visit.state.cable
        let words = cable.step(list, screen: .init(name: mine?.displayName ?? "", plugged: mine?.displays.isEmpty == false,
                                                   showing: mine?.isOn == true), onAir: line.onAirSlot,
                               remembered: remembered)
        visit.state.cable = cable
        line.laptopNext(cable.offersNext(remembered: remembered, showing: mine?.isOn == true))
        for words in words { engine.log(words); say(words) }
        holdMyScreen(cable.keepsMyScreenClosed, cable.isLive)
        cardsOnLaptop(cable.drawsCards)
        let up = cable.isLive ? cable.chosen : nil
        pictureOnLaptop(up.flatMap { slot in
            guard let report = line.bigReports[slot], report.picture else { return nil }
            return RoomLaptopTake(slot: slot, yours: onAir?.slot == slot, shape: report.shape)
        })
    }

    private var remembered: String? { visit.openID.flatMap { visit.library.room($0) }?.setup?.laptop }

    /// Which laptop the room\u{2019}s audience screen goes on, kept with it. nil: none.
    private func keep(_ laptop: String?) {
        guard let id = visit.openID, remembered != laptop else { return }
        visit.library.update(id) {
            var setup = $0.setup ?? RoomSetup()
            setup.laptop = laptop
            $0.setup = setup
        }
    }

    /// A screen on this Mac was pressed: a laptop that had it has it no more, now or next time.
    private func takeBack() {
        visit.state.cable.takeBack()
        keep(nil)
    }

    /// Who was chosen, and the chat that goes beside their slides.
    func tell(_ model: RoomModel) {
        // A room reopening as a call says nothing new: their page would leave the audience screen. Closing clears it.
        guard engine.roomFacts.isUp && !closing else { return }
        let cable = visit.state.cable
        let chat = model.audience?.show.laptopChat(own: model.room.setup?.ownLayouts ?? []) == true
        // Sent to every page: one that is showing this Mac\u{2019}s picture puts it away itself, and only while it is.
        let lines = cable.isLive && chat ? model.audience?.chatLines ?? [] : []
        line.showOnLaptop(chosen: cable.chosen, ask: cable.ask,
                          chat: lines.suffix(6).map { StageSideLine(name: $0.name, text: $0.text) },
                          cards: cable.isLive ? model.audience?.laptopCards ?? .init() : .init())
    }

    // MARK: Presses

    /// Something else was chosen for the screen: a laptop that comes back does not take it.
    func forget() {
        visit.state.sharedLaptop = nil
        visit.state.lostLaptop = nil
        visit.state.heldGone = nil
    }

    /// A press on a laptop in the list.
    func act(_ slot: Int, _ entry: RoomPersonMenu) {
        switch entry {
        case .showScreen where GuestLinkRules.isDirect(UInt32(clamping: slot)):
            guard let guest = engine.roomGuestScreens.first(where: { $0.slot == slot }) else { return }
            youPicked()
            // One share at a time: what is up makes way, as it does for a laptop.
            if engine.shareTarget.kind != .nothing { engine.stopRoomShare() }
            putUp(guest)
        case .showScreen:
            youPicked()
            forget()
            engine.shareRoomLaptop(slot)
        case .stopShowing:
            guard engine.shareTarget.kind == .presentation, line.onAirSlot == slot else { return }
            youPicked()
            forget()
            engine.stopRoomShare()
        case .remove:
            forget()   // taken away on purpose: it does not get the screen back
            line.removePresenter(slot: slot)
        default: break
        }
    }

    private func show(_ slot: Int) {
        act(slot, .showScreen)
        redraw()
    }

    /// The audience screen is plugged into this laptop now. Their screen goes on stage too: it is what the audience sees.
    private func useLaptop(_ slot: Int?) {
        // Cancel goes back to how it was; only a screen a laptop had is put up here again.
        let hadIt = visit.state.cable.keepsMyScreenClosed
        visit.state.cable.choose(slot)
        if let slot {
            guard visit.state.cable.chosen == slot else { return }
            keep(visit.state.presence.entries.first { $0.presenter.slot == slot }.map { Self.name($0.presenter) })
            // With something shared, only the audience screen moves.
            if RoomLaptopShows.choosingShows(sharedNow) { show(slot) }
        } else {
            keep(nil)
            if hadIt, let mine = screen(), !mine.isOn, !mine.displays.isEmpty { turnOnMyScreen(mine.displayID) }
        }
    }

    /// Call after the audience screen's own presses are in `a`: an answer for a screen on this Mac takes it back from
    /// a laptop first.
    func wire(_ a: inout RoomActions) {
        // Day 27: the two controls on a presenter\u{2019}s card, for their computer sound.
        func slot(_ id: String) -> Int? { Int(id.dropFirst("laptop:".count)) }
        a.muteTheirSound = { id, muted in if let slot = slot(id) { PresenterSoundCore.shared.setMuted(muted, slot: slot) } }
        a.theirSoundVolume = { id, volume in if let slot = slot(id) { PresenterSoundCore.shared.setVolume(volume, slot: slot) } }
        a.showLaptop = { [weak self] in
            guard let self, let laptop = self.visit.state.laptopShows.asking else { return }
            self.visit.state.laptopShows.answered()
            self.show(laptop.slot)
        }
        a.laptopNotNow = { [weak self] in self?.change { $0.visit.state.laptopShows.answered() } }
        let showOn = a.audience.showOn
        a.audience.showOn = { [weak self] id, show in
            if show.use == .audience { self?.takeBack() }
            showOn(id, show)
        }
        let give = a.audience.give
        a.audience.give = { [weak self] id, role in
            if role == .audience { self?.takeBack() }
            give(id, role)
        }
        let turnOn = a.audience.turnOn
        a.audience.turnOn = { [weak self] id in self?.takeBack(); turnOn(id) }
        a.audience.useLaptop = { [weak self] slot in self?.change { $0.useLaptop(slot) } }
        a.audience.remindLaptop = { [weak self] in self?.change { $0.visit.state.cable.remind() } }
        a.audience.turnOffLaptop = { [weak self] in
            self?.change { $0.visit.state.cable.choose(nil); $0.keep(nil); $0.turnOffMyScreen() }
        }
        // Only while it is asked: no slot would mean My Mac, and take the screen off a laptop that has it.
        a.audience.cableYes = { [weak self] in
            guard let slot = self?.visit.state.cable.askingSlot else { return }
            self?.change { $0.useLaptop(slot) }
        }
        a.audience.cableNotNow = { [weak self] in self?.change { $0.visit.state.cable.notNow() } }
    }

    private func change(_ body: (RoomLaptops) -> Void) {
        body(self)
        redraw()
    }
}
