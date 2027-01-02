//
//  RoomAudienceScreens.swift
//  Greenroom Rooms
//
//  The open room's screens: when they are looked at, what `RoomScreens` is told, and which window belongs where.
//  `LiveRoomAudience` only opens, moves and closes them. Foundation only, so the tests drive it with a made-up desk.
//

import Foundation

/// The audience screen's window as it is.
struct RoomProjectorWindow: Equatable {
    var isOpen = false
    var screen: String?
    var isFullScreen = false
}

/// What the screens need of the Mac.
@MainActor protocol RoomScreenDesk: AnyObject {
    var roomIsOpen: Bool { get }
    var now: TimeInterval { get }
    var mainDisplayAsleep: Bool { get }
    var projector: RoomProjectorWindow { get }
    func read() -> RoomDesk
    /// `revision`: the window is seen once a picture made for it is there (`RoomRevealGate`). `groundAtOnce`: the
    /// display held a window of ours a moment ago, so it is plain ground until then.
    func openProjector(on id: String, revision: Int, groundAtOnce: Bool)
    func closeProjector()
    /// Other audience displays, showing the Projector\u{2019}s picture. The last two as for the Projector.
    func showCopies(on ids: [String], revision: Int, groundAtOnce: Set<String>)
    func showPeople(_ displays: [RoomMineDisplay])
    /// `names`: what is written under each number.
    func showNumbers(_ numbers: [String: Int], names: [String: String], asked: String?)
    func keepRoomInSight()
    /// A question came up that may not be seen.
    func callAttention()
    /// Runs `work` on a later turn; the result calls it off.
    @discardableResult func later(_ delay: TimeInterval, _ work: @escaping @MainActor () -> Void) -> () -> Void
    func log(_ line: String)
}

@MainActor final class RoomAudienceScreens {
    private unowned let desk: RoomScreenDesk
    /// Something here changed: the room is to be drawn again.
    var changed: () -> Void = {}
    /// Said briefly over the room.
    var say: (String) -> Void = { _ in }
    /// How a change of the room's setup is kept.
    var keep: (UUID, (inout RoomSetup) -> Void) -> Void = { _, _ in }
    /// Turn it off: Blank is undone with it.
    var turnedOff: () -> Void = {}

    private(set) var roomID: UUID?
    private(set) var rules = RoomScreens()
    private(set) var isUp = false
    /// The card was opened by hand.
    private(set) var isCardOpen = false
    private(set) var note: String?
    /// What was last put on the displays. Every repair asks this.
    private(set) var applied = RoomScreenPlan()
    /// Goes up when the audience\u{2019}s picture must be made again: its layout, or the screen turned on.
    private(set) var pictureRevision = 1
    /// The screen the Projector was last put on.
    private var placed: String?
    private var placedAt: TimeInterval = 0
    /// How often it had to be put back on this screen.
    private var goes = 0
    /// A presenter's laptop has the audience screen, so this Mac's window stays closed.
    private var heldByLaptop = false
    /// It is up on their laptop, not only kept off this Mac.
    private var upOnLaptop = false
    /// The laptop\u{2019}s own display has been seen, so its going is the lid.
    private var hadLaptop = false
    /// The audience screen the shut lid took: it does not become the room\u{2019}s screen while there is another.
    private var shutOn: String?
    /// Calls off the look that is waiting for the screens to stop moving.
    private var settling: (() -> Void)?

    init(desk: RoomScreenDesk) { self.desk = desk }

    /// The displays in use, the audience\u{2019}s or private: the bar never goes on one.
    var usedScreens: [String] { rules.audienceOn + rules.mine.map(\.id) }
    /// This Mac draws the audience screen: not while a presenter\u{2019}s laptop has it.
    var isUpHere: Bool { rules.on != nil && !heldByLaptop }
    /// The audience's alone: any window of ours may be on a private display.
    var audienceScreens: [String] { rules.audienceOn }

    // MARK: The room

    func open(_ id: UUID, setup: RoomSetup) {
        roomID = id
        send(setup.opening)
    }

    /// The room has its picture, or lost it to reopen as a call. True when it has just come up.
    @discardableResult
    func follow(up: Bool) -> Bool {
        if up && !isUp {
            isUp = true
            lookSoon(after: 0.2)
            return true
        }
        if !up && isUp {
            // The room is reopening as a call: its screens are kept.
            send(.reopenAsCall)
            isUp = false
        }
        return false
    }

    /// The room closed: the screens are taken off.
    func close() {
        guard roomID != nil else { return }
        settling?()
        settling = nil
        send(.close)
        desk.showNumbers([:], names: [:], asked: nil)
        desk.showPeople([])
        desk.showCopies(on: [], revision: pictureRevision, groundAtOnce: [])
        desk.closeProjector()
        applied = RoomScreenPlan()
        roomID = nil; note = nil; placed = nil
        isCardOpen = false; isUp = false
        heldByLaptop = false; upOnLaptop = false
        hadLaptop = false; shutOn = nil
    }

    // MARK: The Mac

    /// A screen came, went or changed, or a window of ours moved to another.
    func screensMoved() {
        wakeIfLit()
        lookSoon()
    }

    func sleep() {
        settling?()
        settling = nil
        send(.sleep)
    }

    func wake() {
        send(.wake)
        lookSoon(after: 3)
    }

    /// Every two seconds while a room is up, in case a notice never came.
    func poll() {
        wakeIfLit()
        guard !rules.asleep, settling == nil else { return }
        // A change already settling is left to settle; else the windows are put back where they belong.
        if world().world != rules.held { lookSoon() } else { reconcile() }
    }

    private func wakeIfLit() {
        guard RoomScreenFeed.missedWake(asleep: rules.asleep, mainDisplayAsleep: desk.mainDisplayAsleep) else { return }
        send(.wake)
    }

    func laptop(holdsMyScreen: Bool, live: Bool) {
        upOnLaptop = live
        guard holdsMyScreen != heldByLaptop else { return }
        heldByLaptop = holdsMyScreen
        desk.later(0) { [weak self] in self?.reconcile() }
    }

    // MARK: Looking

    /// A change is acted on once, when it has stopped moving.
    private func lookSoon(after delay: TimeInterval = 0.6) {
        guard roomID != nil else { return }
        settling?()
        settling = desk.later(delay) { [weak self] in self?.look() }
    }

    private func look() {
        settling = nil
        guard roomID != nil, isUp, desk.roomIsOpen else { return }
        let was = rules.on
        let (seen, present, mirrored, builtIn) = world()
        if builtIn != nil { hadLaptop = true }
        send(.world(seen, at: desk.now))
        if !heldByLaptop && RoomScreenFeed.lidShut(was: was, on: rules.on, present: present, builtIn: builtIn,
                                                   hadLaptop: hadLaptop) {
            shutOn = was
            note = RoomAudienceRules.lidShut
            say(RoomAudienceRules.lidShut)
        } else if RoomScreenFeed.unplugged(was: was, on: rules.on, present: present,
                                    mirrored: was.map(mirrored.contains) ?? false) {
            // Not news once a laptop has it: the cable was moved on purpose.
            if !heldByLaptop { note = RoomAudienceRules.unplugged; say(RoomAudienceRules.unplugged) }
        } else if rules.on != nil {
            note = nil
            shutOn = nil
        }
        changed()
    }

    private func world() -> (world: ScreenWorld, present: [String], mirrored: Set<String>, builtIn: String?) {
        let now = desk.read()
        let present = now.screens.map(\.id)
        // A screen only just pulled is still spoken for: the room's window put back on it does not make it the room's.
        let claimed = rules.claimed + [shutOn].compactMap { $0 }
        let roomScreen = RoomScreenFeed.roomScreen(window: now.window, bar: now.bar, last: rules.held?.roomScreen,
                                                   builtIn: now.builtIn, present: present, used: claimed)
        let mirrors = RoomScreenFeed.freeMirrors(now.mirrors, roomScreen: roomScreen)
        let world = RoomScreenFeed.world(now.screens.filter { !mirrors.unlisted.contains($0.id) },
                                         roomScreen: roomScreen, builtIn: now.builtIn,
                                         mirrored: now.mirrored.subtracting(mirrors.free))
        return (world, present + Array(now.mirrored), now.mirrored, now.builtIn)
    }

    private func send(_ event: RoomScreens.Event) {
        let answers = rules.answers, uses = rules.uses, layout = rules.layout, roles = rules.roles,
            hadAudience = rules.on != nil
        let asked = rules.question
        defer {
            if let question = rules.question, question != asked { desk.callAttention() }
        }
        for line in rules.handle(event) { desk.log(line) }
        if rules.layout != layout || (!hadAudience && rules.on != nil) { pictureRevision += 1 }
        if rules.isOpen, let roomID {
            // A press on a display chose the audience\u{2019}s layout.
            var chosen: RoomAudienceLayout?
            if isPress(event), rules.layout != layout { chosen = RoomAudienceLayout(word: rules.layout) }
            if rules.answers != answers || rules.uses != uses || rules.roles != roles || chosen != nil {
                keep(roomID) { [rules] in
                    $0.took(rules)
                    if let chosen { $0.audience.layout = chosen }
                }
            }
        }
        // Blank is undone once nothing is the audience\u{2019}s.
        if isPress(event), hadAudience, rules.on == nil { turnedOff() }
        // Not while the room is being drawn: opening a window publishes.
        desk.later(0) { [weak self] in self?.reconcile() }
    }

    /// A press on a display.
    private func isPress(_ event: RoomScreens.Event) -> Bool {
        switch event {
        case .show, .give: return true
        default: return false
        }
    }

    // MARK: The windows

    /// Puts the plan on the displays in one turn: what no longer belongs is taken off, then what is new is placed
    /// and shown. The only place a window of the audience\u{2019}s or of yours is opened or closed.
    private func reconcile() {
        guard roomID != nil, isUp, desk.roomIsOpen else {
            applied = RoomScreenPlan()
            desk.showPeople([])
            desk.showCopies(on: [], revision: pictureRevision, groundAtOnce: [])
            return desk.showNumbers([:], names: [:], asked: nil)
        }
        // First: it may put the room\u{2019}s window in front, which the plan says.
        desk.keepRoomInSight()
        let numbers = rules.numbers
        desk.showNumbers(numbers, names: Dictionary(uniqueKeysWithValues: numbers.keys.map { ($0, rules.label($0)) }),
                         asked: rules.question)
        let was = applied
        let plan = RoomScreenPlan.make(rules, heldByLaptop: heldByLaptop, desk: desk.read(), revision: pictureRevision)
        applied = plan

        // Take off.
        if placed != nil && placed != plan.projector || plan.projector == nil && desk.projector.isOpen {
            // Also lets go of the engine\u{2019}s own wait for the screen to come back.
            placed = nil
            desk.closeProjector()
        }
        let had = Set(was.displays.filter { $0.shows != .nothing }.map(\.id))
        desk.showCopies(on: was.copies.filter(plan.copies.contains), revision: plan.revision, groundAtOnce: had)
        // Takes off before it puts up.
        desk.showPeople(plan.mine)

        // Place and show.
        desk.showCopies(on: plan.copies, revision: plan.revision, groundAtOnce: had)
        guard let id = plan.projector else { return }
        if placed == id {
            // Not while it is still going full screen.
            guard desk.now - placedAt > 4 else { return }
            let window = desk.projector
            guard RoomScreenFeed.misplaced(wanted: id, open: window.isOpen, on: window.screen,
                                           fullScreen: window.isFullScreen, goes: goes) else { return }
            goes += 1
            desk.log("had to put the audience window right: open \(window.isOpen), on its display "
                        + "\(window.screen == id), filling it \(window.isFullScreen), go \(goes)")
        } else {
            goes = 0
        }
        placed = id
        placedAt = desk.now
        desk.openProjector(on: id, revision: plan.revision, groundAtOnce: had.contains(id))
        changed()
    }

    // MARK: Presses

    /// The pill or More: a display still waiting is asked about, and the panel is open. While the question may be up
    /// it takes the panel's place; behind the door, the share card or the count down the panel shows (`RoomModel.card`).
    func openCard() {
        send(.askAgain)
        isCardOpen = true
        changed()
    }

    /// More's row: the settings of the audience screen in use, even while another display waits.
    func openFromMore() {
        guard rules.on != nil else { return openCard() }
        // Each press of "later" puts one away: two displays can be waiting.
        for _ in 0...rules.screens.count where rules.isAsking { send(.later) }
        isCardOpen = true
        changed()
    }

    /// The card closed, or another took its place. The question is not the card's: it stays up.
    func closeCard() { isCardOpen = false }

    /// A press on a display: it shows this.
    func show(_ id: String, _ what: DisplayShow) {
        send(.show(id, what))
        note = nil
        changed()
    }

    /// A press on a display: it is this screen.
    func give(_ id: String, _ role: RoomScreenRole) {
        send(.give(id, role))
        note = nil
        changed()
    }

    /// The panel\u{2019}s and the web\u{2019}s Turn off.
    func turnOff(second: Bool) {
        if !second { turnedOff() }
        send(.turnOff(second ? .people : .audience))
        changed()
    }

    /// The audience screen is to be on this display, and no other.
    func turnOn(_ id: String) {
        for other in rules.audienceOn where other != id { send(.notNow(other)) }
        show(id, .audience(layout: rules.layout))
    }

    func swap() {
        send(.swap)
        changed()
    }

    /// The open room\u{2019}s audience layout changed some other way.
    func follow(layout word: String) {
        guard roomID != nil, word != rules.layout else { return }
        desk.later(0) { [weak self] in
            guard let self, self.roomID != nil, word != self.rules.layout else { return }
            self.send(.layout(word))
            // The picture has this layout already: it is told it is the one wanted.
            self.changed()
        }
    }

    /// The open room\u{2019}s settings were changed: it acts at once.
    func apply(_ setup: RoomSetup, swapped: Bool) {
        if swapped { return send(.swap) }
        // A display made another screen, or given another layout.
        let moved = setup.screens.filter { told in
            guard told.use == .people, told.role != nil else { return false }
            return rules.answers.first { $0.identity.uuid == told.identity.uuid }.map { $0.role != told.role }
                ?? rules.screens.contains { $0.id == told.identity.uuid }
        }
        // A display given something else by itself (Describe it, "Save changes").
        let given = setup.screens.filter { told in
            !moved.contains { $0.identity.uuid == told.identity.uuid } && rules.answers.first { $0.identity.uuid == told.identity.uuid }.map { $0.show != told.show }
                ?? (told.show != .nothing && rules.screens.contains { $0.id == told.identity.uuid })
        }
        let back = rules.answers.filter { answer in
            answer.use == .nothing && !setup.screens.contains { $0.identity.uuid == answer.identity.uuid }
        }
        // What differs was all worked out above, before anything here is told.
        if setup.myScreens != rules.roles { send(.screens(setup.myScreens)) }
        if setup.uses != rules.uses || setup.mineLayout != rules.own { send(.uses(setup.uses, own: setup.mineLayout)) }
        if setup.audience.layout.word != rules.layout { send(.layout(setup.audience.layout.word)) }
        for answer in back { send(.askAbout(answer.identity.uuid)) }
        // Last: what was said for one display stands over what was said for them all.
        for told in moved { send(.give(told.identity.uuid, told.given)) }
        for told in given { send(.show(told.identity.uuid, told.show)) }
    }

    func wire(_ a: inout RoomAudienceActions) {
        a.showOn = { [weak self] in self?.show($0, $1) }
        a.give = { [weak self] in self?.give($0, $1) }
        a.displayNotNow = { [weak self] in self?.send(.notNow($0)); self?.changed() }
        a.displayLater = { [weak self] in self?.send(.later); self?.changed() }
        a.forgetDisplay = { [weak self] in self?.send(.forget($0)); self?.changed() }
        a.turnOn = { [weak self] in self?.turnOn($0) }
        a.turnOff = { [weak self] in self?.turnOff(second: false) }
        a.openCard = { [weak self] in self?.openCard() }
        a.closeCard = { [weak self] in self?.closeCard(); self?.changed() }
        a.dismissQuestion = { [weak self] in self?.send(.later); self?.changed() }
    }

    // MARK: Drawing the room

    /// What the card and the question show of the screens.
    func write(into audience: inout RoomAudience) {
        audience.isOn = rules.on != nil
        audience.peopleDisplayID = rules.peopleOn
        audience.ticked = (rules.question ?? rules.peopleOn).map { rules.ticked(for: $0) }
            ?? SecondPiece.first
        audience.isCardOpen = isCardOpen
        audience.saysMirrored = rules.saysMirrored
        audience.asked = isCardOpen
        audience.displays = rules.screens.map {
            RoomAudienceDisplay(id: $0.id, name: rules.label($0.id), short: rules.shortLabel($0.id),
                                number: rules.numberOf[$0.id])
        }
        audience.displayID = rules.on ?? audience.displays.first?.id ?? ""
        audience.ask = rules.ask
        audience.known = rules.known
        audience.isMirrored = rules.mirrored || rules.someMirrored
        audience.hasNewScreen = rules.hasNewScreen
        audience.displaysRead = rules.held != nil
        audience.note = note
    }
}
