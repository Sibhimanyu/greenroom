//
//  RoomTrouble.swift
//  Greenroom Rooms
//
//  The lines about something wrong that nothing else says, what puts each away, and each line's symbol. Pure;
//  tests `Tests/RoomJoiningTests.swift` and `Tests/RoomNoticeTests.swift`.
//

import Foundation

// MARK: Trouble that would be silent

/// The one line about something wrong that nothing else says. A line that was put away stays away until what it
/// says stops being true and comes back.
struct RoomTrouble {
    struct Facts: Equatable {
        var recording = false
        var online = true
        var reconnecting = false
        /// Someone is in the room from somewhere else.
        var hasGuests = false
        /// The room lets participants in at all.
        var takesParticipants = true
        var micBlocked = false
        /// The microphone is on and sends nothing.
        var micSilent = false
        var muted = false
        /// Another microphone to offer while this one is silent.
        var otherMic: String?
        /// The chosen camera's name, once it has gone.
        var cameraGone: String?
        /// The chosen phone’s name while it has not connected.
        var cameraWaiting: String?
        /// The camera filmed in its place.
        var cameraInstead: String?
        /// The room is up and not closing: only then is anyone missed.
        var up = false
        /// A call is carrying guests. When it goes, they went with it.
        var inCall = false
        /// Who is here from somewhere else, by name.
        var guests: [String] = []
        /// On their way from the one link to the call: not gone.
        var moving: [String] = []
        var now: TimeInterval = 0
        /// Said while a guest's sound or picture has stopped arriving; nil when it all arrives.
        var guestStopped: String?
        /// The presenter whose computer sound was muted for having the call in it.
        var echoedPresenter: String?
        var presenter: [RoomProblem] = []
    }

    /// How long someone who went is spoken of: news, which goes by itself.
    static let goneFor: TimeInterval = 3
    /// Someone going is said while this many people or fewer were in the room, you among them: in a full one it is noise.
    static let saysLeftUpTo = 5
    /// How long someone whose going is known must be listed again before a later going is news. The call lists
    /// someone removed for a beat or more, and may list them again.
    static let settles: TimeInterval = 60
    private var there: Set<String> = []
    private var lost: [String: TimeInterval] = [:]
    /// Removed by you, or their line put away: not spoken of. `since` and `left`: when that was first seen, and when
    /// they were first seen gone.
    private var known: [String: (since: TimeInterval?, left: TimeInterval?)] = [:]

    private var inCall = false

    /// Removed: not someone to speak of.
    mutating func removed(_ name: String) { lost[name] = nil; known[name] = (nil, nil) }
    /// Let in again: what they do from now on is news.
    mutating func letIn(_ name: String) { known[name] = nil }

    private var away: Set<RoomProblem.Kind> = []
    /// The lines still true that were put away.
    private(set) var putAway: [RoomProblem] = []

    mutating func bringBack(_ kind: RoomProblem.Kind) { away.remove(kind) }

    mutating func dismiss(_ kind: RoomProblem.Kind) {
        guard kind == .guestLost else { away.insert(kind); return }
        for (name, gone) in lost { known[name] = (gone, gone) }
        lost = [:]
    }

    static let micBlockedButton = "Open Microphone settings"

    /// The first of them that was not put away, in the order the room says lines.
    mutating func problem(_ f: Facts) -> RoomProblem? { RoomLines(trouble: problems(f)).first }

    mutating func problems(_ f: Facts) -> [RoomProblem] {
        // The call ended: everyone in it went for that reason, and nobody is spoken of.
        if inCall && !f.inCall { there = []; lost = [:] }
        inCall = f.inCall
        // With the network or the call down nobody can be seen: nobody is called gone for that.
        if f.up && f.online && !f.reconnecting {
            let now = Set(f.guests)
            let listed = now.union(f.moving)
            for (name, mark) in known {
                let since = mark.since ?? f.now
                let left = mark.left ?? (listed.contains(name) ? nil : f.now)
                // Listed again long after they went, or never gone at all (the call refused): forgotten.
                known[name] = listed.contains(name) && f.now - (left ?? since) >= Self.settles ? nil : (since, left)
            }
            if there.count + 1 <= Self.saysLeftUpTo {
                for name in there.subtracting(now) where known[name] == nil { lost[name] = f.now }
            }
            for name in listed { lost[name] = nil }
            there = now
        }
        lost = lost.filter { f.now - $0.value < Self.goneFor }
        var all: [RoomProblem] = []
        if f.micBlocked {
            all.append(RoomProblem(kind: .micBlocked, text: "Greenroom can\u{2019}t hear you.",
                                   button: Self.micBlockedButton, away: "Greenroom can\u{2019}t hear you."))
        }
        if let camera = f.cameraGone {
            let then = f.cameraInstead.map { "Using \($0) for now." } ?? "Plug it back in, or pick another camera."
            all.append(RoomProblem(kind: .cameraGone, text: "\(camera) is unplugged. \(then)", button: "OK",
                                   away: "The camera is unplugged. Plug it back in, or pick another camera."))
        } else if let phone = f.cameraWaiting {
            let then = f.cameraInstead.map { " Using \($0) for now." } ?? ""
            all.append(RoomProblem(kind: .cameraGone, text: "Waiting for \(phone).\(then)", button: "OK",
                                   away: "Waiting for the camera."))
        }
        if !f.online {
            var words = "No internet."
            if f.recording { words += " You\u{2019}re still recording." }
            if f.takesParticipants || !f.guests.isEmpty {
                words += f.hasGuests ? " Participants can\u{2019}t hear you."
                    : (f.recording ? "" : " Participants can\u{2019}t join until you\u{2019}re back.")
            }
            all.append(RoomProblem(kind: .offline, text: words, button: "OK"))
        } else if f.reconnecting {
            let words = "Participants lost the connection. Bringing them back."
            all.append(RoomProblem(kind: .remoteLost, text: words, button: "OK", away: words))
        }
        if f.micSilent && !f.muted && !f.micBlocked {
            var line = RoomProblem(kind: .micSilent, text: "Your microphone is silent",
                                   button: f.otherMic.map { "Use \($0)" } ?? "It\u{2019}s fine")
            if f.otherMic != nil { line.second = "It\u{2019}s fine" }
            line.away = line.text
            all.append(line)
        }
        // Why they went is not known, so it is not said. Several at once are one line.
        if !lost.isEmpty {
            let who = lost.count == 1 ? lost.keys.first ?? "" : "\(lost.count) people"
            all.append(RoomProblem(kind: .guestLost, text: "\(who) left", button: "OK"))
        }
        if let words = f.guestStopped { all.append(RoomProblem(kind: .guestStopped, text: words, button: "")) }
        if let name = f.echoedPresenter {
            all.append(RoomProblem(kind: .presenterEcho, text: PresenterSoundRules.echoWords(name), button: "Unmute", second: "OK"))
        }
        all += f.presenter; away.formIntersection(all.map(\.kind))
        putAway = all.filter { away.contains($0.kind) }
        return all.filter { !away.contains($0.kind) }
    }
}

extension RoomProblem.Kind {
    /// The line\u{2019}s symbol says what happened: only a connection is drawn as a network fault.
    var symbol: String {
        switch self {
        case .offline, .remoteLost, .guestStopped, .presenterLost, .presenterService: return "wifi.slash"
        case .guestLost: return "person.badge.minus"
        case .recordFailed: return "record.circle"
        case .diskNearlyFull: return "internaldrive"
        case .batteryLow: return "battery.25percent"
        case .micBlocked, .micSilent, .stillHeard, .notHeard: return "mic.slash"
        case .presenterEcho: return "speaker.slash"
        case .cameraGone, .stillSeen: return "video.slash"
        case .phoneDropped: return "video"
        case .mirrored, .shareRefused: return "tv"
        }
    }
}
