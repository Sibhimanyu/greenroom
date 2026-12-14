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
    /// A shot made of boxes that name roles, never people (R33). Carries the whole design, so the program draws
    /// what was last saved and a new save is a cut.
    case design(ShotDesign)

    /// The panel's plain label.
    var label: String {
        switch self {
        case .activeSpeaker: return "Active speaker"
        case .onePerson: return "One person"
        case .shareAndCamera: return "Share + camera"
        case .sideBySide: return "Side by side"
        case .everyone: return "Everyone"
        case .myStage: return "Me"
        case .design(let d): return d.name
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
        case .design: return "design"
        }
    }

    /// R33: a shot that moves with who speaks (Active speaker, or a design with a speaker box).
    var followsSpeaker: Bool {
        switch self {
        case .activeSpeaker: return true
        case .design(let d): return d.boxes.contains { $0.role == .activeSpeaker || $0.role == .secondSpeaker }
        default: return false
        }
    }

    /// The Zoom users the shot names, in order.
    var people: [UInt32] {
        switch self {
        case .onePerson(let a): return [a]
        case .shareAndCamera(let id, _, _): return id.map { [$0] } ?? []
        case .sideBySide(let a, let b): return [a, b]
        case .activeSpeaker, .everyone, .myStage, .design: return []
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
        case .design: return 0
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
    /// R61.1: one camera of the owner, alone (Record mode's Camera 1 and Camera 2 pieces), not the two-camera picture.
    case camera1, camera2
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
    /// R33: who spoke most recently, newest first (ids as Zoom gave them, the owner as `SpeakerDwell.owner`).
    var recent: [UInt32]
    /// R33: whose share it is (`SpeakerDwell.owner` for the owner's own); nil when nobody shares or it is not known.
    var sharer: UInt32?
    /// R33: the chat and reactions overlays are on (the Chat and Reactions boxes show only then).
    var chatOn: Bool
    var reactionsOn: Bool
    /// R34: Camera 2 has a fresh frame right now.
    var camera2On: Bool

    init(people: [UInt32] = [], ownerCameraOn: Bool = false, ownerScreenOn: Bool = false,
         shareOn: Bool = false, speaker: UInt32? = nil, recent: [UInt32] = [], sharer: UInt32? = nil,
         chatOn: Bool = false, reactionsOn: Bool = false, camera2On: Bool = false) {
        self.camera2On = camera2On
        self.recent = recent
        self.sharer = sharer
        self.chatOn = chatOn
        self.reactionsOn = reactionsOn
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
    /// R71: the corner camera keeps the standard margin (`ShotStandard.margin` of the width; the same pixels vertically).
    static let margin: CGFloat = CGFloat(ShotStandard.margin) * programSize.width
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

    /// Share + camera: the camera's rectangle in program space (top-left origin), a margin in from its corner
    /// on both sides, so it sits fully inside the frame and clear of the preview tiles' rounded corners (R32.3).
    static func cornerCameraRect(corner: Corner, widthFraction: Double) -> CGRect {
        let f = min(max(widthFraction, 0.1), 0.5)
        let w = programSize.width * f
        let h = w * 9 / 16
        let x = (corner == .topLeft || corner == .bottomLeft) ? margin : programSize.width - margin - w
        let y = (corner == .topLeft || corner == .topRight) ? margin : programSize.height - margin - h
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// Ordered cells to draw, back to front.
    static func layout(for shot: Shot, sources: DirectorSources) -> [ProgramCell] {
        switch shot {
        case .myStage:
            return [ProgramCell(source: .stage, rect: frame)]
        case .onePerson(let id):
            return [ProgramCell(source: personSource(id), rect: frame)]
        case .activeSpeaker:
            return [ProgramCell(source: speakerSource(sources), rect: frame)]
        case .sideBySide(let a, let b):
            let w = programSize.width / 2
            return [
                ProgramCell(source: personSource(a), rect: CGRect(x: 0, y: 0, width: w, height: programSize.height)),
                ProgramCell(source: personSource(b), rect: CGRect(x: w, y: 0, width: w, height: programSize.height)),
            ]
        case .shareAndCamera(let id, let corner, let fraction):
            // R60.8: nobody sharing: the Me picture, never an empty scene.
            let back: ProgramSource = sources.shareOn ? .share : .ownerScreen
            let camera: ProgramSource? = id.map { personSource($0) } ?? (sources.ownerCameraOn ? .ownerCamera : nil)
            switch ShareCameraScene.decide(sharing: sources.shareOn || sources.ownerScreenOn, camera: camera != nil) {
            case .me: return [ProgramCell(source: .stage, rect: frame)]
            case .screenOnly: return [ProgramCell(source: back, rect: frame)]
            case .screenWithCorner:
                return [ProgramCell(source: back, rect: frame),
                        ProgramCell(source: camera!, rect: cornerCameraRect(corner: corner, widthFraction: fraction))]
            }
        case .everyone:
            var list: [ProgramSource] = []
            if sources.ownerCameraOn { list.append(.ownerCamera) }
            list += sources.people.map { .person($0) }
            list = Array(list.prefix(maxGridCells))
            guard !list.isEmpty else { return [ProgramCell(source: .stage, rect: frame)] }
            return gridCells(of: list, in: frame)
        case .design(let design):
            return ShotDesignRules.cells(of: ShotDesignRules.resolve(design, sources))
        }
    }

    /// R13.1: `list` (at most nine pictures) as the 1, 2, 4, 6 or 9 cell grid inside `area`, each 16:9 and centred
    /// in its slot. Used by Everyone and by a shot design's Everyone box (R33).
    static func gridCells(of list: [ProgramSource], in area: CGRect) -> [ProgramCell] {
        let n = gridCells(for: list.count)
        let cols = n == 1 ? 1 : (n == 2 ? 2 : (n == 4 ? 2 : 3))
        let rows = n / cols
        let slotW = area.width / CGFloat(cols)
        let slotH = area.height / CGFloat(rows)
        var w = slotW
        var h = w * 9 / 16
        if h > slotH { h = slotH; w = h * 16 / 9 }
        return list.enumerated().map { i, source in
            let col = CGFloat(i % cols), row = CGFloat(i / cols)
            let rect = CGRect(x: area.minX + col * slotW + (slotW - w) / 2, y: area.minY + row * slotH + (slotH - h) / 2, width: w, height: h)
            return ProgramCell(source: source, rect: rect)
        }
    }

    /// R20.2: a shot may name the owner (`SpeakerDwell.owner`); the owner's camera is not a Zoom feed.
    static func personSource(_ id: UInt32) -> ProgramSource {
        id == SpeakerDwell.owner ? .ownerCamera : .person(id)
    }

    /// R30 (lower list): a speaker with their camera off is skipped for someone whose camera is on, if anyone's is
    /// (the most recent speaker with a camera first, else the owner's). Only when nobody has a camera on does the
    /// speaker's own name card show.
    private static func speakerSource(_ s: DirectorSources) -> ProgramSource {
        if let id = s.speaker {
            let hasPicture = id == SpeakerDwell.owner ? s.ownerCameraOn : s.people.contains(id)
            if !hasPicture {
                if let first = s.people.first { return .person(first) }
                if s.ownerCameraOn { return .ownerCamera }
            }
            return id == SpeakerDwell.owner ? .ownerCamera : .person(id)
        }
        if let first = s.people.first { return .person(first) }
        return s.ownerCameraOn ? .ownerCamera : .stage
    }

    /// R13.2: a source with no picture shows a name card; the Stage always has one.
    static func needsCard(source: ProgramSource, hasPicture: Bool) -> Bool {
        source != .stage && !hasPicture
    }

    // R29.4: there is no meeting source here any more (it was R14.4's "Send to the meeting too").
    // The program only ever feeds the recorder; Zoom gets the plain camera and a separate share.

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

    // MARK: The layer timeline's shot events (R12.2, R15.1)

    /// Why a `shot` event on the take's layer timeline might be written.
    enum ShotEventCause { case shotChanged, speakerChanged, takeStart }

    /// R12.2: with the default shot, My stage, the timeline is exactly as before the program existed, so
    /// nothing is noted there but a change of shot. Otherwise: a change of shot always; the shown speaker
    /// changing only while the shot is Active speaker (the only shot it moves); a take's start only when the
    /// shot is not My stage (the take then begins on a shot that is worth knowing).
    static func notesShotEvent(_ cause: ShotEventCause, shot: Shot) -> Bool {
        switch cause {
        case .shotChanged: return true
        case .speakerChanged: return shot.followsSpeaker
        case .takeStart: return shot != .myStage
        }
    }

    // MARK: Layers beside the program (R12.2, R15)

    enum LayerRelay: Equatable { case now, afterProgramFrame }

    /// A Stage layer frame goes on to the recorder at once when its tick's picture went on untouched (My
    /// stage: same queue, same order as before). When the picture was drawn on the program's own queue,
    /// the layer waits behind it, so it never reaches the writer before its own MP4 frame.
    static func layerRelay(tickWasDrawn: Bool) -> LayerRelay { tickWasDrawn ? .afterProgramFrame : .now }

    // MARK: Drops in the end-of-take line (R12.3)

    /// The reasons the end-of-take line gives, in plain words, for the counts that are not zero.
    static func dropReasons(busy: Int, programBusy: Int, notReady: Int) -> [String] {
        var why: [String] = []
        if busy > 0 { why.append("\(busy) because the picture arrived faster than it could be handed over") }
        if programBusy > 0 { why.append("\(programBusy) because the program picture was still being drawn") }
        if notReady > 0 { why.append("\(notReady) because the encoder was not ready") }
        return why
    }
}

/// The program's render queue as a rule: one frame is drawn at a time; the newest waits; a newer one
/// than the waiting one replaces it, and the replaced frame is lost (`merged`), never drawn.
struct RenderBacklog: Equatable {
    enum Arrival: Equatable { case render, waitsForNext, replacesWaiting }

    private(set) var isBusy = false
    private var waiting = false
    /// Frames that were never drawn because a newer one took their place.
    private(set) var merged = 0

    mutating func arrive() -> Arrival {
        if !isBusy { isBusy = true; return .render }
        if waiting { merged += 1; return .replacesWaiting }
        waiting = true
        return .waitsForNext
    }

    /// One draw ended. True when a waiting frame needs another pass.
    mutating func finished() -> Bool {
        if waiting { waiting = false; return true }
        isBusy = false
        return false
    }
}

/// Listeners of one shared feed, by token: the feed starts on the first and stops on the last, so two
/// users (the director, the debug probe) never clear each other's callbacks.
struct ListenerBook<Listener> {
    private var entries: [Int: Listener] = [:]
    private var next = 1

    var isEmpty: Bool { entries.isEmpty }
    var values: [Listener] { Array(entries.values) }
    func contains(_ token: Int) -> Bool { entries[token] != nil }

    mutating func add(_ listener: Listener) -> (token: Int, isFirst: Bool) {
        let first = entries.isEmpty
        let token = next
        next += 1
        entries[token] = listener
        return (token, first)
    }

    /// True only when this removal emptied the book (the feed then stops).
    @discardableResult
    mutating func remove(_ token: Int) -> Bool {
        guard entries.removeValue(forKey: token) != nil else { return false }
        return entries.isEmpty
    }

    mutating func removeAll() { entries = [:] }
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
    /// R35.4: `duration` is 0.3 s for the speaker's automatic changes and 0.5 s for the Fade button.
    static func mix(cutAt: TimeInterval, now: TimeInterval, fadesOn: Bool, duration: TimeInterval = DirectorRules.fadeSeconds) -> Double {
        guard fadesOn, duration > 0 else { return 1 }
        return min(1, max(0, (now - cutAt) / duration))
    }
}
