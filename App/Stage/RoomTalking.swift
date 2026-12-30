//
//  RoomTalking.swift
//  Greenroom Rooms
//
//  Who is talking in a room, and the green edge that says so. Zoom's list of who is heard is not sure to come when
//  everyone falls silent, so a person's own sound decides where the app has it; the list only for those it has none of.
//  In a call you are judged from your own microphone's level, never the list. Direct guests (and you beside them) are judged from their sound already (`GuestTalking`).
//
//  Pure: Foundation only; the tests compile this file as it is.
//

import Foundation

struct RoomTalking {
    static let levelDB: Float = -50
    /// A voice goes on counting this long after its last loud block.
    static let soundHold: TimeInterval = 0.4
    /// Someone whose own sound came in this lately is judged by it, not by the list.
    static let soundFor: TimeInterval = 2
    /// A list this old, with the mixed sound there and quiet, says nothing any more.
    static let listStale: TimeInterval = 5
    /// With no sound to check it against, the last list stands this long.
    static let listAlone: TimeInterval = 60
    static let mixHold: TimeInterval = 1
    /// Your microphone's peak above this is talking.
    static let hostPeakDB = -35.0

    private var voices: [UInt32: (block: TimeInterval, loud: TimeInterval)] = [:]
    private var list: Set<UInt32> = []
    private var listAt = -Double.infinity
    private var judged: Set<UInt32> = []
    private var mixLoud = -Double.infinity
    private var mixHeard = -Double.infinity
    private var hostAt = -Double.infinity
    private var hostLoud = -Double.infinity
    private var hostMuted = false
    private(set) var lists = 0
    private(set) var emptyLists = 0

    static func isLoud(_ samples: [Float]) -> Bool {
        guard !samples.isEmpty else { return false }
        let sum = samples.reduce(Float(0)) { $0 + $1 * $1 }
        return 10 * log10(max(sum / Float(samples.count), 1e-18)) > levelDB
    }

    /// One block of one person's own sound.
    mutating func voice(_ id: UInt32, loud: Bool, at now: TimeInterval) {
        voices[id] = (now, loud ? now : voices[id]?.loud ?? -.infinity)
    }

    /// One block of everyone's sound together.
    mutating func mixed(loud: Bool, at now: TimeInterval) {
        mixHeard = now
        if loud { mixLoud = now }
    }

    /// Your own microphone now (peak dBFS; nil while nothing is read) and whether you are muted.
    mutating func host(dB: Double?, muted: Bool, at now: TimeInterval) {
        hostAt = now
        hostMuted = muted
        if let dB, dB > Self.hostPeakDB, !muted { hostLoud = now }
    }

    /// The meeting's list. True for an empty one worth a line in the log (the first few that follow a full one).
    mutating func listed(_ ids: [UInt32], at now: TimeInterval) -> Bool {
        let wasEmpty = list.isEmpty
        list = Set(ids)
        listAt = now
        lists += 1
        guard ids.isEmpty else { return false }
        emptyLists += 1
        return !wasEmpty && emptyLists <= 5 || emptyLists == 1
    }

    /// Who the app's own judging of the guests' sound says (it also says when nobody does).
    mutating func heardFromSound(_ ids: [UInt32]) { judged = Set(ids) }

    /// `muted`: those the meeting says are muted; they are not talking, whatever the list still says.
    func talking(at now: TimeInterval, muted: Set<UInt32> = []) -> Set<UInt32> {
        var out = judged
        var own: Set<UInt32> = []
        for (id, voice) in voices where now - voice.block < Self.soundFor {
            own.insert(id)
            if now - voice.loud < Self.soundHold { out.insert(id) }
        }
        let age = now - listAt
        let stands = now - mixHeard < Self.soundFor ? age <= Self.listStale || now - mixLoud < Self.mixHold : age <= Self.listAlone
        if stands { out.formUnion(list.subtracting(own)) }
        out.subtract(muted)
        if now - hostAt < Self.soundFor {
            out.remove(SpeakerDwell.owner)
            if !hostMuted, now - hostLoud < Self.soundHold { out.insert(SpeakerDwell.owner) }
        }
        return out
    }
}

/// The edge round whoever is talking: it comes and goes over a fifth of a second.
struct RoomEdges {
    static let fade: TimeInterval = 0.2
    private var level: [UInt32: Double] = [:]
    private var last: TimeInterval?

    /// `shot` with each talking person's tile edged. Never the screen, and never a picture of one person.
    mutating func apply(_ shot: ResolvedShot, talking: Set<UInt32>, now: TimeInterval) -> ResolvedShot {
        let by = last.map { max(0, now - $0) / Self.fade } ?? 0
        last = now
        for id in talking.union(level.keys) {
            let next = talking.contains(id) ? min(1, (level[id] ?? 0) + by) : max(0, (level[id] ?? 0) - by)
            level[id] = next > 0 || talking.contains(id) ? next : nil
        }
        func person(_ box: ResolvedBox) -> UInt32? {
            guard !box.role.isOverlay, box.sources.count == 1 else { return nil }
            switch box.sources[0] {
            case .person(let id): return id
            case .ownerCamera, .camera1: return SpeakerDwell.owner
            default: return nil
            }
        }
        guard shot.boxes.filter({ person($0) != nil }).count > 1 else { return shot }
        var out = shot
        for index in out.boxes.indices {
            if let id = person(out.boxes[index]) { out.boxes[index].edge = level[id] ?? 0 }
        }
        return out
    }
}
