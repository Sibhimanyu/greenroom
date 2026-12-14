//
//  TakeComposeRules.swift
//  Greenroom
//
//  The pure parts of "one drawer" (docs/specs/studio-recording.md R64.3): Edit mode and every export from it compose a take from
//  its layers with the program's own drawing, following the take's layout timeline. This file decides which takes can be
//  composed and which layers they need, holds the per-take ARRANGEMENT (the edit: Camera 1 and Camera 2 moved or resized, the
//  camera look changed), says what the layout is at a time with it laid over, and what watching shows. Foundation and CoreGraphics
//  only; the tests compile this file as it is. The drawing is `TakeComposer.swift`.
//
//  The model, simplest correct one: the arrangement is ONE override for the whole take (plus the timed edits in the same
//  document, `TakeEditRules.resolve`). A camera's box in the arrangement
//  replaces that camera's box in every layout snapshot of the take (the recorded layout still decides everything else, over
//  time); the look replaces the recorded camera look for the whole take. Nothing from the recording is changed.
//

import CoreGraphics
import Foundation

// MARK: The pieces a person can move

/// A camera piece of the picture (the screen is not moved: R61.9 decides its fit).
enum ComposePiece: String, Codable, CaseIterable, Equatable {
    case camera1, camera2

    var title: String { self == .camera1 ? "Camera 1" : "Camera 2" }
    var kind: TakeLayerKind { self == .camera1 ? .camera1 : .camera2 }
}

// MARK: The arrangement (the per-take override)

struct TakeArrangement: Codable, Equatable {
    static let currentVersion = 1
    var version = TakeArrangement.currentVersion
    /// Where a camera's box is, program space (1920 x 1080, top-left origin), keyed by `ComposePiece.rawValue`.
    var boxes: [String: LayerRect] = [:]
    /// The camera look: "Normal", "Blur" or "Image" (`CameraBackground` raw words); nil: as recorded. Applies to Camera 1, the
    /// only camera that has a look (a camera without a recorded person mask cannot have one).
    var look: String?
    var lookImage: String?
    /// The timed edits (recording time): the camera moved or hidden for a stretch, parts of the screen blurred or zoomed. The
    /// same document as the whole-take boxes above; `TakeEditRules.resolve` lays both over the recorded layout.
    var edits = LayerEditSet()

    init() {}

    var isEmpty: Bool { boxes.isEmpty && look == nil && edits.isEmpty }

    private enum Key: String, CodingKey { case version, boxes, look, lookImage, edits }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        version = try c.decode(Int.self, forKey: .version)
        boxes = try c.decodeIfPresent([String: LayerRect].self, forKey: .boxes) ?? [:]
        look = try c.decodeIfPresent(String.self, forKey: .look)
        lookImage = try c.decodeIfPresent(String.self, forKey: .lookImage)
        edits = try c.decodeIfPresent(LayerEditSet.self, forKey: .edits) ?? LayerEditSet()
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(version, forKey: .version)
        try c.encode(boxes, forKey: .boxes)
        try c.encodeIfPresent(look, forKey: .look)
        try c.encodeIfPresent(lookImage, forKey: .lookImage)
        if !edits.isEmpty { try c.encode(edits, forKey: .edits) }
    }

    func rect(for piece: ComposePiece) -> LayerRect? { boxes[piece.rawValue] }

    mutating func set(_ rect: LayerRect?, for piece: ComposePiece) {
        if let rect { boxes[piece.rawValue] = rect } else { boxes[piece.rawValue] = nil }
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

    /// The camera piece a box draws, if it is one a person can move.
    static func piece(of box: ProgramLayoutSnapshot.Box) -> ComposePiece? {
        switch box.role {
        case "mainCamera": return .camera1
        case "secondCamera": return .camera2
        case "myCamera": return box.sources.contains("ownerCamera") ? .camera1 : nil
        default: return nil
        }
    }

    /// The layers a picture box draws from; nil when it draws something that is not in the layers (another person, Zoom's share).
    private static func layers(of box: ProgramLayoutSnapshot.Box) -> [TakeLayerKind]? {
        guard box.sources.allSatisfy({ drawableSources.contains($0) }) else { return nil }
        var kinds: [TakeLayerKind] = []
        for s in box.sources {
            switch s {
            case "ownerScreen": kinds.append(.screen)
            case "camera1", "ownerCamera": kinds.append(.camera1)
            case "camera2": kinds.append(.camera2)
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
        guard !manifest.entries.isEmpty else { return .flatOnly(noLayersLine) }
        // A snapshot with no picture box is from before built-in shots recorded theirs (a designed shot always has one, at
        // worst Me): composing it would draw "your camera" for whatever was really on air. The layers exist; say so.
        let hasPicture: (ProgramLayoutSnapshot) -> Bool = { $0.boxes.contains { !overlayRoles.contains($0.role) } }
        if snapshots.isEmpty || !snapshots.allSatisfy(hasPicture) { return .flatOnly(noBoxesLine) }

        var needs: Set<TakeLayerKind> = []
        for box in boxes {
            guard let kinds = layers(of: box) else { return .flatOnly(otherPeopleLine) }
            needs.formUnion(kinds)
        }
        // "My camera" of a take with a second camera is the two-camera picture, whose arrangement the file does not keep.
        if manifest.entry(.camera2) != nil, boxes.contains(where: { $0.role == "myCamera" || $0.role == "myScreen" }) {
            return .flatOnly(otherPeopleLine)
        }
        let ordered = TakeLayerKind.allCases.filter(needs.contains)
        guard !ordered.isEmpty else { return .flatOnly(noBoxesLine) }
        var entries: [TakeLayerEntry] = []
        for kind in ordered {
            guard let entry = manifest.entry(kind), entry.status == .ok else {
                return .flatOnly("\(kind.title.prefix(1).uppercased() + kind.title.dropFirst()) could not be saved for editing, so this take is edited from the recording.")
            }
            entries.append(entry)
        }

        var movable: [ComposePiece] = []
        for p in ComposePiece.allCases where boxes.contains(where: { piece(of: $0) == p }) { movable.append(p) }
        var masked: Set<ComposePiece> = []
        let cutout = snapshots.contains { $0.cameraShape == "cutout" }
        if let e = manifest.entry(.camera1), e.hasMask, movable.contains(.camera1), cutout || snapshots.contains(where: lookIsOn) { masked.insert(.camera1) }
        if let e = manifest.entry(.camera2), e.hasMask, movable.contains(.camera2), cutout { masked.insert(.camera2) }
        return .composable(TakeComposePlan(needs: ordered, entries: entries, movable: movable, maskedCameras: masked))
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

    /// `snapshot` with each arranged camera's box where the arrangement puts it.
    static func apply(_ arrangement: TakeArrangement, to snapshot: ProgramLayoutSnapshot) -> ProgramLayoutSnapshot {
        guard !arrangement.boxes.isEmpty else { return snapshot }
        var out = snapshot
        out.boxes = snapshot.boxes.map { box in
            guard let p = piece(of: box), let rect = arrangement.rect(for: p) else { return box }
            var b = box
            b.rect = clamped(rect)
            return b
        }
        return out
    }

    static func layout(at t: Double, timeline: ProgramLayoutTimeline, arrangement: TakeArrangement) -> ProgramLayoutSnapshot? {
        timeline.layout(at: t).map { apply(arrangement, to: $0) }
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
