//
//  RoomRecordingNext.swift
//  Greenroom Rooms
//
//  Next (plans/rooms/briefs/day-28-recording-next.md): while recording, a press on a layout gets it ready, and it
//  is taken by a second press or "Switch to this". Pure: the state, its rules and what the panel is given. Never
//  saved with the room.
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
    /// Talking first, then by name.
    var people: [Person] = []
}

struct RoomRecordingNext: Equatable {
    /// What is recorded now, or was.
    enum On: Equatable {
        case myView
        case layout(RoomRecordingMode)
    }

    private(set) var ready: RoomRecordingMode?
    /// The name it was got ready under: whoever left is no longer listed to be asked.
    private(set) var readyTitle = ""
    private(set) var back: On?
    /// The one before can be shown now.
    private(set) var canGoBack = false
    /// Since when what is in Next can not be shown; nil: it can.
    private var lostAt: TimeInterval?
    /// What is in Next dropped a moment ago.
    var waiting: Bool { lostAt != nil }
    var blocked: String? { waiting ? ready.map { Self.why($0, title: readyTitle) + ". Waiting a moment." } : nil }
    private(set) var gone: String?
    /// What was on when last looked at, while recording: a change from it is a switch.
    private var seen: On?

    /// A press on a layout or a person. Returns what to record from now; nil: the recording is not touched.
    mutating func press(_ mode: RoomRecordingMode, title: String, on: On, recording: Bool) -> On? {
        gone = nil
        guard recording else { ready = nil; lostAt = nil; return .layout(mode) }
        if on == .layout(mode) { ready = nil; lostAt = nil; return nil }
        if ready == mode { return take(on: on) }
        lostAt = nil
        ready = mode
        readyTitle = title
        return nil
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
    static let wait: TimeInterval = 2

    /// The room as it is now. `can`: whether a layout can still be shown.
    mutating func update(recording: Bool, on: On, now: TimeInterval, can: (RoomRecordingMode) -> Bool) {
        guard recording else { self = RoomRecordingNext(); return }
        // A helper, a key or Auto\u{2019}s own choice changed it: Next stays.
        if let seen, seen != on { back = seen }
        seen = on
        if back == on { back = nil }
        if case .layout(let mode)? = back { canGoBack = can(mode) } else { canGoBack = back != nil }
        guard let mode = ready else { lostAt = nil; return }
        if on == .layout(mode) {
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

    // MARK: Words

    static let startsOn = "Recording starts on"
    static let nextTitle = "Next"
    static let switchTo = "Switch to this"
    static let goBack = "Go back to the last one"
    static let onePerson = "One person"
    static let onRecording = "On the recording"
    static let find = "Find by name"
    static let noMatch = "No one by that name"
    static let talking = "Talking"
    static let cameraOff = "Camera off"
    /// A search field only with more people than this.
    static let searchOver = 6

    static func goneLine(_ mode: RoomRecordingMode, title: String) -> String {
        why(mode, title: title) + ", so nothing is next"
    }

    private static func why(_ mode: RoomRecordingMode, title: String) -> String {
        switch mode {
        case .person: return "\(title) left"
        case .screenOnly, .screenAndSpeaker: return "The screen share ended"
        case .own: return "That layout was deleted"
        case .audience: return "There is no audience screen now"
        default: return "Too few people for \(title) now"
        }
    }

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

    // MARK: One person

    static func ordered(_ people: [RoomRecordingNextShown.Person]) -> [RoomRecordingNextShown.Person] {
        people.sorted {
            if $0.talking != $1.talking { return $0.talking }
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
