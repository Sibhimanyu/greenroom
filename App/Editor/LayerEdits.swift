//
//  LayerEdits.swift
//  Greenroom
//
//  The timed edits of the one edit engine (docs/specs/editor-layers.md R10 to R16, "One engine"). A `LayerEdit` is a time range
//  on the RECORDING clock (seconds from the take's first frame, pauses removed, so an edit survives cuts and speed changes) and
//  one change: move the camera (keyframes), hide it for the stretch, blur a region of the SCREEN, zoom the screen. A
//  `LayerEditSet` is the list, a value type with Equatable edits, so the editor can keep a history of it. The set lives inside
//  the take's arrangement (`TakeArrangement.edits`, saved in `<take>.arrange.json`), and `TakeEditRules.resolve` lays it over the
//  recorded layout. Foundation and CoreGraphics only; the tests compile this file as it is. Nothing here touches a layer file.
//
//  (Per-stretch camera shape and background edits of the first engine are gone: the camera look is the arrangement's, for the
//  whole take. A saved edit of those kinds decodes to nothing.)
//

import CoreGraphics
import Foundation

// MARK: Plain values

/// A rectangle as fractions of a picture, top-left origin (x to the right, y down). "Normalized".
struct NormRect: Codable, Equatable {
    var x: Double
    var y: Double
    var width: Double
    var height: Double

    init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }

    /// From a rect in pixels of `size` (top-left origin).
    init(_ rect: CGRect, in size: CGSize) {
        self.init(x: Double(rect.minX / max(size.width, 1)), y: Double(rect.minY / max(size.height, 1)),
                  width: Double(rect.width / max(size.width, 1)), height: Double(rect.height / max(size.height, 1)))
    }

    /// R10.2: the rect in pixels of a picture of `size` (top-left origin).
    func rect(in size: CGSize) -> CGRect {
        CGRect(x: x * Double(size.width), y: y * Double(size.height),
               width: width * Double(size.width), height: height * Double(size.height))
    }

    var midX: Double { x + width / 2 }
    var midY: Double { y + height / 2 }

    static func lerp(_ a: NormRect, _ b: NormRect, _ u: Double) -> NormRect {
        func mix(_ p: Double, _ q: Double) -> Double { p + (q - p) * u }
        return NormRect(x: mix(a.x, b.x), y: mix(a.y, b.y), width: mix(a.width, b.width), height: mix(a.height, b.height))
    }
}

enum LayerEase: String, Codable, Equatable {
    case linear
    /// Smoothstep: slow at both ends.
    case easeInOut

    func apply(_ u: Double) -> Double {
        let u = min(1, max(0, u))
        return self == .linear ? u : u * u * (3 - 2 * u)
    }
}

/// One stop of a moving rect: at recording time `t` the rect is `rect`.
struct RectKeyframe: Codable, Equatable {
    var t: Double
    var rect: NormRect
}

enum LayerEditKind: String, Codable, CaseIterable, Equatable {
    case cameraPlacement, hideCamera, blurRegion, screenZoom
    /// R20: the camera cropped to one person, by the crops saved in `follow`.
    case followPerson
    /// R148.10, R148.11: a box of the scene that is not a layer of its own placed, hidden, given someone else, or people left
    /// out of Everyone (`SceneBox`). Kinds of their own on purpose: an older Greenroom keeps an edit of a kind it does not
    /// know exactly as written, while a new word in a `cameraPlacement` would have moved Camera 1 there instead.
    case boxPlacement, hideBox, showInBox, leaveOut

    var isPlacement: Bool { self == .cameraPlacement || self == .boxPlacement }
}

enum BlurStyle: String, Codable, Equatable {
    case blur, pixelate
}

/// One edit. `kind` says which of the other fields it uses; the rest keep their defaults.
struct LayerEdit: Codable, Equatable, Identifiable {
    var id: UUID
    var kind: LayerEditKind
    /// Recording time, seconds. Active from `start` up to, not including, `end`.
    var start: Double
    var end: Double
    var enabled: Bool

    /// `cameraPlacement`: where the camera box is, as fractions of the canvas, by time (one entry holds still).
    /// `screenZoom`: the part of the screen to show, as fractions of the screen picture (only the width, which is the
    /// zoom factor, and the centre matter: the shape of the picture is kept).
    var keyframes: [RectKeyframe] = []
    var ease: LayerEase = .easeInOut
    /// The box of the scene it changes (`SceneBox.word`: a camera, the screen or a role); nil is Camera 1.
    var piece: String?
    /// `showInBox`: who the box shows (`SceneWho` word).
    var show: String?
    /// `leaveOut`: who Everyone leaves out (`SceneWho` words).
    var left: [String] = []
    /// `cameraPlacement` (a layer's place; `piece` may be "screen" too): the shape chosen from this change on (a `LayerShape`
    /// word), and its place in the stacking order (higher is in front of lower; nil: as recorded). Both last until the layer's
    /// next change, like the box.
    var shape: String?
    var stack: Int?
    /// `blurRegion`: the region, as fractions of the canvas as the viewer sees it; the strength 0 to 1; the style.
    var region: NormRect?
    var strength: Double = 0.6
    var style: BlurStyle = .blur
    /// `followPerson`: the person and the crops (`FollowRules`); the camera it crops is `piece` (nil is Camera 1).
    var follow: FollowTrack?

    init(id: UUID = UUID(), kind: LayerEditKind, start: Double, end: Double, enabled: Bool = true) {
        self.id = id; self.kind = kind; self.start = start; self.end = end; self.enabled = enabled
    }

    /// The end of an edit that lasts to the last frame of a take whose length is not known (an arrangement read from disk
    /// before the editor has the video). `CameraChanges.normalized` replaces it by the take's real end on the next change.
    static let untilTheEnd = 1_000_000.0

    /// The box a change is made to.
    var target: SceneBox { piece.flatMap(SceneBox.init(word:)) ?? .camera1 }

    // MARK: Making each kind

    static func placement(_ keyframes: [RectKeyframe], start: Double, end: Double, ease: LayerEase = .easeInOut,
                          piece: SceneBox = .camera1, shape: String? = nil, stack: Int? = nil, id: UUID = UUID()) -> LayerEdit {
        var e = LayerEdit(id: id, kind: piece.piece == nil ? .boxPlacement : .cameraPlacement, start: start, end: end)
        e.keyframes = keyframes; e.ease = ease
        e.piece = piece == .camera1 ? nil : piece.word
        e.shape = shape; e.stack = stack
        return e
    }

    /// A box that holds still.
    static func placement(_ rect: NormRect, start: Double, end: Double, piece: SceneBox = .camera1, id: UUID = UUID()) -> LayerEdit {
        placement([RectKeyframe(t: start, rect: rect)], start: start, end: end, piece: piece, id: id)
    }

    static func hideCamera(start: Double, end: Double, id: UUID = UUID()) -> LayerEdit {
        LayerEdit(id: id, kind: .hideCamera, start: start, end: end)
    }

    static func blur(_ region: NormRect, strength: Double = 0.6, style: BlurStyle = .blur, start: Double, end: Double,
                     id: UUID = UUID()) -> LayerEdit {
        var e = LayerEdit(id: id, kind: .blurRegion, start: start, end: end)
        e.region = region; e.strength = strength; e.style = style
        return e
    }

    static func followPerson(_ track: FollowTrack, start: Double, end: Double, piece: ComposePiece = .camera1, id: UUID = UUID()) -> LayerEdit {
        var e = LayerEdit(id: id, kind: .followPerson, start: start, end: end)
        e.follow = track
        e.piece = piece == .camera1 ? nil : piece.rawValue
        return e
    }

    static func zoom(_ keyframes: [RectKeyframe], start: Double, end: Double, ease: LayerEase = .easeInOut,
                     id: UUID = UUID()) -> LayerEdit {
        var e = LayerEdit(id: id, kind: .screenZoom, start: start, end: end)
        e.keyframes = keyframes; e.ease = ease
        return e
    }

    /// `screenZoom`: the zoom factor (1 and up) and the centre (fractions of the screen) of a zoom that holds still for the
    /// whole edit. Each argument that is nil keeps what the edit has.
    mutating func setZoom(factor: Double? = nil, centreX: Double? = nil, centreY: Double? = nil) {
        let r = rect(at: start) ?? NormRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)
        let w = factor.map { 1 / max($0, 1) } ?? r.width
        let cx = centreX ?? r.midX, cy = centreY ?? r.midY
        keyframes = [RectKeyframe(t: start, rect: LayerEditMath.zoomRect(NormRect(x: cx - w / 2, y: cy - w / 2, width: w, height: w)))]
    }

    // MARK: When

    /// R10.3: on, and `start <= t < end`. An edit that ends at the moment it starts is never active.
    func isActive(at t: Double) -> Bool { enabled && t >= start && t < end }

    /// R10.4: the keyframed rect at `t`: the first before the first stop, the last after the last, the eased
    /// blend between two stops. Nil with no stops.
    func rect(at t: Double) -> NormRect? {
        let stops = keyframes.enumerated().sorted { ($0.element.t, $0.offset) < ($1.element.t, $1.offset) }.map(\.element)
        guard let first = stops.first, let last = stops.last else { return nil }
        if t <= first.t { return first.rect }
        if t >= last.t { return last.rect }
        for (a, b) in zip(stops, stops.dropFirst()) where t >= a.t && t < b.t {
            let u = b.t > a.t ? (t - a.t) / (b.t - a.t) : 1
            return NormRect.lerp(a.rect, b.rect, ease.apply(u))
        }
        return last.rect
    }

    // MARK: Codable (every field but the identity and the kind may be missing: a later version adds some)

    private enum Key: String, CodingKey {
        case id, kind, start, end, enabled, keyframes, ease, piece, shape, stack, region, strength, style, follow, show, left
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        id = try c.decode(UUID.self, forKey: .id)
        kind = try c.decode(LayerEditKind.self, forKey: .kind)
        start = try c.decode(Double.self, forKey: .start)
        end = try c.decode(Double.self, forKey: .end)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        keyframes = try c.decodeIfPresent([RectKeyframe].self, forKey: .keyframes) ?? []
        ease = (try? c.decodeIfPresent(LayerEase.self, forKey: .ease)) ?? .easeInOut
        piece = try c.decodeIfPresent(String.self, forKey: .piece)
        shape = try c.decodeIfPresent(String.self, forKey: .shape)
        stack = try c.decodeIfPresent(Int.self, forKey: .stack)
        region = try c.decodeIfPresent(NormRect.self, forKey: .region)
        strength = try c.decodeIfPresent(Double.self, forKey: .strength) ?? 0.6
        style = (try? c.decodeIfPresent(BlurStyle.self, forKey: .style)) ?? .blur
        follow = try? c.decodeIfPresent(FollowTrack.self, forKey: .follow)
        show = try c.decodeIfPresent(String.self, forKey: .show)
        left = try c.decodeIfPresent([String].self, forKey: .left) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(id, forKey: .id)
        try c.encode(kind, forKey: .kind)
        try c.encode(start, forKey: .start)
        try c.encode(end, forKey: .end)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(keyframes, forKey: .keyframes)
        try c.encode(ease, forKey: .ease)
        try c.encodeIfPresent(piece, forKey: .piece)
        try c.encodeIfPresent(shape, forKey: .shape)
        try c.encodeIfPresent(stack, forKey: .stack)
        try c.encodeIfPresent(region, forKey: .region)
        try c.encode(strength, forKey: .strength)
        try c.encode(style, forKey: .style)
        try c.encodeIfPresent(follow, forKey: .follow)
        try c.encodeIfPresent(show, forKey: .show)
        if !left.isEmpty { try c.encode(left, forKey: .left) }
    }

    /// Every word in it is one this version knows. An edit that is not is kept as written instead of being drawn as
    /// something else (a box word read as Camera 1).
    var isReadable: Bool {
        switch kind {
        case .cameraPlacement, .boxPlacement, .hideBox, .showInBox, .leaveOut:
            if let piece, SceneBox(word: piece) == nil { return false }
        case .hideCamera, .blurRegion, .screenZoom, .followPerson: break
        }
        if kind == .showInBox { return show.map(SceneWho.isValid) ?? false }
        if kind == .leaveOut { return !left.isEmpty && left.allSatisfy(SceneWho.isValid) }
        return true
    }
}

// MARK: The list

/// The edits of one take. A value: copy it to keep a step of history, compare it to know if anything changed.
struct LayerEditSet: Codable, Equatable {
    static let currentVersion = 1

    var version = LayerEditSet.currentVersion
    var edits: [LayerEdit] = []
    /// Edits this version cannot draw (R153): kept as they were written and written back.
    var unknown: [KeptJSON] = []

    init(edits: [LayerEdit] = []) { self.edits = edits }

    var isEmpty: Bool { edits.isEmpty && unknown.isEmpty }

    func edit(id: UUID) -> LayerEdit? { edits.first { $0.id == id } }

    /// A new edit goes last, so it wins over the older ones of its kind where they overlap.
    mutating func add(_ edit: LayerEdit) { edits.append(edit) }

    mutating func remove(id: UUID) { edits.removeAll { $0.id == id } }

    /// Replaces the edit with the same id, keeping its place in the order.
    mutating func update(_ edit: LayerEdit) {
        if let i = edits.firstIndex(where: { $0.id == edit.id }) { edits[i] = edit }
    }

    mutating func setEnabled(_ enabled: Bool, id: UUID) {
        if let i = edits.firstIndex(where: { $0.id == id }) { edits[i].enabled = enabled }
    }

    /// Takes an edit to the end of the order (it then wins), or to the front.
    mutating func bringToFront(id: UUID) {
        if let i = edits.firstIndex(where: { $0.id == id }) { edits.append(edits.remove(at: i)) }
    }

    func active(at t: Double) -> [LayerEdit] { edits.filter { $0.isActive(at: t) } }

    func edits(of kind: LayerEditKind) -> [LayerEdit] { edits.filter { $0.kind == kind } }

    // An edit of a kind this version does not know is not drawn, but it is kept; the others are read as usual.
    private struct Either: Decodable {
        var edit: LayerEdit?
        var raw: KeptJSON?
        init(from decoder: Decoder) throws {
            let found = try? LayerEdit(from: decoder)
            // A follow edit whose crops cannot be read would be written back without them.
            let lostCrops = found?.kind == .followPerson && found?.follow == nil
                && (try? decoder.container(keyedBy: FollowKey.self))?.contains(.follow) == true
            if let found, !lostCrops, found.isReadable { edit = found } else { raw = try KeptJSON(from: decoder) }
        }
        private enum FollowKey: String, CodingKey { case follow }
    }
    private enum Key: String, CodingKey { case version, edits }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        version = try c.decode(Int.self, forKey: .version)
        let all = try c.decodeIfPresent([Either].self, forKey: .edits) ?? []
        edits = all.compactMap(\.edit)
        unknown = all.compactMap(\.raw)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(version, forKey: .version)
        var list = c.nestedUnkeyedContainer(forKey: .edits)
        for edit in edits { try list.encode(edit) }
        for raw in unknown { try list.encode(raw) }
    }
}

/// Any JSON value, held only so that it can be written back unchanged.
enum KeptJSON: Codable, Equatable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([KeptJSON])
    case object([String: KeptJSON])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Int.self) { self = .int(v) }
        else if let v = try? c.decode(Double.self) { self = .double(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([KeptJSON].self) { self = .array(v) }
        else { self = .object(try c.decode([String: KeptJSON].self)) }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let v): try c.encode(v)
        case .int(let v): try c.encode(v)
        case .double(let v): try c.encode(v)
        case .string(let v): try c.encode(v)
        case .array(let v): try c.encode(v)
        case .object(let v): try c.encode(v)
        }
    }
}

// MARK: Screen geometry of the edits

enum LayerEditMath {
    /// R13.5: the part of the screen a zoom shows: the width (the zoom factor, 0.1 to 1) and the centre of `rect`, the
    /// shape of the screen kept, the whole rect inside the screen.
    static func zoomRect(_ rect: NormRect) -> NormRect {
        let w = min(1, max(0.1, rect.width))
        let cx = min(1 - w / 2, max(w / 2, rect.midX)), cy = min(1 - w / 2, max(w / 2, rect.midY))
        return NormRect(x: cx - w / 2, y: cy - w / 2, width: w, height: w)
    }
}
