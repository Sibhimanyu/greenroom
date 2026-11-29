//
//  LayerEdits.swift
//  Greenroom
//
//  Stage 3 of the recording layers (docs/specs/editor-layers.md R10 to R16): per-layer edits. A `LayerEdit`
//  is a time range on the RECORDING clock (seconds from the take's first frame, pauses removed, so an edit
//  survives cuts and speed changes) and one change: move or resize the camera, change its shape, hide it, blur
//  a region of the screen, change what is behind the person, zoom the screen. A `LayerEditSet` is the list,
//  a value type with Equatable edits, so the editor can keep a history of it.
//
//  `LayerOverrides.resolve(_:at:)` lays the active edits over the recorded scene, in the list's order (a later
//  edit wins over an earlier one of the same kind). The result goes to `LayerFrameRebuilder` and
//  `StageRenderer.compose`, the same path as stage 2. Foundation and CoreGraphics only: the tests compile this
//  file as it is. Nothing here touches a layer file; the edits live in `layers-edit.json` beside them.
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
    case cameraPlacement, cameraShape, hideCamera, blurRegion, cameraBackground, screenZoom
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
    /// `cameraShape`: a `WebcamShape` word.
    var shape: String?
    /// `blurRegion`: the region, as fractions of the canvas as the viewer sees it; the strength 0 to 1; the style.
    var region: NormRect?
    var strength: Double = 0.6
    var style: BlurStyle = .blur
    /// `cameraBackground`: a `CameraBackground` word (`Normal` is "none") and, for `Image`, the picture's name.
    var background: String?
    var backgroundImage = ""

    init(id: UUID = UUID(), kind: LayerEditKind, start: Double, end: Double, enabled: Bool = true) {
        self.id = id; self.kind = kind; self.start = start; self.end = end; self.enabled = enabled
    }

    // MARK: Making each kind

    static func placement(_ keyframes: [RectKeyframe], start: Double, end: Double, ease: LayerEase = .easeInOut,
                          id: UUID = UUID()) -> LayerEdit {
        var e = LayerEdit(id: id, kind: .cameraPlacement, start: start, end: end)
        e.keyframes = keyframes; e.ease = ease
        return e
    }

    /// A box that holds still.
    static func placement(_ rect: NormRect, start: Double, end: Double, id: UUID = UUID()) -> LayerEdit {
        placement([RectKeyframe(t: start, rect: rect)], start: start, end: end, id: id)
    }

    static func shape(_ shape: WebcamShape, start: Double, end: Double, id: UUID = UUID()) -> LayerEdit {
        var e = LayerEdit(id: id, kind: .cameraShape, start: start, end: end)
        e.shape = shape.rawValue
        return e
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

    static func background(_ mode: CameraBackground, image: String = "", start: Double, end: Double,
                           id: UUID = UUID()) -> LayerEdit {
        var e = LayerEdit(id: id, kind: .cameraBackground, start: start, end: end)
        e.background = mode.rawValue; e.backgroundImage = image
        return e
    }

    static func zoom(_ keyframes: [RectKeyframe], start: Double, end: Double, ease: LayerEase = .easeInOut,
                     id: UUID = UUID()) -> LayerEdit {
        var e = LayerEdit(id: id, kind: .screenZoom, start: start, end: end)
        e.keyframes = keyframes; e.ease = ease
        return e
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
        case id, kind, start, end, enabled, keyframes, ease, shape, region, strength, style, background, backgroundImage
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
        shape = try c.decodeIfPresent(String.self, forKey: .shape)
        region = try c.decodeIfPresent(NormRect.self, forKey: .region)
        strength = try c.decodeIfPresent(Double.self, forKey: .strength) ?? 0.6
        style = (try? c.decodeIfPresent(BlurStyle.self, forKey: .style)) ?? .blur
        background = try c.decodeIfPresent(String.self, forKey: .background)
        backgroundImage = try c.decodeIfPresent(String.self, forKey: .backgroundImage) ?? ""
    }
}

// MARK: The list

/// The edits of one take. A value: copy it to keep a step of history, compare it to know if anything changed.
struct LayerEditSet: Codable, Equatable {
    static let currentVersion = 1

    var version = LayerEditSet.currentVersion
    var edits: [LayerEdit] = []

    init(edits: [LayerEdit] = []) { self.edits = edits }

    var isEmpty: Bool { edits.isEmpty }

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

    /// What the compositor reads. `canvas` is the take's picture size.
    func overrides(canvas: CGSize) -> LayerOverrides { LayerOverrides(edits: edits, canvas: canvas) }

    // Lossy: an edit of a kind this version does not know is left out, the others stay.
    private struct Lossy: Decodable {
        let edit: LayerEdit?
        init(from decoder: Decoder) throws { edit = try? LayerEdit(from: decoder) }
    }
    private enum Key: String, CodingKey { case version, edits }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        version = try c.decode(Int.self, forKey: .version)
        edits = try c.decodeIfPresent([Lossy].self, forKey: .edits)?.compactMap(\.edit) ?? []
    }
}

// MARK: Overrides at a time

/// What one frame needs after the edits: the scene to draw, the screen's blur regions, the screen's zoom.
struct LayerResolved: Equatable {
    struct Blur: Equatable {
        /// Fractions of the canvas, as the viewer sees it.
        var region: NormRect
        var strength: Double
        var style: BlurStyle
    }

    /// The recorded scene with the camera edits laid over it. Its `contentRect` and `cameraRect` are as recorded,
    /// not moved (the drawing does not read them; `LayerEditSupport.cameraRect` gives the moved one).
    var scene: LayerScene
    /// In the order of the list.
    var blurs: [Blur] = []
    /// The part of the screen picture to show, fractions of the screen, top-left origin; nil: the whole screen.
    var zoom: NormRect?

    var changesNothing: Bool { blurs.isEmpty && zoom == nil }
}

/// The edit list as the compositor reads it: laid over the recorded scene at a recording time.
struct LayerOverrides: Equatable {
    static let none = LayerOverrides()

    var edits: [LayerEdit] = []
    var canvas = CGSize(width: 1920, height: 1080)

    /// R11.1: the recorded scene with the active edits over it, in the list's order; a later edit of a kind wins.
    /// No active edit: the scene, untouched.
    func resolve(_ recorded: LayerScene, at t: Double) -> LayerResolved {
        let active = edits.filter { $0.isActive(at: t) }
        var out = LayerResolved(scene: recorded)
        guard !active.isEmpty else { return out }
        var scene = recorded
        var lookChanged = false

        // R12: the shape. Cutout and Presenter need the person cut out of the picture: with no mask at this
        // moment (and no green screen to key) the recorded shape stays.
        if let edit = active.last(where: { $0.kind == .cameraShape }), let word = edit.shape,
           let shape = WebcamShape(rawValue: word),
           !shape.usesChromaKey || LayerEditSupport.canRemoveBackground(recorded) {
            scene.shape = shape.rawValue
            scene.cameraShape = StageFrame.cameraShape(shape, showsContent: scene.showsContent).rawValue
            lookChanged = true
        }

        // R15: what is behind the person. Blur and Image need the mask; Normal needs nothing.
        if let edit = active.last(where: { $0.kind == .cameraBackground }), let word = edit.background,
           let mode = CameraBackground(rawValue: word), mode == .normal || LayerEditSupport.hasMask(recorded) {
            scene.background = mode.rawValue
            scene.backgroundImage = mode == .image ? edit.backgroundImage : recorded.backgroundImage
            lookChanged = true
        }

        // R13: hide the camera. The scene rules do the rest (the Presenter panel gives way to the whole screen).
        if active.contains(where: { $0.kind == .hideCamera }) {
            scene.showsCamera = false
            scene.mirrorsCamera = false
        }

        if lookChanged { scene.alpha = LayerEditSupport.alphaWord(for: scene) }

        // R11.4: placement, by the shape the viewer will see.
        if let edit = active.last(where: { $0.kind == .cameraPlacement }), let rect = edit.rect(at: t) {
            scene.presenceBox = LayerEditSupport.presenceBox(placing: rect, scene: scene, canvas: canvas)
        }

        out.scene = scene
        out.blurs = active.filter { $0.kind == .blurRegion }.compactMap { edit in
            edit.region.map { LayerResolved.Blur(region: $0, strength: min(1, max(0, edit.strength)), style: edit.style) }
        }
        if let edit = active.last(where: { $0.kind == .screenZoom }), let rect = edit.rect(at: t) {
            out.zoom = LayerEditMath.zoomRect(rect)
        }
        return out
    }

    /// The scene alone (the hook stage 2 left: `apply(to:at:)`).
    func apply(to scene: LayerScene, at t: Double) -> LayerScene { resolve(scene, at: t).scene }
}

// MARK: Rules the edits share

enum LayerEditSupport {
    /// R12.2: the take had the person's mask at this moment (the camera layer's alpha holds it).
    static func hasMask(_ scene: LayerScene) -> Bool { scene.alpha != "none" }

    /// Whether Cutout or Presenter can take the background away now: the mask, or a green screen to key.
    static func canRemoveBackground(_ scene: LayerScene) -> Bool {
        hasMask(scene) || scene.removal == BackgroundRemoval.greenScreen.rawValue
    }

    /// What the camera layer's alpha is used for, from the look in the scene (the rule of `LayerScene.init(scene:...)`).
    static func alphaWord(for scene: LayerScene) -> String {
        let shape = WebcamShape(rawValue: scene.shape) ?? .circle
        if shape.usesChromaKey { return scene.removal == BackgroundRemoval.automatic.rawValue ? "cutout" : "none" }
        return scene.background != CameraBackground.normal.rawValue ? "backgroundEffect" : "none"
    }

    /// The camera picture's width over height after the shape's crop (the renderer's rule).
    static func cameraAspect(of scene: LayerScene) -> Double {
        let shape = WebcamShape(rawValue: scene.cameraShape) ?? .circle
        if shape.cropsToSquare { return 1 }
        if let size = scene.cameraSourceSize, size.width > 0, size.height > 0 { return size.width / size.height }
        return 16.0 / 9
    }

    static let widthRange = 0.05...1.0

    /// R10.2, R11.4: the presence box that draws the camera where `rect` (fractions of the canvas) says. The box is
    /// kept by its centre, and its size comes from the width (the Cutout: the height), as the picture has its own
    /// aspect. The Cutout stays flush with the bottom.
    static func presenceBox(placing rect: NormRect, scene: LayerScene, canvas: CGSize) -> LayerPresenceBox {
        var box = scene.presenceBox
        let a = max(cameraAspect(of: scene), 0.1)
        let W = Double(canvas.width), H = Double(canvas.height)
        func inset(_ v: Double) -> Double { min(1, max(0, v)) }
        if (WebcamShape(rawValue: scene.cameraShape) ?? .circle) == .cutout {
            let h = min(1, max(0.1, rect.height))
            let w = h * H * a / W
            box.cutoutHeightFraction = h
            box.cutoutRightInset = inset(1 - (rect.midX + w / 2))
        } else {
            let w = min(widthRange.upperBound, max(widthRange.lowerBound, rect.width))
            let h = w * W / a / H
            box.widthFraction = w
            box.rightInset = inset(1 - (rect.midX + w / 2))
            box.bottomInset = inset(1 - (rect.midY + h / 2))
        }
        return box
    }

    /// Where the screen is drawn on the canvas (pixels, top-left) for this scene: the renderer's own rule. Nil when no
    /// screen is shown.
    static func contentRect(scene: LayerScene, screenSize: CGSize, canvas: CGSize) -> CGRect? {
        guard scene.showsContent, screenSize.width > 0, screenSize.height > 0 else { return nil }
        let shape = WebcamShape(rawValue: scene.shape) ?? .circle
        return StageFrame.contentRect(shareKind: scene.contentIsWholeDisplay ? .wholeScreen : .window,
                                      sourceAspect: screenSize.width / screenSize.height,
                                      presenter: StageFrame.usesPresenterPanel(showsCamera: scene.showsCamera, shape: shape),
                                      output: canvas)
    }

    /// R10.2: where the camera is drawn for `scene` (recorded or resolved), fractions of the canvas, top-left. For the
    /// editor's handles: the starting rect of a new placement edit. Nil when no camera is drawn.
    static func cameraRect(scene: LayerScene, screenSize: CGSize?, canvas: CGSize) -> NormRect? {
        guard scene.showsCamera else { return nil }
        let shape = WebcamShape(rawValue: scene.cameraShape) ?? .circle
        guard scene.showsContent else {
            return NormRect(StageFrame.fullFrameCameraRect(aspect: CGFloat(cameraAspect(of: scene)), output: canvas), in: canvas)
        }
        let content = screenSize.flatMap { contentRect(scene: scene, screenSize: $0, canvas: canvas) }
            ?? CGRect(origin: .zero, size: canvas)
        let rect = StageFrame.cameraRect(box: PresenceBox(widthFraction: scene.presenceBox.widthFraction,
                                                          rightInset: scene.presenceBox.rightInset,
                                                          bottomInset: scene.presenceBox.bottomInset,
                                                          cutoutHeightFraction: scene.presenceBox.cutoutHeightFraction,
                                                          cutoutRightInset: scene.presenceBox.cutoutRightInset,
                                                          isCutout: shape == .cutout),
                                         shape: shape, aspect: cameraAspect(of: scene), content: content, output: canvas)
        return NormRect(rect, in: canvas)
    }

    // MARK: Reports

    struct Span: Equatable {
        var start: Double
        var end: Double
    }

    /// R12.3, R15.2: the stretches of the edit's own range where it cannot do what it says, because the take had no
    /// mask there (Cutout, Presenter, Blur and Image behind the person). Empty for every other edit and for one that
    /// works all through. `duration` bounds the last scene.
    static func unavailableSpans(of edit: LayerEdit, index: LayerSceneIndex, duration: Double) -> [Span] {
        let needs: (LayerScene) -> Bool
        switch edit.kind {
        case .cameraShape:
            guard let word = edit.shape, let shape = WebcamShape(rawValue: word), shape.usesChromaKey else { return [] }
            needs = { !canRemoveBackground($0) }
        case .cameraBackground:
            guard let word = edit.background, let mode = CameraBackground(rawValue: word), mode != .normal else { return [] }
            needs = { !hasMask($0) }
        default:
            return []
        }
        var out: [Span] = []
        let spans = index.spans
        for (i, item) in spans.enumerated() where needs(item.scene) {
            let from = max(edit.start, item.start)
            let to = min(edit.end, i + 1 < spans.count ? spans[i + 1].start : duration)
            guard to > from else { continue }
            if let last = out.last, abs(last.end - from) < 1e-9 { out[out.count - 1].end = to }
            else { out.append(Span(start: from, end: to)) }
        }
        return out
    }

    /// R16: no kept piece of the take overlaps the edit, so it never shows (it sits on cut-away time). The edit stays
    /// in the list, for undo and for a later un-cut.
    static func isCutAway(_ edit: LayerEdit, by map: LayerTimeMap) -> Bool {
        !map.pieces.contains { piece in
            let from = piece.sourceStart - map.videoStart
            return from < edit.end && from + piece.length > edit.start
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

    /// R14.1: a blur region (fractions of the canvas) in the screen picture's own pixels, top-left origin: the part of
    /// the region that lies on the drawn screen (`content`, canvas pixels), taken back through the content rect.
    /// Nil when the region misses the screen.
    static func screenRect(region: NormRect, canvas: CGSize, content: CGRect, screenSize: CGSize) -> CGRect? {
        let inter = region.rect(in: canvas).intersection(content)
        guard !inter.isNull, inter.width >= 1, inter.height >= 1, content.width > 0, content.height > 0 else { return nil }
        let sx = screenSize.width / content.width, sy = screenSize.height / content.height
        return CGRect(x: (inter.minX - content.minX) * sx, y: (inter.minY - content.minY) * sy,
                      width: inter.width * sx, height: inter.height * sy)
    }

    /// R14.1: the same region on the screen layer's plate (`plateRect` of the scene moves it), top-left origin.
    static func plateRect(region: NormRect, canvas: CGSize, content: CGRect, plateRect: LayerRect) -> CGRect? {
        let screen = CGSize(width: plateRect.width, height: plateRect.height)
        return screenRect(region: region, canvas: canvas, content: content, screenSize: screen)?
            .offsetBy(dx: plateRect.x, dy: plateRect.y)
    }

    /// Core Image's rect (bottom-left origin) of a top-left rect in a picture of height `height`.
    static func coreImageRect(_ rect: CGRect, height: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
    }
}

// MARK: The file (R17)

enum LayerEditStore {
    static let fileName = "layers-edit.json"

    struct Loaded: Equatable {
        var set: LayerEditSet
        /// One plain line when the file was not used as it is, else nil.
        var note: String?
    }

    static func url(in layersFolder: URL) -> URL { layersFolder.appendingPathComponent(fileName) }

    static func encode(_ set: LayerEditSet) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        var versioned = set
        versioned.version = LayerEditSet.currentVersion
        return try? encoder.encode(versioned)
    }

    private struct Header: Decodable { var version: Int }

    /// R17.2, R17.3: a file of another version, or one that does not decode, is no edits and one line of why; the file
    /// itself is left as it is.
    static func decode(_ data: Data) -> Loaded {
        guard let header = try? JSONDecoder().decode(Header.self, from: data) else {
            return Loaded(set: LayerEditSet(), note: "The saved layer edits could not be read, so there are none.")
        }
        guard header.version == LayerEditSet.currentVersion else {
            return Loaded(set: LayerEditSet(),
                          note: "The saved layer edits are from another version of Greenroom (\(header.version)), so they are not used.")
        }
        guard let set = try? JSONDecoder().decode(LayerEditSet.self, from: data) else {
            return Loaded(set: LayerEditSet(), note: "The saved layer edits could not be read, so there are none.")
        }
        return Loaded(set: set, note: nil)
    }

    /// No file: no edits, no note. Never writes.
    static func load(in layersFolder: URL) -> Loaded {
        guard let data = try? Data(contentsOf: url(in: layersFolder)) else { return Loaded(set: LayerEditSet(), note: nil) }
        return decode(data)
    }

    /// R17.1: only this file is written (atomically). An empty list removes it. False when it could not be written.
    @discardableResult
    static func save(_ set: LayerEditSet, in layersFolder: URL) -> Bool {
        let target = url(in: layersFolder)
        if set.isEmpty {
            try? FileManager.default.removeItem(at: target)
            return !FileManager.default.fileExists(atPath: target.path)
        }
        guard let data = encode(set) else { return false }
        return (try? data.write(to: target, options: .atomic)) != nil
    }
}

// MARK: A sample (Debug tools, tests)

extension LayerEditSet {
    /// A set that uses every kind, on the times of the test take (`LAYERS_TAKE=1 scripts/measure-layers.sh`): the camera
    /// moved and resized (1 to 4 s) and again (5 to 8 s), the shape Circle then Cutout (12 to 16 s), a blur region over
    /// the screen's top left (2 to 10 s), the camera hidden (17 to 19 s), a screen zoom (21 to 24 s).
    static var sample: LayerEditSet {
        var set = LayerEditSet()
        set.add(.placement([RectKeyframe(t: 1, rect: NormRect(x: 0.715, y: 0.513, width: 0.24, height: 0.427)),
                            RectKeyframe(t: 3, rect: NormRect(x: 0.04, y: 0.07, width: 0.34, height: 0.604))],
                           start: 1, end: 4))
        set.add(.blur(NormRect(x: 0.03, y: 0.04, width: 0.5, height: 0.22), strength: 0.7, start: 2, end: 10))
        set.add(.blur(NormRect(x: 0.45, y: 0.4, width: 0.3, height: 0.2), strength: 0.5, style: .pixelate, start: 2, end: 10))
        set.add(.shape(.circle, start: 12, end: 14))
        set.add(.shape(.cutout, start: 14, end: 16))
        set.add(.hideCamera(start: 17, end: 19))
        set.add(.zoom([RectKeyframe(t: 21, rect: NormRect(x: 0, y: 0, width: 1, height: 1)),
                       RectKeyframe(t: 22.5, rect: NormRect(x: 0.1, y: 0.05, width: 0.5, height: 0.5))],
                      start: 21, end: 24))
        return set
    }
}
