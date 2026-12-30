//
//  TakeComposeRules.swift
//  Greenroom
//
//  The pure parts of "one drawer" (docs/specs/studio-recording.md R64.3): Edit mode and every export from it compose a take from
//  its layers with the program's own drawing, following the take's layout timeline. This file decides which takes can be
//  composed and which layers they need (a meeting take also needs the file of everyone it put on air, R148.8), holds the per-take ARRANGEMENT (the edit: Camera 1 and Camera 2 moved or resized, the
//  camera look changed), says what the layout is at a time with it laid over, and what watching shows. Foundation and CoreGraphics
//  only; the tests compile this file as it is. The drawing is `TakeComposer.swift`.
//
//  The model: where a camera sits is ONE thing, keyframed moves in the arrangement's timed edits (a move applies from its time
//  until the next move of that camera; a move of the whole take is one key at 0; `CameraChanges`), laid over the recorded layout
//  by `TakeEditRules.resolve`. The look replaces the recorded camera look for the whole take. Nothing from the recording is
//  changed.
//

import CoreGraphics
import Foundation

// MARK: The pieces a person can move

/// A layer of the picture a person can place: the screen and each camera (docs/specs/editor-layers.md "Layers are free").
/// The raw words are saved in `<take>.edit.json`; `camera1` and `camera2` are the older ones.
enum ComposePiece: String, Codable, CaseIterable, Equatable {
    case camera1, camera2, screen

    static let cameras: [ComposePiece] = [.camera1, .camera2]
    var isCamera: Bool { self != .screen }
    var title: String {
        switch self {
        case .camera1: return "Camera 1"
        case .camera2: return "Camera 2"
        case .screen: return "Screen"
        }
    }
    var kind: TakeLayerKind {
        switch self {
        case .camera1: return .camera1
        case .camera2: return .camera2
        case .screen: return .screen
        }
    }
}

// MARK: The arrangement (the per-take override)

struct TakeArrangement: Codable, Equatable {
    static let currentVersion = 1
    var version = TakeArrangement.currentVersion
    /// The camera look: "Normal", "Blur" or "Image" (`CameraBackground` raw words); nil: as recorded. Applies to Camera 1, the
    /// only camera that has a look (a camera without a recorded person mask cannot have one).
    var look: String?
    var lookImage: String?
    /// The timed edits (recording time): the cameras moved (keyframes: ONE model for where a camera is, a whole-take move is a
    /// key at 0), the camera hidden for a stretch, parts of the screen blurred or zoomed. `TakeEditRules.resolve` lays them
    /// over the recorded layout.
    var edits = LayerEditSet()

    init() {}

    var isEmpty: Bool { look == nil && edits.isEmpty }

    private enum Key: String, CodingKey { case version, boxes, look, lookImage, edits }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        version = try c.decode(Int.self, forKey: .version)
        look = try c.decodeIfPresent(String.self, forKey: .look)
        lookImage = try c.decodeIfPresent(String.self, forKey: .lookImage)
        var decoded = try c.decodeIfPresent(LayerEditSet.self, forKey: .edits) ?? LayerEditSet()
        // An arrangement written before camera moves were keyframes kept whole-take boxes (program space). Each box becomes a
        // key at 0 that lasts to the end, ahead of the timed edits, so it behaves as it did (later moves win over it).
        if let boxes = try c.decodeIfPresent([String: LayerRect].self, forKey: .boxes), !boxes.isEmpty {
            let old = ComposePiece.cameras.compactMap { piece in boxes[piece.rawValue].map { (piece, $0) } }
            decoded.edits.insert(contentsOf: old.map { piece, box in
                LayerEdit.placement(Self.norm(TakeComposeRules.clamped(box)), start: 0, end: LayerEdit.untilTheEnd, piece: .piece(piece))
            }, at: 0)
        }
        edits = decoded
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(version, forKey: .version)
        try c.encodeIfPresent(look, forKey: .look)
        try c.encodeIfPresent(lookImage, forKey: .lookImage)
        if !edits.isEmpty { try c.encode(edits, forKey: .edits) }
    }

    private static func norm(_ r: LayerRect) -> NormRect {
        let size = TakeComposeRules.programSize
        return NormRect(x: r.x / size.width, y: r.y / size.height, width: r.width / size.width, height: r.height / size.height)
    }

    /// Where the camera sits for the WHOLE take (a key at 0 that lasts to the end), program space; nil: no such move.
    func rect(for piece: ComposePiece) -> LayerRect? {
        guard let edit = edits.edits.last(where: { CameraChanges.isChange($0) && $0.target == .piece(piece) && $0.start <= 0 }),
              let r = edit.keyframes.sorted(by: { $0.t < $1.t }).last?.rect else { return nil }
        return TakeComposeRules.programRect(x: r.x, y: r.y, w: r.width, h: r.height)
    }

    /// Puts a camera at `rect` for the whole take (every other move of that camera goes), or nil: the camera as recorded
    /// again (all of its moves go).
    mutating func set(_ rect: LayerRect?, for piece: ComposePiece) {
        if let rect {
            edits = CameraChanges.placingWholeTake(Self.norm(TakeComposeRules.clamped(rect)), piece: .piece(piece), in: edits,
                                                   takeEnd: LayerEdit.untilTheEnd).set
        } else {
            edits.edits.removeAll { CameraChanges.isChange($0) && $0.target == .piece(piece) }
        }
    }
}

/// Saved beside the take: `<take>.arrange.json`. An empty arrangement is no file.
enum TakeArrangementStore {
    static func url(for take: URL) -> URL { TakeFiles.url(.arrangement, for: take) }
    static func exists(for take: URL) -> Bool { FileManager.default.fileExists(atPath: url(for: take).path) }

    /// Nil for a file that is not an arrangement or comes from another version.
    static func decode(_ data: Data) -> TakeArrangement? {
        guard let a = try? JSONDecoder().decode(TakeArrangement.self, from: data), a.version == TakeArrangement.currentVersion else { return nil }
        return a
    }

    static func load(for take: URL) -> TakeArrangement {
        (try? Data(contentsOf: url(for: take))).flatMap(decode) ?? TakeArrangement()
    }

    @discardableResult
    static func save(_ arrangement: TakeArrangement, for take: URL) -> Bool {
        let target = url(for: take)
        if arrangement.isEmpty {
            try? FileManager.default.removeItem(at: target)
            return true
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(arrangement) else { return false }
        return (try? data.write(to: target, options: .atomic)) != nil
    }
}

// MARK: What can be composed

struct TakeComposePlan: Equatable {
    /// The layers the take's layouts draw from, screen first.
    var needs: [TakeLayerKind]
    /// The layer entries for `needs`, in the same order.
    var entries: [TakeLayerEntry]
    /// The cameras the layouts draw, in order.
    var movable: [ComposePiece]
    /// Cameras whose layer carries a person mask that means something (a Cutout shape, or for Camera 1 a Blur or Image look).
    var maskedCameras: Set<ComposePiece>
    /// Cameras whose layer carries a person mask at all (a person can then choose Cutout for them in the editor).
    var maskAvailable: Set<ComposePiece> = []
    /// R148: a take with meeting layers. `people` is EVERY person whose file can be drawn, on air or not, so a box can be
    /// given someone else; only the ones a frame draws are decoded.
    var meeting = false
    var people: [TakeMeetingTrack] = []
    var share: TakeMeetingTrack?
    /// R148.11: a meeting take whose scenes never had your camera still has its file, so a box can be given you. It is
    /// decoded only where a box asks for it.
    var spare: [TakeLayerEntry] = []
    /// "You" can be shown in a box.
    var hasYou: Bool { needs.contains(.camera1) || !spare.isEmpty }

    /// The pieces a person can pick in the editor: the screen and the cameras decoded, less a second camera that is only
    /// inside the one camera picture ("My camera" with two cameras) and so has no box of its own.
    var layerPieces: [ComposePiece] {
        ComposePiece.allCases.filter { needs.contains($0.kind) && ($0 != .camera2 || movable.contains(.camera2)) }
    }

    func canChangeLook(_ piece: ComposePiece) -> Bool { piece == .camera1 && maskedCameras.contains(piece) }
    /// Camera 1's look can be changed (the only camera with a look).
    var canChangeAnyLook: Bool { canChangeLook(.camera1) }
    var hasCamera1: Bool { movable.contains(.camera1) }
}

enum TakeComposeAvailability: Equatable {
    /// A take from before the layout timeline (its chat and reactions are burned in): the older "Edit from layers" decides.
    case notProgram
    /// The flat copy is used; the line says why, once (R64.4, R64.5).
    case flatOnly(String)
    case composable(TakeComposePlan)

    var plan: TakeComposePlan? { if case .composable(let p) = self { return p }; return nil }
    var line: String? { if case .flatOnly(let l) = self { return l }; return nil }
}

enum TakeComposeRules {
    static let programSize = CGSize(width: 1920, height: 1080)
    /// A box is never smaller than this fraction of the canvas (`ShotBox.minimum`).
    static let minimumFraction = 0.06

    static let otherPeopleLine = "This take shows other people, who are only in the recording, so it is edited from the recording."
    static let noLayersLine = "This take saved no layers, so it is edited from the recording."
    /// A layout timeline from before every shot recorded its boxes (built-in shots wrote none): what was on air is not known.
    static let noBoxesLine = "This take did not record what was on screen, so it is edited from the recording."
    static let noMaskLine = "This camera was recorded without a person cut-out, so its background cannot be changed. It can still be moved and resized."

    private static let drawableSources: Set<String> = ["ownerScreen", "camera1", "camera2", "ownerCamera", "stage"]
    private static let overlayRoles: Set<String> = ["chat", "reactions"]
    /// Greenroom Rooms: the second camera's own tile is drawn from its layer, though it is named like a person.
    static let secondTileWord = "person(\(RoomSecondTile.id))"

    /// The camera piece a box draws, if it is one a person can move.
    static func piece(of box: ProgramLayoutSnapshot.Box) -> ComposePiece? {
        switch box.role {
        case "mainCamera": return .camera1
        case "secondCamera": return .camera2
        case "myCamera": return box.sources.contains("ownerCamera") ? .camera1 : nil
        default: return nil
        }
    }

    /// The owner's layers a picture box draws from; nil when it draws something that is not in the layers (another person or
    /// Zoom's share, in a take that saved neither).
    private static func layers(of box: ProgramLayoutSnapshot.Box, meeting: Bool) -> [TakeLayerKind]? {
        guard box.sources.allSatisfy({
            drawableSources.contains($0) || $0 == secondTileWord || (meeting && ($0 == "share" || TakeMeetingTrack.personID($0) != nil))
        }) else { return nil }
        var kinds: [TakeLayerKind] = []
        for s in box.sources {
            switch s {
            case "ownerScreen": kinds.append(.screen)
            case "camera1", "ownerCamera": kinds.append(.camera1)
            case "camera2", secondTileWord: kinds.append(.camera2)
            default: break
            }
        }
        // "Me" is the camera picture filling the frame.
        if box.role == "myScreen" { kinds.append(.camera1) }
        return kinds
    }

    private static func lookIsOn(_ s: ProgramLayoutSnapshot) -> Bool { s.look.map { $0 != "Normal" } ?? false }

    /// R64.3, R64.4, R64.5. `timeline` nil or burned in: a take from before this (`.notProgram`).
    static func decide(manifest: TakeLayerManifest, timeline: ProgramLayoutTimeline?) -> TakeComposeAvailability {
        guard let timeline, !timeline.overlaysBurnedIn else { return .notProgram }
        let snapshots = timeline.entries.compactMap(\.layout)
        let boxes = snapshots.flatMap(\.boxes).filter { !overlayRoles.contains($0.role) }
        let meeting = manifest.meeting
        guard !manifest.entries.isEmpty || meeting.recorded else { return .flatOnly(noLayersLine) }
        // A snapshot with no picture box is from before built-in shots recorded theirs (a designed shot always has one, at
        // worst Me): composing it would draw "your camera" for whatever was really on air. The layers exist; say so.
        let hasPicture: (ProgramLayoutSnapshot) -> Bool = { $0.boxes.contains { !overlayRoles.contains($0.role) } }
        if snapshots.isEmpty || !snapshots.allSatisfy(hasPicture) { return .flatOnly(noBoxesLine) }

        var needs: Set<TakeLayerKind> = []
        for box in boxes {
            guard let kinds = layers(of: box, meeting: meeting.recorded) else { return .flatOnly(otherPeopleLine) }
            needs.formUnion(kinds)
        }
        // "My camera" of a take with a second camera is the two-camera picture. Where the file says how the two sat in it
        // (R148) both layers are drawn; a take that never said cannot be composed.
        let drawsMyCamera: (ProgramLayoutSnapshot) -> Bool = { s in
            s.boxes.contains { !overlayRoles.contains($0.role) && ($0.role == "myScreen" || $0.sources.contains("ownerCamera")) }
        }
        let twoInOne = snapshots.contains { $0.cameraArrangement != nil && drawsMyCamera($0) }
        if twoInOne {
            needs.insert(.camera2)
        } else if manifest.entry(.camera2) != nil, !boxes.contains(where: { $0.sources.contains(secondTileWord) }),
                  boxes.contains(where: { $0.role == "myCamera" || $0.role == "myScreen" }) {
            return .flatOnly(otherPeopleLine)
        }
        let pictures = meetingPictures(meeting, timeline: timeline)
        if let line = pictures.line { return .flatOnly(line) }
        let ordered = TakeLayerKind.allCases.filter(needs.contains)
        guard !ordered.isEmpty || boxes.contains(where: { $0.sources.contains { $0 == "share" || TakeMeetingTrack.personID($0) != nil } })
        else { return .flatOnly(noBoxesLine) }
        var entries: [TakeLayerEntry] = []
        for kind in ordered {
            // The composer has no picture past a layer's end, so a short layer sends the whole take to the recording.
            if manifest.entry(kind)?.status == .short {
                return .flatOnly("\(kind.title.prefix(1).uppercased() + kind.title.dropFirst()) stops part way through this take, so it is edited from the recording.")
            }
            guard let entry = manifest.entry(kind), entry.status == .ok else {
                return .flatOnly("\(kind.title.prefix(1).uppercased() + kind.title.dropFirst()) could not be saved for editing, so this take is edited from the recording.")
            }
            entries.append(entry)
        }

        var movable: [ComposePiece] = []
        for p in ComposePiece.cameras where boxes.contains(where: { piece(of: $0) == p }) { movable.append(p) }
        var masked: Set<ComposePiece> = []
        // A room\u{2019}s own layout cuts a camera out on its box, whatever the recording\u{2019}s camera shape is.
        func cuts(_ s: ProgramLayoutSnapshot) -> Bool { s.cameraShape == "cutout" || s.boxes.contains { $0.shape == "cutout" } }
        let cutout = snapshots.contains(where: cuts)
        if let e = manifest.entry(.camera1), e.hasMask, movable.contains(.camera1), cutout || snapshots.contains(where: lookIsOn) { masked.insert(.camera1) }
        if let e = manifest.entry(.camera2), e.hasMask, movable.contains(.camera2) || twoInOne, cutout { masked.insert(.camera2) }
        // In a meeting "Me" is often all there is of your camera: its look must still be applied, or the composed picture
        // would differ from the recording (R148.9).
        if meeting.recorded || twoInOne, let e = manifest.entry(.camera1), e.hasMask, needs.contains(.camera1),
           snapshots.contains(where: { drawsMyCamera($0) && (lookIsOn($0) || cuts($0)) }) {
            masked.insert(.camera1)
        }
        var spare: [TakeLayerEntry] = []
        if meeting.recorded, !needs.contains(.camera1), let e = manifest.entry(.camera1), e.status == .ok {
            spare = [e]
            // Your camera blurred or replaced live stays so when you are put in a box.
            if e.hasMask, snapshots.contains(where: lookIsOn) { masked.insert(.camera1) }
        }
        var available: Set<ComposePiece> = []
        for p in movable where manifest.entry(p.kind)?.hasMask == true { available.insert(p) }
        return .composable(TakeComposePlan(needs: ordered, entries: entries, movable: movable, maskedCameras: masked, maskAvailable: available,
                                            meeting: meeting.recorded, people: pictures.people, share: pictures.share,
                                            spare: spare))
    }

    // MARK: The other people and the shared screen (R148.8)

    /// The pictures that can be drawn, marked with whether the take had them on air, and the one line that sends the take to
    /// the recording when one that was on air cannot be. A person never there (no `on` event) is a name card and stops nothing;
    /// a picture nobody put on air does not matter.
    private static func meetingPictures(_ meeting: MeetingPictures, timeline: ProgramLayoutTimeline)
        -> (people: [TakeMeetingTrack], share: TakeMeetingTrack?, line: String?) {
        guard meeting.recorded else { return ([], nil, nil) }
        // Each layout with the stretch it was on; the first one also covers the time before it.
        let changes = timeline.entries.filter { $0.layout != nil }
        var onAir: [String] = []   // source words, in the order they first went on air
        var lastOnAir: [String: Double] = [:]   // where each one's last stretch on air ends
        for (i, entry) in changes.enumerated() {
            let start = i == 0 ? 0 : entry.t
            let end = i + 1 < changes.count ? changes[i + 1].t : .infinity
            for box in entry.layout?.boxes ?? [] where !overlayRoles.contains(box.role) {
                for word in box.sources {
                    let spans: [MeetingPresence.Span]
                    if word == "share" { spans = meeting.presence.share }
                    else if let id = TakeMeetingTrack.personID(word) { spans = meeting.presence.people[id] ?? [] }
                    else { continue }
                    // A change stamped on the same tick on both sides is not a stretch on air.
                    for span in spans where min(span.end, end) - max(span.start, start) > 0.001 {
                        if !onAir.contains(word) { onAir.append(word) }
                        lastOnAir[word] = max(lastOnAir[word] ?? 0, min(span.end, end))
                    }
                }
            }
        }
        var failed: [String] = [], short: [String] = []
        var usable: [String: TakeMeetingTrack] = [:]
        for word in onAir {
            let id = TakeMeetingTrack.personID(word)
            let track = id.map { id in meeting.people.first { $0.id == id } } ?? meeting.share
            let name = id.map { id in
                "\(meeting.presence.name(of: id, at: 0) ?? track?.name ?? "A participant")'s picture"
            } ?? "the shared screen"
            switch track?.status {
            case .ok:
                if var found = track { found.onAir = true; usable[found.key] = found }
            // The recorder stops people's files on purpose when the Mac is busy, the longest off air first. A file that
            // reaches the end of the last time it was on air has all the take needs (R148.8).
            case .short:
                let end = min(lastOnAir[word] ?? .infinity, meeting.seconds ?? .infinity)
                if var found = track, let until = found.until, until >= end - 0.5 {
                    found.onAir = true
                    found.until = max(until, end)   // its last picture is held over the fraction it lacks
                    usable[found.key] = found
                } else {
                    short.append(name)
                }
            default: failed.append(name)
            }
        }
        let line: String?
        if !failed.isEmpty {
            line = "\(sentence(failed)) could not be saved for editing, so this take is edited from the recording."
        } else if !short.isEmpty {
            line = "\(sentence(short)) \(short.count == 1 ? "stops" : "stop") part way through this take, so it is edited from the recording."
        } else {
            line = nil
        }
        // Off air a short file still serves up to where it stopped.
        func offered(_ t: TakeMeetingTrack) -> TakeMeetingTrack? {
            usable[t.key] ?? ((t.status == .ok || t.status == .short) && !onAir.contains(t.id.map { "person(\($0))" } ?? "share") ? t : nil)
        }
        return (meeting.people.compactMap(offered), meeting.share.flatMap(offered), line)
    }

    private static func sentence(_ names: [String]) -> String {
        let list = names.count == 1 ? names[0] : names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
        return list.prefix(1).uppercased() + list.dropFirst()
    }

    // MARK: Which layer files a save decodes

    /// The layer files (`TakeComposeSource.File.key`) a frame needs decoded. A fallback mask movie (`camera1.mask`) is read only
    /// where the picture uses the camera's mask (`wantedMasks`); the composition used to ask for every file every frame, so a
    /// take with masks it never drew still paid for decoding them. The picture files are always needed.
    static func requiredKeys(_ keys: [String], wantedMasks: Set<ComposePiece>, pictures: Set<String> = [],
                             onRequest: Set<String> = []) -> [String] {
        keys.filter { key in
            if onRequest.contains(key), !pictures.contains(key) { return false }
            // R148: a meeting has many picture files; only those the frame draws are asked for.
            if key == TakeMeetingTrack.shareWord || key.hasPrefix("person.") { return pictures.contains(key) }
            guard key.hasSuffix(".mask") else { return true }
            guard let piece = ComposePiece(rawValue: String(key.dropLast(".mask".count))) else { return true }
            return wantedMasks.contains(piece)
        }
    }

    // MARK: Look

    /// The look a camera is drawn with: the person's choice over the recorded one, and "Normal" for a camera with no mask.
    static func look(recorded: String?, override: String?, hasMask: Bool) -> String {
        guard hasMask else { return "Normal" }
        return override ?? recorded ?? "Normal"
    }

    // MARK: The layout at a time, with the arrangement

    /// A rectangle that stays on the canvas and is not tinier than a box may be (the program's 1920 x 1080 space).
    static func clamped(_ r: LayerRect) -> LayerRect {
        let w = programSize.width, h = programSize.height
        let minW = w * minimumFraction, minH = h * minimumFraction
        let width = min(max(r.width.isFinite ? r.width : minW, minW), w)
        let height = min(max(r.height.isFinite ? r.height : minH, minH), h)
        let x = min(max(r.x.isFinite ? r.x : 0, 0), w - width)
        let y = min(max(r.y.isFinite ? r.y : 0, 0), h - height)
        return LayerRect(x: x, y: y, width: width, height: height)
    }

    /// The layout at a time with the arrangement laid over it (the moves, hides, ...): `TakeEditRules.resolve`.
    static func layout(at t: Double, timeline: ProgramLayoutTimeline, arrangement: TakeArrangement) -> ProgramLayoutSnapshot? {
        TakeEditRules.frame(at: t, timeline: timeline, arrangement: arrangement)?.layout
    }

    // MARK: Dragging

    struct ArrangeBox: Equatable {
        var piece: ComposePiece
        /// Fractions of the canvas, top-left origin.
        var x: Double, y: Double, w: Double, h: Double
    }

    /// The camera boxes of a layout, back to front, as fractions of the canvas (what the arranger draws and moves).
    static func arrangeItems(in snapshot: ProgramLayoutSnapshot) -> [ArrangeBox] {
        snapshot.boxes.compactMap { box in
            guard let p = piece(of: box) else { return nil }
            return ArrangeBox(piece: p, x: box.rect.x / programSize.width, y: box.rect.y / programSize.height,
                              w: box.rect.width / programSize.width, h: box.rect.height / programSize.height)
        }
    }

    /// `clamped` for a box given as fractions of the canvas.
    static func clampedNorm(_ r: NormRect) -> NormRect {
        let c = clamped(programRect(x: r.x, y: r.y, w: r.width, h: r.height))
        return NormRect(x: c.x / programSize.width, y: c.y / programSize.height,
                        width: c.width / programSize.width, height: c.height / programSize.height)
    }

    static func programRect(x: Double, y: Double, w: Double, h: Double) -> LayerRect {
        LayerRect(x: x * programSize.width, y: y * programSize.height, width: w * programSize.width, height: h * programSize.height)
    }

    // MARK: Watching

    enum WatchSource: Equatable {
        /// The take's MP4 with the chat and reactions drawn over it (R63.6).
        case flatWithOverlays
        /// Composed from the layers (an edit exists and the layers can be used).
        case composed
    }

    static func watchSource(availability: TakeComposeAvailability, arrangement: TakeArrangement) -> WatchSource {
        availability.plan != nil && !arrangement.isEmpty ? .composed : .flatWithOverlays
    }
}
