//
//  RoomPressWaits.swift
//  Greenroom Rooms
//
//  The other presses that wait for the meeting or the service: turn away, mute, stop video, remove, a role, mute
//  everyone. One owner, per person and kind: the press shows at once, the same press does nothing again, and it
//  ends when the room\u{2019}s own people say so, or after `patience` with why. "Let in" is `RoomLettingIn`; both hold
//  `RoomAsked`. Pure: time comes in. Tests `Tests/RoomPressWaitsTests.swift`.
//

import Foundation

enum RoomWaitKind: Equatable {
    case turnAway, mute, stopVideo, remove, moderator, operatorRole, takeBack, muteEveryone

    /// One press of a group waits at a time for one person: a second role press does nothing while one is going.
    enum Group: Int, Comparable {
        case door, sound, video, place, role, everyone
        static func < (a: Group, b: Group) -> Bool { a.rawValue < b.rawValue }
    }

    var group: Group {
        switch self {
        case .turnAway: return .door
        case .mute: return .sound
        case .stopVideo: return .video
        case .remove: return .place
        case .moderator, .operatorRole, .takeBack: return .role
        case .muteEveryone: return .everyone
        }
    }

    init?(_ entry: RoomPersonMenu) {
        switch entry {
        case .mute: self = .mute
        case .stopVideo: self = .stopVideo
        case .remove: self = .remove
        case .makeModerator: self = .moderator
        case .makeOperator: self = .operatorRole
        case .takeBack, .makeParticipant: self = .takeBack
        default: return nil
        }
    }

    var words: String {
        switch self {
        case .turnAway: return "Turning away\u{2026}"
        case .mute: return "Muting\u{2026}"
        case .stopVideo: return "Stopping video\u{2026}"
        case .remove: return "Removing\u{2026}"
        case .moderator: return "Making moderator\u{2026}"
        case .operatorRole: return "Making operator\u{2026}"
        case .takeBack: return "Taking back\u{2026}"
        case .muteEveryone: return "Muting everyone\u{2026}"
        }
    }

    /// What VoiceOver says is happening.
    func spoken(_ name: String) -> String {
        switch self {
        case .turnAway: return "Turning \(name) away"
        case .mute: return "Muting \(name)"
        case .stopVideo: return "Turning off \(name)\u{2019}s camera"
        case .remove: return "Removing \(name)"
        case .moderator: return "Making \(name) a moderator"
        case .operatorRole: return "Making \(name) an operator"
        case .takeBack: return "Taking back \(name)\u{2019}s role"
        case .muteEveryone: return "Muting everyone"
        }
    }

    func failed(_ name: String) -> String {
        switch self {
        case .turnAway: return "\(name) couldn\u{2019}t be turned away. Try again."
        case .mute: return "\(name) couldn\u{2019}t be muted. Try again."
        case .stopVideo: return "\(name)\u{2019}s camera couldn\u{2019}t be turned off. Try again."
        case .remove: return "\(name) couldn\u{2019}t be removed. Try again."
        case .moderator: return "\(name) couldn\u{2019}t be made a moderator. Try again."
        case .operatorRole: return "\(name) couldn\u{2019}t be made an operator. Try again."
        case .takeBack: return "\(name)\u{2019}s role couldn\u{2019}t be taken back. Try again."
        case .muteEveryone: return "Everyone couldn\u{2019}t be muted. Try again."
        }
    }
}

/// What a row or button shows while it waits. `spinner` only once it has waited long enough to be seen to.
struct RoomWaitSign: Equatable {
    var kind: RoomWaitKind
    var spoken: String
    var spinner: Bool
    var words: String { kind.words }
}

struct RoomPressWaits: Equatable {
    static let patience: TimeInterval = 10
    /// Answered within this, no spinner is ever drawn.
    static let spinnerAfter: TimeInterval = 0.3
    /// Mute everyone is nobody\u{2019}s row.
    static let everyone = ""

    struct Key: Hashable, Comparable {
        var who: String
        var group: RoomWaitKind.Group
        static func < (a: Key, b: Key) -> Bool { (a.who, a.group) < (b.who, b.group) }
    }

    struct Press: Equatable {
        var kind: RoomWaitKind
        var name: String
        /// Mute everyone: who was heard at the press.
        var heard: [String] = []
        /// Said by name once the room shows it done.
        var saysDone = false
    }

    private var held = RoomAsked<Key, Press>()

    func has(_ who: String, _ group: RoomWaitKind.Group) -> Bool { held.asked[Key(who: who, group: group)] != nil }

    @discardableResult
    mutating func begin(_ who: String, _ press: Press, now: Date) -> Bool {
        held.begin(Key(who: who, group: press.kind.group), press, now: now)
    }

    /// The meeting or the service said no. Returns what to say.
    mutating func refused(_ who: String, _ kind: RoomWaitKind, name: String, words: String? = nil) -> String {
        let words = words ?? kind.failed(name)
        held.refused(Key(who: who, group: kind.group), words: words)
        return words
    }

    /// The service\u{2019}s own answer: nothing more to wait for.
    mutating func answered(_ who: String, _ kind: RoomWaitKind) { held.forget(Key(who: who, group: kind.group)) }

    /// A look at the room: what the press asked for has happened (or they have gone), and what has waited too long.
    mutating func sync(_ m: RoomModel, now: Date) -> (done: [Press], late: [String]) {
        var people: [String: RoomPerson] = [:]
        for person in m.people where people[person.id] == nil { people[person.id] = person }
        let door = Set((m.knocks + m.waiting).map(\.id))
        var done: [Press] = []
        let waiting = held.asked
        held.drop { key, press in
            // A failure has nothing to compare but who it was: it goes with them.
            guard let press = press ?? waiting[key]?.value else {
                switch key.group {
                case .door: return !door.contains(key.who)
                case .sound: return people[key.who]?.micOn != true
                case .video: return people[key.who]?.cameraOn != true
                case .place, .role: return people[key.who] == nil
                case .everyone: return false
                }
            }
            let over: Bool
            switch press.kind {
            case .turnAway: over = !door.contains(key.who)
            case .muteEveryone: over = !press.heard.contains { people[$0]?.micOn == true }
            case .mute: over = people[key.who]?.micOn != true
            case .stopVideo: over = people[key.who]?.cameraOn != true
            case .remove: over = people[key.who] == nil
            case .moderator, .operatorRole:
                let role: RoomRole = press.kind == .moderator ? .moderator : .operatorRole
                let person = people[key.who]
                over = person == nil || person?.helperRole == role || person?.presence?.sent == role
            case .takeBack:
                let person = people[key.who]
                over = person == nil || (person?.presence?.picked != true && person?.presence?.role == nil)
            }
            if over && press.saysDone && people[key.who] != nil { done.append(press) }
            return over
        }
        let late = held.late(after: Self.patience, now: now) { key, press in
            guard press.kind == .muteEveryone else { return press.kind.failed(press.name) }
            let still = press.heard.filter { people[$0]?.micOn == true }
            guard still.count < press.heard.count else { return press.kind.failed(press.name) }
            return still.compactMap { people[$0]?.name }.map(RoomWaitKind.mute.failed).joined(separator: " ")
        }
        return (done, late.compactMap { held.failed[$0.key] })
    }

    /// Writes each wait on everyone it is about, as the page is made.
    func mark(_ m: inout RoomModel, now: Date) {
        func sign(_ kind: RoomWaitKind, _ name: String, _ since: Date) -> RoomWaitSign {
            RoomWaitSign(kind: kind, spoken: kind.spoken(name),
                         spinner: now.timeIntervalSince(since) >= Self.spinnerAfter)
        }
        let asked = held.asked.sorted { ($0.value.since, $0.key) < ($1.value.since, $1.key) }
        let all = asked.first { $0.key.group == .everyone }?.value
        m.mutingEveryone = all.map { sign(.muteEveryone, $0.value.name, $0.since) }
        for i in m.people.indices {
            let id = m.people[i].id
            var waits = asked.filter { $0.key.who == id }.map { sign($0.value.value.kind, $0.value.value.name, $0.value.since) }
            if let all, all.value.heard.contains(id), m.people[i].micOn, !has(id, .sound) {
                waits.append(sign(.mute, m.people[i].name, all.since))
            }
            m.people[i].waits = waits
            m.people[i].problem = held.failed.filter { $0.key.who == id }.sorted { $0.key < $1.key }.first?.value
        }
        func door(_ knocks: inout [RoomKnock]) {
            for i in knocks.indices {
                let key = Key(who: knocks[i].id, group: .door)
                knocks[i].turningAway = held.asked[key].map { sign(.turnAway, $0.value.name, $0.since) }
                if let why = held.failed[key] { knocks[i].problem = why }
            }
        }
        door(&m.knocks)
        door(&m.waiting)
    }
}
