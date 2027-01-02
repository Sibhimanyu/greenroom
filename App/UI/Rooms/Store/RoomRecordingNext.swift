//
//  RoomRecordingNext.swift
//  Greenroom Rooms
//
//  Next (plans/rooms/briefs/day-28-recording-next.md): while recording, a press on a layout gets it ready, and it
//  is taken by a second press or "Switch to this". Pure: the state, its rules and what the panel is given. Never
//  saved with the room. The audience screen gets layouts ready the same way (`RoomAudienceNext`): one state
//  machine, general over what is chosen.
//

import Foundation

/// What the panel draws of Next.
struct RoomRecordingNextShown: Equatable {
    /// Somebody a press records alone: participants only, never you, never Team.
    struct Person: Identifiable, Equatable {
        /// The picture's own number.
        var id: UInt32
        var name: String
        var tint: RoomTint = .wheat
        var talking = false
        var cameraOn = true
        var initials: String { FaceTile.initials(name) }
    }

    var recording = false
    /// What is in Next; nil: no Next block.
    var ready: RoomRecordingMode?
    var readyTitle = ""
    /// It dropped a moment ago and may be back: "Switch to this" is off, and this says why.
    var blocked: String?
    var canGoBack = false
    /// Why Next was cleared.
    var gone: String?
    /// How many layouts appear when someone else joins.
    var more = 0
    /// By name.
    var people: [Person] = []
}

/// What can be got ready.
protocol RoomNextChoice: Equatable {
    /// With this on the screen, a press on `asked` would change nothing.
    func shows(_ asked: Self) -> Bool
    /// Why it can not be shown any more, in the words `title` was got ready under.
    func why(_ title: String) -> String
}

extension RoomNextChoice {
    func shows(_ asked: Self) -> Bool { self == asked }
}

typealias RoomRecordingNext = RoomNext<RoomRecordingMode>

struct RoomNext<Choice: RoomNextChoice>: Equatable {
    /// What is on now, or was. `myView`: the recording with no layout of its own.
    enum On: Equatable {
        case myView
        case layout(Choice)

        func shows(_ asked: Choice) -> Bool {
            if case .layout(let now) = self { return now.shows(asked) }
            return false
        }

        /// The same on the screen, however it was asked for.
        func same(_ other: On) -> Bool {
            switch (self, other) {
            case (.myView, .myView): return true
            case (.layout(let a), .layout(let b)): return b.shows(a)
            default: return false
            }
        }
    }

    private(set) var ready: Choice?
    /// The name it was got ready under: whoever left is no longer listed to be asked.
    private(set) var readyTitle = ""
    private(set) var back: On?
    /// The one before can be shown now.
    private(set) var canGoBack = false
    /// Since when what is in Next can not be shown; nil: it can.
    private var lostAt: TimeInterval?
    /// What is in Next dropped a moment ago.
    var waiting: Bool { lostAt != nil }
    var blocked: String? { waiting ? ready.map { $0.why(readyTitle) + ". Waiting a moment." } : nil }
    private(set) var gone: String?
    /// What was on when last looked at, while recording: a change from it is a switch.
    private var seen: On?

    /// A press on a layout or a person. Returns what to show from now; nil: the screen is not touched.
    mutating func press(_ mode: Choice, title: String, on: On, recording: Bool) -> On? {
        gone = nil
        guard recording else { ready = nil; lostAt = nil; return .layout(mode) }
        if on.shows(mode) { ready = nil; lostAt = nil; return nil }
        // A second press on what is ready takes it.
        if let ready, ready.shows(mode) { return take(on: on) }
        hold(mode, title: title)
        return nil
    }

    /// Got ready and never taken by this: a layout saved in the editor.
    mutating func stage(_ mode: Choice, title: String, on: On, live: Bool) -> On? {
        gone = nil
        guard live else { ready = nil; lostAt = nil; return .layout(mode) }
        if on.shows(mode) { ready = nil; lostAt = nil } else { hold(mode, title: title) }
        return nil
    }

    private mutating func hold(_ mode: Choice, title: String) {
        lostAt = nil
        ready = mode
        readyTitle = title
    }

    /// "Switch to this".
    mutating func take(on: On) -> On? {
        guard let mode = ready, !waiting else { return nil }
        ready = nil
        gone = nil
        back = on
        canGoBack = true
        seen = .layout(mode)
        return seen
    }

    /// What is on is now called this, and nothing was switched: the screen kept a layout\u{2019}s old self.
    mutating func renamed(_ on: On) { seen = on }

    /// "Go back to the last one": once.
    mutating func goBack() -> On? {
        guard canGoBack, let last = back else { return nil }
        back = nil
        canGoBack = false
        ready = nil
        lostAt = nil
        gone = nil
        seen = last
        return last
    }

    /// Escape, or the panel was closed.
    mutating func clear() {
        ready = nil
        lostAt = nil
        gone = nil
    }

    /// How long a person or a share may be gone before Next lets go of it.
    static var wait: TimeInterval { 2 }

    /// The room as it is now. `can`: whether a layout can still be shown.
    mutating func update(recording: Bool, on: On, now: TimeInterval, can: (Choice) -> Bool) {
        guard recording else { self = RoomNext(); return }
        // A helper, a key or Auto\u{2019}s own choice changed it: Next stays.
        if let seen, !on.same(seen) { back = seen }
        seen = on
        if let back, back.same(on) { self.back = nil }
        if case .layout(let mode)? = back { canGoBack = can(mode) } else { canGoBack = back != nil }
        guard let mode = ready else { lostAt = nil; return }
        if on.shows(mode) {
            ready = nil
            lostAt = nil
        } else if can(mode) {
            lostAt = nil
        } else if let lost = lostAt, now - lost >= Self.wait {
            ready = nil
            lostAt = nil
            gone = Self.goneLine(mode, title: readyTitle)
        } else if lostAt == nil {
            lostAt = now
        }
    }

    static func goneLine(_ mode: Choice, title: String) -> String { mode.why(title) + ", so nothing is next" }
}

extension RoomRecordingMode: RoomNextChoice {
    func why(_ title: String) -> String {
        switch self {
        case .person: return "\(title) left"
        case .screenOnly, .screenAndSpeaker: return "The screen share ended"
        case .own: return "That layout was deleted"
        case .audience: return "There is no audience screen now"
        default: return "Too few people for \(title) now"
        }
    }
}

extension RoomNext where Choice == RoomRecordingMode {
    // MARK: Words

    static var startsOn: String { "Recording starts on" }
    static var nextTitle: String { "Next" }
    static var switchTo: String { "Switch to this" }
    static var goBack: String { "Go back to the last one" }
    static var onePerson: String { "Pick a person" }
    static var onRecording: String { "On the recording" }
    static var find: String { "Find by name" }
    static var noMatch: String { "No one by that name" }
    static var talking: String { "Talking" }
    static var cameraOff: String { "Camera off" }
    /// A search field only with more people than this.
    static var searchOver: Int { 6 }

    static func moreLine(_ count: Int) -> String? {
        count > 0 ? "\(count) more when someone else joins" : nil
    }

    // MARK: What can be shown

    /// The ready-made layouts and "Same as audience screen" go by the panel\u{2019}s own offer.
    static func can(_ mode: RoomRecordingMode, facts: RoomRecordingViewRules.Facts, own: [RoomOwnLayout],
                    people: [UInt32], audience: Bool) -> Bool {
        switch mode {
        case .own(let id): return own.contains { $0.id == id }
        case .person(let id): return people.contains(id)
        case .audience: return audience
        default: return RoomRecordingViewRules.offer(facts, chosen: nil, own: own).cards.contains { $0.mode == mode }
        }
    }

    static func more(_ facts: RoomRecordingViewRules.Facts, chosen: RoomRecordingMode?, own: [RoomOwnLayout]) -> Int {
        var joined = facts
        joined.others += 1
        let now = RoomRecordingViewRules.offer(facts, chosen: chosen, own: own).cards.map(\.mode)
        return RoomRecordingViewRules.offer(joined, chosen: chosen, own: own).cards.filter { !now.contains($0.mode) }.count
    }

    // MARK: Pick a person

    static func ordered(_ people: [RoomRecordingNextShown.Person]) -> [RoomRecordingNextShown.Person] {
        // By name as a person sorts them, and nobody is moved by talking.
        people.sorted {
            let by = $0.name.localizedStandardCompare($1.name)
            return by == .orderedSame ? $0.id < $1.id : by == .orderedAscending
        }
    }

    static func searches(_ people: [RoomRecordingNextShown.Person]) -> Bool { people.count > searchOver }

    static func matching(_ people: [RoomRecordingNextShown.Person], _ query: String) -> [RoomRecordingNextShown.Person] {
        let asked = query.trimmingCharacters(in: .whitespacesAndNewlines)
        // A field that went away with the seventh person filters nothing.
        guard searches(people), !asked.isEmpty else { return people }
        return people.filter { $0.name.localizedStandardContains(asked) }
    }
}
