//
//  RoomScreensRules.swift
//  Greenroom Rooms
//
//  "What should this display show?" as one state machine (day 27, displays by device). Every change goes in as an
//  event; which display shows what, which one is asked about and which wait come out. Nothing is put on a display
//  without a press, but for one back within a minute, which is as it was. What each display showed is kept with the
//  display itself (`ScreenAnswer`); which screen of yours it has is in `RoomScreensRules+Roles`.
//  Foundation only, so the test target compiles it as it is.
//

import Foundation

struct RoomScreens: Equatable {
    static let offered: [ScreenUse] = [.audience, .people, .nothing]
    /// A screen back within this is the same visit: a loose cable, sleep. It goes back to what it was.
    static let flicker: TimeInterval = 60

    enum Event: Equatable {
        /// `layout`: the room\u{2019}s audience layout word. `own`: its own private layout. `screens`: yours; nil for a
        /// room that has only the one in `uses` and `own`.
        case open([ScreenAnswer], uses: RoomScreenUses? = nil, layout: String = "room", own: String? = nil,
                  screens: [RoomMyScreen]? = nil)
        /// Your screens were changed: named, laid out, added, removed.
        case screens([RoomMyScreen])
        /// A press: this display is this screen.
        case give(String, RoomScreenRole)
        /// Room settings or the web changed what displays are for, or what a private one holds.
        case uses(RoomScreenUses?, own: String? = nil)
        /// The audience screen\u{2019}s layout was changed.
        case layout(String)
        /// The audience\u{2019}s and the private ones change places.
        case swap
        case close
        /// Plug, unplug, mirror, extend, or the room's window on another screen.
        case world(ScreenWorld, at: TimeInterval)
        case sleep, wake
        case reopenAsCall
        /// A press: this display shows this. For one that is not here it changes what is remembered.
        case show(String, DisplayShow)
        /// Not this visit; what is remembered stays.
        case notNow(String)
        /// The question was closed: ask me later.
        case later
        /// The pill or More was pressed: what was closed is asked again.
        case askAgain
        /// Every display of this use goes dark for this visit.
        case turnOff(ScreenUse)
        case forget(String)
        /// Room settings took a "Leave it as it is" back.
        case askAbout(String)
    }

    /// One that left a moment ago, as it was.
    struct Away: Equatable {
        var at: TimeInterval
        var identity: ScreenIdentity
        var show: DisplayShow?
        var role: String?
        var skipped: Bool
        var dismissed: Bool
    }

    var answers: [ScreenAnswer] = []
    /// Your screens, the first one first.
    var roles = [RoomMyScreen(id: RoomScreenRoles.ids[0])]
    /// Which of them each display has now.
    var shownRole: [String: String] = [:]
    private(set) var isOpen = false
    private(set) var asleep = false
    /// The extra screens now, in the order they came.
    private(set) var screens: [ScreenSeen] = []
    private(set) var mirrored = false
    private(set) var someMirrored = false
    var uses: RoomScreenUses?
    /// The audience screen\u{2019}s layout: one picture, wherever it is shown.
    private(set) var layout = "room"
    var own: String?
    /// What is on each display now. Never `.nothing`.
    var shown: [String: DisplayShow] = [:]
    /// "Not now", "Leave it as it is", turned off: not asked about again this visit.
    var skipped: Set<String> = []
    private var dismissed: Set<String> = []
    private var mirrorDismissed = false
    var gone: [String: Away] = [:]
    /// Each display's number, by id: given as it first appears (several at once, left to right) and kept until the
    /// room closes, through unplugging. The one number a display is called by.
    private(set) var numberOf: [String: Int] = [:]
    /// The displays of the asking there is now, in the order they are asked.
    private var round: [String] = []
    /// The audience display that was first: the Projector stays there while others copy it.
    private var primary: String?
    /// The screens as last taken in, to compare with the real ones: a notice can be missed.
    private(set) var held: ScreenWorld?

    // MARK: What comes out

    private func showing(_ use: ScreenUse) -> [String] {
        guard isOpen, !mirrored else { return [] }
        return screens.map(\.id).filter { shown[$0]?.use == use }
    }
    /// Every display the audience sees, the Projector\u{2019}s first.
    var audienceOn: [String] {
        let all = showing(.audience)
        guard let primary, all.contains(primary) else { return all }
        return [primary] + all.filter { $0 != primary }
    }
    var mine: [RoomMineDisplay] {
        showing(.people).compactMap { id in
            guard case .mine(let pieces, let own) = shown[id] else { return nil }
            return RoomMineDisplay(id: id, pieces: pieces, own: own)
        }
    }
    /// The display the Projector is on.
    var on: String? { audienceOn.first }
    /// The first private display.
    var peopleOn: String? { mine.first?.id }

    private func waits(_ screen: ScreenSeen) -> Bool {
        shown[screen.id] == nil && !skipped.contains(screen.id) && !leftAlone(screen)
    }
    private func leftAlone(_ screen: ScreenSeen) -> Bool {
        // Two alike cannot be told apart for a picture, but leaving one alone shows nothing to anybody: its own stands.
        match(screen.identity)?.leftAlone == true || answers.contains { $0.leftAlone && $0.identity == screen.identity }
    }
    private var waiting: [String] { screens.filter(waits).map(\.id) }
    /// The one display being asked about.
    var question: String? { isOpen ? waiting.first { !dismissed.contains($0) } : nil }
    /// Mirrored screens are said, never passed over.
    var saysMirrored: Bool { isOpen && (mirrored || someMirrored) && !mirrorDismissed }
    /// A question is up. It is the only place to choose: the audience card is never open beside it.
    var isAsking: Bool { question != nil || saysMirrored }
    /// Something waits behind the pill.
    var hasNewScreen: Bool { isOpen && (mirrored || someMirrored || !waiting.isEmpty) }

    var ask: DisplayAsk? {
        guard let id = question, let seen = screens.first(where: { $0.id == id }) else { return nil }
        var last = match(seen.identity)?.show
        if last == .nothing { last = nil }
        var role: String?
        // Yours is asked about again as the screen it was, as that screen is now.
        if case .mine = last {
            role = match(seen.identity)?.role
            let screen = roles.first { $0.id == role }
            if screen == nil { (last, role) = (nil, nil) }
            else { last = screen?.show }
        }
        // One picture: what another audience display shows now is what this one would.
        if case .audience = last, on != nil { last = .audience(layout: layout) }
        let at = round.firstIndex(of: id).map { $0 + 1 }
        return DisplayAsk(id: id, name: label(id), last: last, at: round.count > 1 ? at : nil,
                          of: round.count > 1 ? round.count : nil, role: role, round: turns, number: numberOf[id])
    }

    /// The displays here, as they are, then the ones remembered.
    var known: [DisplayKnown] {
        let here = screens.map {
            DisplayKnown(id: $0.id, name: label($0.id), show: shown[$0.id] ?? .nothing, isHere: true, role: shownRole[$0.id])
        }
        let ids = Set(screens.map(\.id))
        return here + answers.filter { !ids.contains($0.identity.uuid) && ($0.show != .nothing || $0.leftAlone) }.map {
            DisplayKnown(id: $0.identity.uuid, name: $0.identity.displayName, show: $0.show, role: $0.role)
        }
    }

    /// What it showed last time, when that can be told for sure.
    func lastTime(of id: String) -> ScreenUse? {
        guard let seen = screens.first(where: { $0.id == id }), let answer = match(seen.identity),
              answer.use != .nothing else { return nil }
        return answer.use
    }

    /// What is ticked for this display: now, else last time, else the room\u{2019}s.
    func ticked(for id: String) -> [SecondPiece] {
        if case .mine(let pieces, _) = shown[id] { return pieces }
        let kept = screens.first { $0.id == id }.flatMap { match($0.identity)?.held }
        return kept ?? uses?.pieces ?? SecondPiece.first
    }

    /// The stored answer for a screen, only when it can be told for sure.
    func match(_ screen: ScreenIdentity) -> ScreenAnswer? {
        let others = screens.map(\.identity).filter { $0.uuid != screen.uuid }
        if screen.serial == 0, others.contains(where: { $0.sameDevice(screen) && $0.name == screen.name }) { return nil }
        if let byPort = answers.first(where: { $0.identity.uuid == screen.uuid }),
           byPort.identity.vendor == 0 || (byPort.identity.vendor == screen.vendor && byPort.identity.model == screen.model
            && (byPort.identity.serial == 0 || screen.serial == 0 || byPort.identity.serial == screen.serial)) {
            // Two of a kind remembered with different things: which this one is cannot be told.
            let twin = screen.serial == 0 && answers.contains {
                $0.identity.uuid != screen.uuid && $0.identity.sameDevice(screen) && $0.identity.name == screen.name
                    && $0.show != byPort.show
            }
            return twin ? nil : byPort
        }
        guard screen.serial != 0, !others.contains(where: { $0.sameDevice(screen) }) else { return nil }
        return answers.first { $0.identity.sameDevice(screen) }
    }

    /// Screens sharing a name, left to right.
    private func twins(of id: String) -> [ScreenSeen] {
        guard let seen = screens.first(where: { $0.id == id }) else { return [] }
        let same = screens.filter { $0.identity.name == seen.identity.name }
        return same.count > 1 ? same.sorted { $0.x < $1.x } : []
    }

    func label(_ id: String) -> String {
        let name = screens.first { $0.id == id }?.identity.displayName ?? ScreenIdentity(uuid: id).displayName
        let same = twins(of: id)
        guard let at = same.firstIndex(where: { $0.id == id }) else { return name }
        if same.count == 2 { return "\(name), the \(at == 0 ? "left" : "right") one" }
        // Said by place, never as a number: the display's own number is the only one.
        let place = at + 1
        let ending = (11...13).contains(place % 100) ? "th" : [1: "st", 2: "nd", 3: "rd"][place % 10] ?? "th"
        return "\(name), \(place)\(ending) from the left"
    }

    /// Nil unless several share the name: then 1, 2, left to right.
    func shortLabel(_ id: String) -> String? {
        let same = twins(of: id)
        return same.firstIndex { $0.id == id }.map { "\(same[$0].identity.name) \($0 + 1)" }
    }

    private var turns: [DisplayTurn] {
        guard round.count > 1 else { return [] }
        let known = Dictionary(uniqueKeysWithValues: known.filter(\.isHere).map { ($0.id, $0) })
        return round.map { id in
            let show = shown[id]
            return DisplayTurn(id: id, number: numberOf[id] ?? 0, name: label(id), show: show,
                               role: show == nil ? nil : known[id]?.given, putOff: show == nil && skipped.contains(id))
        }
    }

    /// The numbers on the screens while one is asked about: on it and on each still waiting, and on those sharing
    /// its name. Never over one that shows something.
    var numbers: [String: Int] {
        guard let question else { return [:] }
        let ids = waiting.filter { !dismissed.contains($0) } + twins(of: question).map(\.id).filter { shown[$0] == nil }
        return Dictionary(ids.compactMap { id in numberOf[id].map { (id, $0) } }, uniquingKeysWith: { a, _ in a })
    }

    /// Displays still spoken for, with those only just gone: the room\u{2019}s window put back on one does not take it.
    var claimed: [String] { Array(shown.keys) + gone.filter { $0.value.show != nil }.map(\.key) }

    // MARK: What goes in

    /// Returns the lines for the log.
    @discardableResult
    mutating func handle(_ event: Event) -> [String] {
        let before = (on: audienceOn, mine: mine.map(\.id), question: question, mirror: saysMirrored)
        var log: [String] = []
        switch event {
        case .open(let stored, let told, let word, let mineOwn, let mine):
            self = RoomScreens()
            (isOpen, answers, uses, layout, own) = (true, stored, told, word, mineOwn)
            roles = mine ?? [RoomMyScreen(id: RoomScreenRoles.ids[0], pieces: told?.pieces ?? SecondPiece.first, own: mineOwn)]
            RoomScreenRoles.read(&answers, into: &roles)
            log.append("the room opened with \(stored.count) remembered")
        case .close:
            self = RoomScreens()
            log.append("the room closed")
        case .world(let world, let at):
            if !isOpen { log.append("ignored a change: no room") }
            else if asleep { log.append("ignored a change: asleep") }
            else { apply(world, at: at, &log) }
        case .sleep: asleep = true; log.append("asleep")
        case .wake: asleep = false; log.append("awake")
        case .reopenAsCall: log.append("reopening as a call: displays kept")
        case .uses(let told, let mineOwn):
            take(told, own: mineOwn)
            log.append("told what displays are for")
        case .layout(let word):
            setLayout(word)
        case .swap:
            swap()
            log.append("swapped the displays")
        case .show(let id, let show):
            choose(id, show, &log)
        case .give(let id, let role):
            give(id, role, &log)
        case .screens(let list):
            take(screens: list)
            log.append("told what your screens are")
        case .notNow(let id):
            guard screens.contains(where: { $0.id == id }) else { break }
            (shown[id], shownRole[id]) = (nil, nil)
            skipped.insert(id)
            log.append("\(label(id)): not now")
        case .later:
            if let question { dismissed.insert(question); log.append("\(label(question)) closed without an answer") }
            else if saysMirrored { mirrorDismissed = true }
        case .askAgain:
            dismissed = []
            mirrorDismissed = false
        case .turnOff(let use):
            for (id, show) in shown where show.use == use { (shown[id], shownRole[id]) = (nil, nil); skipped.insert(id) }
            for (id, away) in gone where away.show?.use == use { gone[id]?.show = nil; gone[id]?.skipped = true }
            log.append("\(use.rawValue) turned off")
        case .forget(let id):
            let old = answers.first { $0.identity.uuid == id }?.use
            answers.removeAll { $0.identity.uuid == id }
            if let old { dropUse(old) }
            gone[id] = nil
            (shown[id], shownRole[id]) = (nil, nil)
            if screens.contains(where: { $0.id == id }) { skipped.insert(id) }
            log.append("forgot a display")
        case .askAbout(let id):
            answers.removeAll { $0.identity.uuid == id && $0.use == .nothing }
            skipped.remove(id)
            dismissed.remove(id)
            log.append("a display may be used again")
        }
        sync()
        settle()
        if audienceOn != before.on { log.append(on.map { "audience on \(label($0))" } ?? "audience off") }
        if mine.map(\.id) != before.mine { log.append("\(mine.count) private") }
        if let question, question != before.question { log.append("asked about \(label(question))") }
        if saysMirrored && !before.mirror { log.append("said the screens are mirrored") }
        return log
    }

    /// The first audience display keeps the Projector, and the round of questions is kept count of.
    private mutating func settle() {
        if primary.map({ shown[$0]?.use != .audience || !screens.map(\.id).contains($0) }) ?? true {
            primary = screens.map(\.id).first { shown[$0]?.use == .audience }
        }
        guard question != nil else { round = []; return }
        let asking = waiting.filter { !dismissed.contains($0) }
        round = round.filter { id in screens.contains { $0.id == id } && !dismissed.contains(id) }
        round += asking.filter { !round.contains($0) }
    }

    mutating func put(_ id: String, _ show: DisplayShow) {
        dismissed.remove(id)
        if show.use != .people { shownRole[id] = nil }
        if show == .nothing {
            shown[id] = nil
            skipped.insert(id)
            return
        }
        skipped.remove(id)
        shown[id] = show
        if case .audience(let word) = show {
            if on == nil { primary = id }
            setLayout(word)
        }
    }

    private mutating func setLayout(_ word: String) {
        layout = word
        for (id, show) in shown where show.use == .audience {
            shown[id] = .audience(layout: word)
            if let seen = screens.first(where: { $0.id == id }) { remember(seen.identity, .audience(layout: word)) }
        }
    }

    private mutating func take(_ told: RoomScreenUses?, own mineOwn: String?) {
        let was = uses, hadOwn = own
        (uses, own) = (told, mineOwn)
        if was?.audience == true && told?.audience != true { handle(.turnOff(.audience)) }
        if was?.second == true && told?.second != true { handle(.turnOff(.people)) }
        // What your first screen holds was changed for the room: the display that has it follows.
        guard let told, told.pieces != (was?.pieces ?? SecondPiece.first) || mineOwn != hadOwn else { return }
        (roles[0].pieces, roles[0].own) = (told.pieces, mineOwn)
        follow()
    }

    private mutating func swap() {
        RoomSetupRules.swap(&answers)
        let role = shownRole.values.first ?? roles[0].id
        let mineShow = roles.first { $0.id == role }?.show ?? roles[0].show
        for (id, show) in shown {
            shown[id] = show.use == .audience ? mineShow : .audience(layout: layout)
            shownRole[id] = show.use == .audience ? role : nil
        }
        primary = nil
    }

    /// Kept with the display. `telling`: the room\u{2019}s uses, which the web reads, follow.
    mutating func remember(_ identity: ScreenIdentity, _ show: DisplayShow, role: String? = nil, telling: Bool = true) {
        let had = answers.first {
            $0.identity.uuid == identity.uuid || (identity.serial != 0 && $0.identity.sameDevice(identity))
        }
        let old = had?.use
        forget(identity)
        var answer = ScreenAnswer(identity: identity, show: show)
        if show.use != .people { answer.pieces = had?.held }
        else { answer.role = role ?? had?.role }
        answers.append(answer)
        guard telling else { return }
        if show != .nothing {
            var next = uses ?? RoomScreenUses()
            if show.use == .audience { next.audience = true }
            if show.use == .people { next.second = true }
            uses = next
        }
        if let old, old != show.use { dropUse(old) }
    }

    mutating func forget(_ identity: ScreenIdentity) {
        answers.removeAll {
            $0.identity.uuid == identity.uuid || (identity.serial != 0 && $0.identity.sameDevice(identity))
        }
    }

    /// A use no remembered display has any more is not wanted either.
    private mutating func dropUse(_ use: ScreenUse) {
        if answers.isEmpty { uses = nil; return }
        guard !answers.contains(where: { $0.use == use }) else { return }
        if use == .audience { uses?.audience = false }
        if use == .people { uses?.second = false }
    }

    private mutating func apply(_ world: ScreenWorld, at: TimeInterval, _ log: inout [String]) {
        held = world
        for (id, away) in gone where at - away.at > Self.flicker { gone[id] = nil }
        if !world.mirrored && !world.someMirrored { mirrorDismissed = false }
        mirrored = world.mirrored
        someMirrored = world.someMirrored
        let extras = world.screens.filter { $0.id != world.roomScreen }
        let old = screens.map(\.id)
        let now = extras.map(\.id)
        for seen in screens where !now.contains(seen.id) {
            let id = seen.id
            log.append("\(label(id)) is no longer an extra display")
            gone[id] = Away(at: at, identity: seen.identity, show: shown[id], role: shownRole[id],
                            skipped: skipped.contains(id), dismissed: dismissed.contains(id))
            (shown[id], shownRole[id]) = (nil, nil)
            skipped.remove(id)
            dismissed.remove(id)
        }
        let came = extras.filter { !old.contains($0.id) }.sorted { $0.x < $1.x }
        screens = old.compactMap { id in extras.first { $0.id == id } } + came
        for seen in came where numberOf[seen.id] == nil { numberOf[seen.id] = numberOf.count + 1 }
        let back = now.filter { !old.contains($0) && gone[$0] != nil }
        for id in now where !old.contains(id) { log.append("\(label(id)) \(back.contains(id) ? "came back" : "appeared")") }
        for seen in extras where back.contains(seen.id) {
            guard let away = gone[seen.id], away.identity.sameDevice(seen.identity), canRestore(away, seen) else { continue }
            if away.skipped { skipped.insert(seen.id) }
            if away.dismissed { dismissed.insert(seen.id) }
            guard var show = away.show else { continue }
            if case .audience = show { show = .audience(layout: layout) }
            if case .mine = show {
                guard let role = away.role,
                      let screen = roles.first(where: { $0.id == role }) else { continue }
                (show, shownRole[seen.id]) = (screen.show, role)
            }
            shown[seen.id] = show
        }
        for id in back { gone[id] = nil }
    }

    /// Two alike with no number may have changed places while both were out: nothing private goes back by itself then.
    private func canRestore(_ away: Away, _ seen: ScreenSeen) -> Bool {
        guard seen.identity.serial == 0, away.show?.use == .people else { return true }
        return !gone.values.contains {
            $0.identity.uuid != seen.id && $0.identity.sameDevice(seen.identity) && $0.show != away.show
        }
    }
}
