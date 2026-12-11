//
//  DirectorRules.swift
//  Greenroom
//
//  The pure parts of the recording director (docs/specs/studio-recording.md,
//  R11 to R15): the shots, where each source is drawn in the 1920x1080
//  program, who the active speaker is and for how long, the cross-fade, and
//  which picture the meeting and the recorder take. Foundation and CoreGraphics
//  only; the tests compile this file as it is. The Nothing-share surface rule
//  (R11.2) lives with the surface model in App/Meeting/MeetingSurface.swift.
//

import CoreGraphics
import Foundation

enum Corner: String, Codable, Equatable, CaseIterable {
    case topLeft, topRight, bottomLeft, bottomRight
}

/// One arrangement of sources (R13.1).
enum Shot: Codable, Equatable {
    case activeSpeaker
    case onePerson(UInt32)
    case shareAndCamera(personID: UInt32?, corner: Corner, widthFraction: Double)
    case sideBySide(UInt32, UInt32)
    case everyone
    case myStage

    /// The panel's plain label.
    var label: String {
        switch self {
        case .activeSpeaker: return "Active speaker"
        case .onePerson: return "One person"
        case .shareAndCamera: return "Share + camera"
        case .sideBySide: return "Side by side"
        case .everyone: return "Everyone"
        case .myStage: return "My stage"
        }
    }

    /// The stable name written to the take's timeline (R15.1).
    var timelineName: String {
        switch self {
        case .activeSpeaker: return "activeSpeaker"
        case .onePerson: return "onePerson"
        case .shareAndCamera: return "shareAndCamera"
        case .sideBySide: return "sideBySide"
        case .everyone: return "everyone"
        case .myStage: return "myStage"
        }
    }

    /// The Zoom users the shot names, in order.
    var people: [UInt32] {
        switch self {
        case .onePerson(let a): return [a]
        case .shareAndCamera(let id, _, _): return id.map { [$0] } ?? []
        case .sideBySide(let a, let b): return [a, b]
        case .activeSpeaker, .everyone, .myStage: return []
        }
    }

    /// The number key, 1 to 6 (R14.3).
    var key: Int {
        switch self {
        case .activeSpeaker: return 1
        case .onePerson: return 2
        case .shareAndCamera: return 3
        case .sideBySide: return 4
        case .everyone: return 5
        case .myStage: return 6
        }
    }

    /// The shot a number key picks, given what the panel has chosen. Nil for a
    /// key outside 1 to 6, or a shot that needs a person nobody is chosen for.
    static func forKey(_ key: Int, choices: ShotChoices) -> Shot? {
        switch key {
        case 1: return .activeSpeaker
        case 2: return choices.person.map { .onePerson($0) }
        case 3: return .shareAndCamera(personID: choices.person, corner: choices.corner, widthFraction: choices.widthFraction)
        case 4:
            guard let a = choices.person, let b = choices.second else { return nil }
            return .sideBySide(a, b)
        case 5: return .everyone
        case 6: return .myStage
        default: return nil
        }
    }
}

/// What the panel has chosen for the shots that need a choice (R14.2).
struct ShotChoices: Equatable {
    var person: UInt32?
    var second: UInt32?
    var corner: Corner = DirectorRules.defaultCorner
    var widthFraction: Double = DirectorRules.defaultWidthFraction
}

enum ProgramSource: Equatable, Hashable {
    case person(UInt32)
    case share
    case ownerCamera
    case ownerScreen
    case stage
}

struct ProgramCell: Equatable {
    let source: ProgramSource
    let rect: CGRect
}

/// What there is to draw right now. `people` is every other person with a
/// camera on, most recent speaker first.
struct DirectorSources: Equatable {
    var people: [UInt32]
    var ownerCameraOn: Bool
    var ownerScreenOn: Bool
    var shareOn: Bool
    /// The dwelled active speaker (`SpeakerDwell`); `SpeakerDwell.owner` for the owner.
    var speaker: UInt32?

    init(people: [UInt32] = [], ownerCameraOn: Bool = false, ownerScreenOn: Bool = false,
         shareOn: Bool = false, speaker: UInt32? = nil) {
        self.people = people
        self.ownerCameraOn = ownerCameraOn
        self.ownerScreenOn = ownerScreenOn
        self.shareOn = shareOn
        self.speaker = speaker
    }
}

enum DirectorFeed: Equatable { case stage, program }

enum DirectorRules {
    static let programSize = CGSize(width: 1920, height: 1080)
    /// R13.3: a speaker stays on screen at least this long before a cut.
    static let speakerDwell: TimeInterval = 2.0
    /// R13.4
    static let fadeSeconds: TimeInterval = 0.3
    static let defaultCorner: Corner = .bottomRight
    static let defaultWidthFraction = 0.25
    static let margin: CGFloat = 32
    static let maxGridCells = 9

    private static var frame: CGRect { CGRect(origin: .zero, size: programSize) }

    /// R13.1: the grid size for `count` cameras: 1, 2, 4, 6 or 9.
    static func gridCells(for count: Int) -> Int {
        switch count {
        case ..<2: return 1
        case 2: return 2
        case 3, 4: return 4
        case 5, 6: return 6
        default: return 9
        }
    }

    /// Ordered cells to draw, back to front.
    static func layout(for shot: Shot, sources: DirectorSources) -> [ProgramCell] {
        switch shot {
        case .myStage:
            return [ProgramCell(source: .stage, rect: frame)]
        case .onePerson(let id):
            return [ProgramCell(source: .person(id), rect: frame)]
        case .activeSpeaker:
            return [ProgramCell(source: speakerSource(sources), rect: frame)]
        case .sideBySide(let a, let b):
            let w = programSize.width / 2
            return [
                ProgramCell(source: .person(a), rect: CGRect(x: 0, y: 0, width: w, height: programSize.height)),
                ProgramCell(source: .person(b), rect: CGRect(x: w, y: 0, width: w, height: programSize.height)),
            ]
        case .shareAndCamera(let id, let corner, let fraction):
            let back: ProgramSource = sources.shareOn ? .share : (sources.ownerScreenOn ? .ownerScreen : .share)
            var cells = [ProgramCell(source: back, rect: frame)]
            let camera: ProgramSource? = id.map { .person($0) } ?? (sources.ownerCameraOn ? .ownerCamera : nil)
            if let camera {
                let f = min(max(fraction, 0.1), 0.5)
                let w = programSize.width * f
                let h = w * 9 / 16
                let x = (corner == .topLeft || corner == .bottomLeft) ? margin : programSize.width - margin - w
                let y = (corner == .topLeft || corner == .topRight) ? margin : programSize.height - margin - h
                cells.append(ProgramCell(source: camera, rect: CGRect(x: x, y: y, width: w, height: h)))
            }
            return cells
        case .everyone:
            var list: [ProgramSource] = []
            if sources.ownerCameraOn { list.append(.ownerCamera) }
            list += sources.people.map { .person($0) }
            list = Array(list.prefix(maxGridCells))
            guard !list.isEmpty else { return [ProgramCell(source: .stage, rect: frame)] }
            let n = gridCells(for: list.count)
            let cols = n == 1 ? 1 : (n == 2 ? 2 : (n == 4 ? 2 : 3))
            let rows = n / cols
            let slotW = programSize.width / CGFloat(cols)
            let slotH = programSize.height / CGFloat(rows)
            var w = slotW
            var h = w * 9 / 16
            if h > slotH { h = slotH; w = h * 16 / 9 }
            return list.enumerated().map { i, source in
                let col = CGFloat(i % cols), row = CGFloat(i / cols)
                let rect = CGRect(x: col * slotW + (slotW - w) / 2, y: row * slotH + (slotH - h) / 2, width: w, height: h)
                return ProgramCell(source: source, rect: rect)
            }
        }
    }

    private static func speakerSource(_ s: DirectorSources) -> ProgramSource {
        if s.speaker == SpeakerDwell.owner { return .ownerCamera }
        if let id = s.speaker { return .person(id) }
        if let first = s.people.first { return .person(first) }
        return s.ownerCameraOn ? .ownerCamera : .stage
    }

    /// R13.2: a source with no picture shows a name card; the Stage always has one.
    static func needsCard(source: ProgramSource, hasPicture: Bool) -> Bool {
        source != .stage && !hasPicture
    }

    /// R14.4: the meeting gets the program only when asked.
    static func meetingSource(sendToMeeting: Bool) -> DirectorFeed {
        sendToMeeting ? .program : .stage
    }

    /// R12.2: the program always exists; with My stage it is the Stage frame passed through.
    static let recorderSource: DirectorFeed = .program

    /// P2's copy takes Zoom's I420 rows as tightly packed (the SDK header has no
    /// stride accessor). The buffer length is the check: Y of w*h plus two
    /// chroma planes of ceil(w/2)*ceil(h/2). 0 means the SDK reported none.
    static func i420IsTightlyPacked(width: Int, height: Int, bufferLength: Int) -> Bool {
        guard bufferLength > 0 else { return true }
        return bufferLength == width * height + 2 * ((width + 1) / 2) * ((height + 1) / 2)
    }

    /// R13.1: the people with a camera on, those who spoke most recently first
    /// (recent speakers who are not on camera are left out), the rest in their order.
    static func peopleOrder(onCamera: [UInt32], recentSpeakers: [UInt32]) -> [UInt32] {
        let on = Set(onCamera)
        var out: [UInt32] = []
        for id in recentSpeakers where on.contains(id) && !out.contains(id) { out.append(id) }
        for id in onCamera where !out.contains(id) { out.append(id) }
        return out
    }

    /// Whether the people feed (P2) must run: the shot draws a person or the
    /// share, the panel is open (previews), or the backup files are on.
    static func needsPeopleFeed(shot: Shot, panelOpen: Bool, backupOn: Bool) -> Bool {
        if panelOpen || backupOn { return true }
        return shot != .myStage
    }
}

/// R13.3: the shown speaker stays at least `speakerDwell` after being cut to;
/// after that the latest speaker takes over. The owner's voice counts.
struct SpeakerDwell: Equatable {
    /// Stands for the owner's own voice among Zoom user IDs.
    static let owner = UInt32.max

    private(set) var shown: UInt32?
    private var since: TimeInterval = 0

    init() {}

    @discardableResult
    mutating func feed(speaker: UInt32?, at time: TimeInterval) -> UInt32? {
        guard let speaker else { return shown }
        if shown == nil {
            shown = speaker
            since = time
        } else if speaker != shown, time - since >= DirectorRules.speakerDwell {
            shown = speaker
            since = time
        }
        return shown
    }
}

/// R13.4: the cross-fade's mix, 0 (old shot) to 1 (new shot).
enum ShotFade {
    static func mix(cutAt: TimeInterval, now: TimeInterval, fadesOn: Bool) -> Double {
        guard fadesOn else { return 1 }
        return min(1, max(0, (now - cutAt) / DirectorRules.fadeSeconds))
    }
}
