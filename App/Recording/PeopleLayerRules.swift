//
//  PeopleLayerRules.swift
//  Greenroom
//
//  The pure parts of saving a meeting take as layers (docs/specs/studio-recording.md R148): where a picture sits in
//  its file, when a picture is written, what the take's events say, and who is stopped first when the Mac is behind.
//  Foundation and CoreGraphics only (with `LayerTimeline`'s words); the tests compile this file as it is.
//
//  Spec: studio-recording R148
//

import CoreGraphics
import Foundation

enum PeopleLayerRules {
    /// R148.1: at most this many people get a video file of their own; each keeps an encoder open to the end of the
    /// take. Measured on an M5 Pro with the recording, the camera layer and a share being written too: 12 people's
    /// 720p files all close; at 14 the encoder takes nothing more, the recording's own picture included, and none
    /// closes. 8 leaves room for a second camera and for what else uses the encoder (the call, another app).
    /// The others are still in the recording and keep their voice.
    static let maxFiles = 8

    /// A plain chip (M1, M2…) and an Intel Mac carry less than the one measured, so they start at half. There is no
    /// asking how many video encoders a Mac has; the chip's name is what says it.
    static func fileLimit(chip: String) -> Int {
        let bigger = chip.hasPrefix("Apple") && ["Pro", "Max", "Ultra"].contains { chip.hasSuffix($0) }
        return bigger ? maxFiles : maxFiles / 2
    }

    static let thisMacsFileLimit: Int = {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var bytes = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("machdep.cpu.brand_string", &bytes, &size, nil, 0)
        return fileLimit(chip: String(cString: bytes))
    }()

    /// Who gets a file when not everybody can: those on the picture first, then by id. Never taken back.
    static func fileOrder(_ new: [UInt32], onAir: Set<UInt32>) -> [UInt32] {
        new.sorted { a, b in onAir.contains(a) != onAir.contains(b) ? onAir.contains(a) : a < b }
    }
    /// R148.3: the last picture is written again when nothing has been written for this long.
    static let repeatSeconds = 1.0

    // MARK: Where the picture sits (R148.2)

    /// The picture fitted and centred in a file of `file` size, scaled up if small, on whole even pixels so the colour
    /// of the bars does not bleed into it. Top-left origin, as the events say it.
    static func pictureRect(source: CGSize, file: CGSize) -> CGRect {
        let fit = TakeLayerRules.fit(source: source, into: file)
        func even(_ v: CGFloat) -> CGFloat { (v / 2).rounded() * 2 }
        let w = min(file.width, max(2, even(fit.width))), h = min(file.height, max(2, even(fit.height)))
        return CGRect(x: even((file.width - w) / 2), y: even((file.height - h) / 2), width: w, height: h)
    }

    // MARK: When a picture is written (R148.3)

    enum Write: Equatable { case nothing, new, again }

    /// `isNew`: a picture that was not offered before. `sinceLast`: seconds of take since the last one was queued, nil
    /// before the first. A frame of 30 is let off the second, so the gap is never more than a second.
    static func write(isNew: Bool, sinceLast: Double?, frameRate: Int) -> Write {
        if isNew { return .new }
        guard let sinceLast else { return .nothing }
        return sinceLast >= repeatSeconds - 1 / Double(max(frameRate, 1)) - 0.001 ? .again : .nothing
    }
}

/// R148.4: what changed in who has a picture, as the events of the take's timeline. The owner's name and a name for
/// everyone a box can show (also people who never turn a camera on) are written in every meeting take: with no meeting
/// event and no track, a take reads as one from before R148.
struct MeetingPresenceNotes {
    struct Event: Equatable {
        var type: String
        var fields: [String: LayerValue]
    }

    private var on: [UInt32: CGRect] = [:]
    private var shareOn: CGRect?
    private var names: [UInt32: String] = [:]
    private var owner: String?

    /// The pictures there are now (each with its rectangle in its file), against what the last call said.
    mutating func events(people: [UInt32: CGRect], share: CGRect?, names now: [UInt32: String],
                         ownerName: String) -> [Event] {
        var out: [Event] = []
        if owner != ownerName {
            owner = ownerName
            out.append(Event(type: MeetingLayerEvents.ownerName, fields: ["name": .string(ownerName)]))
        }
        for (id, name) in now.sorted(by: { $0.key < $1.key }) where names[id] != name {
            names[id] = name
            out.append(Event(type: MeetingLayerEvents.personName,
                             fields: ["id": .number(Double(id)), "name": .string(name)]))
        }
        for id in Set(on.keys).union(people.keys).sorted() where on[id] != people[id] {
            var fields: [String: LayerValue] = ["id": .number(Double(id)), "on": .bool(people[id] != nil)]
            if let rect = people[id] { fields.merge(Self.rect(rect)) { a, _ in a } }
            out.append(Event(type: MeetingLayerEvents.person, fields: fields))
        }
        on = people
        if shareOn != share {
            shareOn = share
            var fields: [String: LayerValue] = ["on": .bool(share != nil)]
            if let share { fields.merge(Self.rect(share)) { a, _ in a } }
            out.append(Event(type: MeetingLayerEvents.share, fields: fields))
        }
        return out
    }

    private static func rect(_ r: CGRect) -> [String: LayerValue] {
        ["x": .number(Double(r.minX)), "y": .number(Double(r.minY)),
         "width": .number(Double(r.width)), "height": .number(Double(r.height))]
    }
}

/// R148.6: people go first when the Mac is behind, never the recording. Looked at once a window; two bad windows in a
/// row stop one person, so one hiccup stops nobody, and the next needs two again, until the recording is level. It also decides when a person's file
/// is opened: the first few together, the rest one per window while the recording is level, none after a stop.
struct PeopleShedding {
    static let windowSeconds = 2.0
    /// Frames the MP4 lost in one window that make it bad (of about 60).
    static let mp4DropsForBad = 3
    /// Pictures the people files lost in one window, all together, that make it bad.
    static let peopleDropsForBad = 6
    static let badWindowsToStop = 2
    /// Files opened together; each one after them waits for a level window.
    static let filesAtOnce = 4

    struct Candidate: Equatable {
        var id: UInt32
        var onAir: Bool
        /// Seconds into the take they were last on air; nil: never.
        var lastOnAir: Double?
        /// The order their files were made in.
        var order: Int
    }

    private var windowStart: Double?
    private var mp4AtStart = 0
    private var peopleAtStart = 0
    private var badWindows = 0
    private var openedAt: Double?
    private var mp4AtOpen = 0
    private var hasStopped = false

    /// Whether one more person's file may be opened now, `open` of them having one. True counts as opened.
    mutating func mayOpen(open: Int, limit: Int, at t: Double, mp4Dropped: Int) -> Bool {
        guard !hasStopped, open < limit else { return false }
        if open >= Self.filesAtOnce, let last = openedAt {
            guard t - last >= Self.windowSeconds else { return false }
            guard mp4Dropped - mp4AtOpen < Self.mp4DropsForBad else {   // not level: look again a window later
                openedAt = t; mp4AtOpen = mp4Dropped
                return false
            }
        }
        openedAt = t; mp4AtOpen = mp4Dropped
        return true
    }

    /// `mp4Dropped` and `peopleDropped` are totals since the take began. Returns who to stop now, if anyone.
    mutating func step(at t: Double, mp4Dropped: Int, peopleDropped: Int, candidates: [Candidate]) -> UInt32? {
        guard let start = windowStart else {
            windowStart = t; mp4AtStart = mp4Dropped; peopleAtStart = peopleDropped
            return nil
        }
        guard t - start >= Self.windowSeconds else { return nil }
        let bad = mp4Dropped - mp4AtStart >= Self.mp4DropsForBad || peopleDropped - peopleAtStart >= Self.peopleDropsForBad
        windowStart = t; mp4AtStart = mp4Dropped; peopleAtStart = peopleDropped
        badWindows = bad ? badWindows + 1 : 0
        guard badWindows >= Self.badWindowsToStop else { return nil }
        badWindows = 0
        let stopped = Self.next(candidates)
        if stopped != nil { hasStopped = true }
        return stopped
    }

    /// Never on air first (the latest to come first: the least is lost), then the longest off air, those on air last.
    static func next(_ candidates: [Candidate]) -> UInt32? {
        candidates.min { a, b in
            if a.onAir != b.onAir { return !a.onAir }
            switch (a.lastOnAir, b.lastOnAir) {
            case (nil, nil): return a.order > b.order
            case (nil, _): return true
            case (_, nil): return false
            case let (x?, y?): return x != y ? x < y : a.order > b.order
            }
        }?.id
    }
}
