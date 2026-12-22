//
//  ViewerDirectRules.swift
//  Greenroom
//
//  Direct manipulation in the editor's viewer (P5, docs/specs/editor-redesign.md R67 to R76), as pure rules
//  (Foundation + CoreGraphics only, Tests/ViewerDirectRulesTests.swift): where the picture is inside the viewer
//  (letterboxed, pillarboxed, cropped) and the map between viewer points and the canvas; dragging, resizing and
//  snapping the camera bubble; the camera changes (diamonds) a drag makes, as `LayerEdit` placements with keyframes;
//  the blur box's move and eight handles; the keyboard nudge; the words VoiceOver reads. The views are
//  EditorViewerDirectViews.swift; the engine is LayerEdits.swift (not changed).
//
import CoreGraphics
import Foundation

// MARK: - Where the picture is (R67)

/// The viewer's picture, as one map between viewer points (top-left origin, the viewer's own coordinate space) and
/// the canvas (fractions of the take's picture, top-left). The picture is fitted and centred in the viewer (so it is
/// letterboxed or pillarboxed); with the crop on, only the cropped part of the canvas is shown, filling that rect.
struct ViewerSpace: Equatable {
    /// Where the shown picture is, in viewer points.
    let picture: CGRect
    /// The part of the canvas that is shown (the crop; the whole canvas without one).
    let visible: NormRect

    /// `shown` is the picture the player draws (the cropped size when the crop preview is on). `zoom` is the auto zoom
    /// that picture has right now (PV1): only its window is visible, so boxes are drawn and read through it.
    init(container: CGSize, shown: CGSize, crop: NormRect? = nil, zoom: ZoomWindow = .identity) {
        if container.width > 0, container.height > 0, shown.width > 0, shown.height > 0 {
            let scale = min(container.width / shown.width, container.height / shown.height)
            let size = CGSize(width: shown.width * scale, height: shown.height * scale)
            picture = CGRect(x: (container.width - size.width) / 2, y: (container.height - size.height) / 2,
                             width: size.width, height: size.height)
        } else {
            picture = .zero
        }
        var v = crop ?? NormRect(x: 0, y: 0, width: 1, height: 1)
        if v.width <= 0 || v.height <= 0 { v = NormRect(x: 0, y: 0, width: 1, height: 1) }
        if !zoom.isIdentity {
            let w = zoom.window
            v = NormRect(x: v.x + Double(w.minX) * v.width, y: v.y + Double(w.minY) * v.height,
                         width: v.width * Double(w.width), height: v.height * Double(w.height))
        }
        visible = v
    }

    var isEmpty: Bool { picture.width <= 0 || picture.height <= 0 }

    /// Viewer points that one canvas width covers (the canvas may run past the picture when cropped).
    var pointsPerCanvasWidth: CGFloat { isEmpty ? 0 : picture.width / CGFloat(visible.width) }
    var pointsPerCanvasHeight: CGFloat { isEmpty ? 0 : picture.height / CGFloat(visible.height) }

    /// A canvas point (fractions) in viewer points.
    func viewerPoint(_ p: CGPoint) -> CGPoint {
        CGPoint(x: picture.minX + (p.x - CGFloat(visible.x)) / CGFloat(visible.width) * picture.width,
                y: picture.minY + (p.y - CGFloat(visible.y)) / CGFloat(visible.height) * picture.height)
    }

    /// A viewer point on the canvas (fractions). It may lie outside 0...1 when the point is outside the picture.
    func canvasPoint(_ p: CGPoint) -> CGPoint {
        guard !isEmpty else { return .zero }
        return CGPoint(x: CGFloat(visible.x) + (p.x - picture.minX) / picture.width * CGFloat(visible.width),
                       y: CGFloat(visible.y) + (p.y - picture.minY) / picture.height * CGFloat(visible.height))
    }

    /// Whether a viewer point is on the picture (not in the bars around it).
    func contains(_ p: CGPoint) -> Bool { picture.contains(p) }

    func viewerRect(_ n: NormRect) -> CGRect {
        let o = viewerPoint(CGPoint(x: n.x, y: n.y))
        return CGRect(x: o.x, y: o.y, width: CGFloat(n.width / visible.width) * picture.width,
                      height: CGFloat(n.height / visible.height) * picture.height)
    }

    func canvasRect(_ r: CGRect) -> NormRect {
        let o = canvasPoint(r.origin)
        guard !isEmpty else { return NormRect(x: 0, y: 0, width: 0, height: 0) }
        return NormRect(x: Double(o.x), y: Double(o.y),
                        width: Double(r.width / picture.width) * visible.width,
                        height: Double(r.height / picture.height) * visible.height)
    }

    /// The whole canvas, in viewer points (more than the picture when cropped).
    var canvasInViewer: CGRect { viewerRect(NormRect(x: 0, y: 0, width: 1, height: 1)) }

    /// A box drawn on the SHOWN picture (fractions of what the viewer shows: what the placement overlay reports) as a
    /// region of the canvas. With no crop the two are the same.
    static func region(fromShown unit: CGRect, crop: NormRect?) -> NormRect {
        guard let crop, crop.width > 0, crop.height > 0 else {
            return NormRect(x: Double(unit.minX), y: Double(unit.minY), width: Double(unit.width), height: Double(unit.height))
        }
        return NormRect(x: crop.x + Double(unit.minX) * crop.width, y: crop.y + Double(unit.minY) * crop.height,
                        width: Double(unit.width) * crop.width, height: Double(unit.height) * crop.height)
    }
}

// MARK: - The camera, as the viewer needs it (R68)

/// The camera at the playhead: where it is, where it may go, how it keeps its shape. Made from the RESOLVED layout (the
/// recorded one with the arrangement and the edits laid over it), so it is what the picture shows.
struct CameraViewerInfo: Equatable {
    /// Fractions of the canvas, top-left origin.
    var rect: NormRect
    /// Where it may sit: the drawn screen (never the bars), or the whole canvas without one.
    var bounds: NormRect
    /// Width over height of the camera's own picture (1 for a circle or square).
    var aspect: Double
    /// The shape the picture is drawn in (the outline follows it).
    var shape: WebcamShape
    /// The Cutout stands on the bottom edge and is sized by its height.
    var cutout: Bool
    /// The widths the size slider and a resize allow (a box that is not a camera may fill the picture).
    var widths: ClosedRange<Double> = CameraDrag.widthFractions
    /// The recorded layout's own margin (fractions of the canvas width and height): the spots sit this far in.
    var marginX: Double
    var marginY: Double
    var canvas: CGSize

    /// A box at a moment, from the layout the picture is drawn with (the arrangement and the timed edits over the recorded
    /// layout). Nil when it is not drawn. A camera stays on the screen's box where the layout has your screen; without one, and
    /// for every other box, the whole picture is its room.
    static func make(layout: ProgramLayoutSnapshot, piece: SceneBox = .camera1) -> CameraViewerInfo? {
        let size = TakeComposeRules.programSize
        guard let box = layout.boxes.first(where: { LayerEditRules.layer(of: $0) == piece }) else { return nil }
        func norm(_ r: LayerRect) -> NormRect {
            NormRect(x: r.x / size.width, y: r.y / size.height, width: r.width / size.width, height: r.height / size.height)
        }
        let rect = norm(box.rect)
        let screen = piece.isCamera ? TakeEditRules.screenBox(in: layout).map { norm($0.rect) } : nil
        let bounds = screen ?? NormRect(x: 0, y: 0, width: 1, height: 1)
        let cutout = piece.isCamera && layout.cameraShape == "cutout"
        let shape: WebcamShape = piece.isCamera && layout.cameraShape == "circle" ? .circle : (cutout ? .cutout : .roundedRectangle)
        // The spots sit as far in from the screen's edge as the camera's box is now (the layout's own margin), or a 2 % margin.
        let marginX = screen.map { max(0, ($0.x + $0.width) - (rect.x + rect.width)) } ?? 0.02
        let marginY = screen.map { max(0, ($0.y + $0.height) - (rect.y + rect.height)) } ?? 0.02
        return CameraViewerInfo(rect: rect, bounds: bounds, aspect: max(0.1, box.rect.width / max(box.rect.height, 1)),
                                shape: shape, cutout: cutout,
                                widths: piece.isCamera ? CameraDrag.widthFractions : TakeComposeRules.minimumFraction...1,
                                marginX: min(marginX, 0.1), marginY: min(marginY, 0.1), canvas: size)
    }
}

enum ViewerCorner: CaseIterable, Hashable { case topLeft, topRight, bottomLeft, bottomRight }

/// A spot the camera snaps to: a corner of the layout, inset by its margin.
struct SnapSpot: Equatable {
    var name: String
    var rect: CGRect
}

/// A guide line drawn while the camera is snapped: a vertical line at x, or a horizontal one at y.
struct SnapGuide: Equatable {
    var vertical: Bool
    var position: CGFloat
}

struct SnapResult: Equatable {
    var rect: CGRect
    /// "Top right" and so on when the camera sits on a corner spot.
    var spot: String?
    var guides: [SnapGuide]
}

enum CameraDrag {
    /// R69: the pull of a spot or a margin, in viewer points.
    static let snapDistance: CGFloat = 12
    /// R68: the camera's width as a fraction of the canvas (a Cutout: its height).
    static let widthFractions = 0.08...0.6
    static let cutoutHeightFractions = 0.3...1.0

    /// The corners that resize: a Cutout stands on the bottom edge, so only the top ones.
    static func handles(cutout: Bool) -> [ViewerCorner] { cutout ? [.topLeft, .topRight] : ViewerCorner.allCases }

    static func point(of corner: ViewerCorner, in r: CGRect) -> CGPoint {
        switch corner {
        case .topLeft: CGPoint(x: r.minX, y: r.minY)
        case .topRight: CGPoint(x: r.maxX, y: r.minY)
        case .bottomLeft: CGPoint(x: r.minX, y: r.maxY)
        case .bottomRight: CGPoint(x: r.maxX, y: r.maxY)
        }
    }

    /// R68: the widths the camera may take, in viewer points (the shape's own limit, and what fits in `bounds`).
    static func widthRange(space: ViewerSpace, aspect: Double, cutout: Bool, bounds: CGRect) -> ClosedRange<CGFloat> {
        let a = CGFloat(max(aspect, 0.1))
        let lower: CGFloat, upper: CGFloat
        if cutout {
            lower = CGFloat(cutoutHeightFractions.lowerBound) * space.pointsPerCanvasHeight * a
            upper = min(CGFloat(cutoutHeightFractions.upperBound) * space.pointsPerCanvasHeight * a, bounds.height * a, bounds.width)
        } else {
            lower = CGFloat(widthFractions.lowerBound) * space.pointsPerCanvasWidth
            upper = min(CGFloat(widthFractions.upperBound) * space.pointsPerCanvasWidth, bounds.height * a, bounds.width)
        }
        return lower...max(lower, upper)
    }

    /// Slides `r` (never resizes it unless it is bigger) to lie inside `area`.
    static func clamped(_ r: CGRect, to area: CGRect) -> CGRect {
        let w = min(r.width, area.width), h = min(r.height, area.height)
        return CGRect(x: min(max(r.minX, area.minX), area.maxX - w), y: min(max(r.minY, area.minY), area.maxY - h),
                      width: w, height: h)
    }

    /// R68: the camera dragged by `t` (viewer points), kept inside `bounds`. A Cutout moves sideways only.
    static func moved(_ r: CGRect, by t: CGSize, cutout: Bool, within bounds: CGRect) -> CGRect {
        clamped(r.offsetBy(dx: t.width, dy: cutout ? 0 : t.height), to: bounds)
    }

    /// R68: the camera resized from one corner by dragging it `t`; the opposite corner stays put and the picture keeps
    /// its aspect (a circle stays 1:1). A Cutout is sized by its height with its bottom edge pinned.
    static func resized(_ r: CGRect, corner: ViewerCorner, by t: CGSize, aspect: Double, cutout: Bool,
                        widthRange: ClosedRange<CGFloat>, within bounds: CGRect) -> CGRect {
        let a = CGFloat(max(aspect, 0.1))
        let dx = t.width, dy = t.height
        let growth: CGFloat
        switch corner {
        case .topLeft: growth = (-dx - dy) / 2
        case .topRight: growth = (dx - dy) / 2
        case .bottomLeft: growth = (-dx + dy) / 2
        case .bottomRight: growth = (dx + dy) / 2
        }
        let left = corner == .topLeft || corner == .bottomLeft
        let top = cutout || corner == .topLeft || corner == .topRight
        var width = cutout ? (r.height - dy) * a : r.width + growth
        // The opposite corner is the anchor: the camera may grow only as far as the bounds allow from it.
        let anchorX = left ? r.maxX : r.minX
        let anchorY = top ? r.maxY : r.minY
        let availX = left ? anchorX - bounds.minX : bounds.maxX - anchorX
        let availY = top ? anchorY - bounds.minY : bounds.maxY - anchorY
        let upper = min(widthRange.upperBound, availX, availY * a)
        width = min(max(width, widthRange.lowerBound), max(widthRange.lowerBound, upper))
        let height = width / a
        return CGRect(x: left ? anchorX - width : anchorX, y: top ? anchorY - height : anchorY, width: width, height: height)
    }

    // MARK: Spots and snapping (R69)

    /// The layout's spots for a camera of `size`: the four corners of `bounds`, inset by the layout's margin. A Cutout
    /// stands flush on the bottom, so it has the two bottom spots only.
    static func spots(size: CGSize, bounds: CGRect, margin: CGSize, cutout: Bool) -> [SnapSpot] {
        let left = bounds.minX + margin.width, right = bounds.maxX - margin.width - size.width
        let topY = bounds.minY + margin.height
        let bottomY = cutout ? bounds.maxY - size.height : bounds.maxY - margin.height - size.height
        var out: [SnapSpot] = []
        if !cutout {
            out.append(SnapSpot(name: "Top left", rect: CGRect(origin: CGPoint(x: left, y: topY), size: size)))
            out.append(SnapSpot(name: "Top right", rect: CGRect(origin: CGPoint(x: right, y: topY), size: size)))
        }
        out.append(SnapSpot(name: "Bottom left", rect: CGRect(origin: CGPoint(x: left, y: bottomY), size: size)))
        out.append(SnapSpot(name: "Bottom right", rect: CGRect(origin: CGPoint(x: right, y: bottomY), size: size)))
        return out
    }

    /// R69: within `distance` points the camera snaps to the layout's margins (its left, right, top and bottom edges to
    /// the margin lines, its middle to the middle of the screen); on both a side and the top or bottom it sits on a
    /// corner spot. Each snap shows a guide. Holding Option (`disabled`) snaps nothing.
    static func snap(_ r: CGRect, bounds: CGRect, margin: CGSize, cutout: Bool, distance: CGFloat = snapDistance,
                     disabled: Bool = false) -> SnapResult {
        guard !disabled else { return SnapResult(rect: r, spot: nil, guides: []) }
        enum XLine { case left, right, middle }
        enum YLine { case top, bottom, middle }
        let leftLine = bounds.minX + margin.width, rightLine = bounds.maxX - margin.width
        let topLine = bounds.minY + margin.height, bottomLine = bounds.maxY - margin.height

        var xs: [(XLine, CGFloat, CGFloat)] = [(.left, leftLine - r.minX, leftLine), (.right, rightLine - r.maxX, rightLine),
                                               (.middle, bounds.midX - r.midX, bounds.midX)]
        xs = xs.filter { abs($0.1) <= distance }.sorted { abs($0.1) < abs($1.1) }
        var ys: [(YLine, CGFloat, CGFloat)] = [(.top, topLine - r.minY, topLine), (.bottom, bottomLine - r.maxY, bottomLine),
                                               (.middle, bounds.midY - r.midY, bounds.midY)]
        ys = ys.filter { abs($0.1) <= distance }.sorted { abs($0.1) < abs($1.1) }
        if cutout {
            // On the bottom edge already: only the sides.
            ys = []
        }
        var out = r
        var guides: [SnapGuide] = []
        let x = xs.first, y = ys.first
        if let x { out.origin.x += x.1; guides.append(SnapGuide(vertical: true, position: x.2)) }
        if let y { out.origin.y += y.1; guides.append(SnapGuide(vertical: false, position: y.2)) }
        var spot: String?
        if let x, x.0 != .middle, cutout || (y.map { $0.0 != .middle } ?? false) {
            let side = x.0 == .left ? "left" : "right"
            spot = cutout ? "Bottom \(side)" : "\(y!.0 == .top ? "Top" : "Bottom") \(side)"
        }
        return SnapResult(rect: out, spot: spot, guides: guides)
    }
}

// MARK: - The words on the camera (R75)

enum CameraWords {
    /// Where a camera sits in `bounds`, by thirds: "Top right", "Bottom", "Centre".
    static func position(_ rect: CGRect, in bounds: CGRect) -> String {
        guard bounds.width > 0, bounds.height > 0 else { return "Centre" }
        let fx = (rect.midX - bounds.minX) / bounds.width, fy = (rect.midY - bounds.minY) / bounds.height
        let col = fx < 1.0 / 3 ? 0 : (fx > 2.0 / 3 ? 2 : 1)
        let row = fy < 1.0 / 3 ? 0 : (fy > 2.0 / 3 ? 2 : 1)
        let names = [["Top left", "Top", "Top right"], ["Left", "Centre", "Right"], ["Bottom left", "Bottom", "Bottom right"]]
        return names[row][col]
    }

    /// The size, in pixels of the saved picture.
    static func pixels(_ widthFraction: Double, canvas: CGSize) -> Int { Int((widthFraction * Double(canvas.width)).rounded()) }

    /// The label that rides under the camera while it is dragged: "Top right · 460 px".
    static func dragLabel(position: String, widthFraction: Double, canvas: CGSize) -> String {
        "\(position) \u{00B7} \(pixels(widthFraction, canvas: canvas)) px"
    }

    /// What VoiceOver reads as the camera's value.
    static func cameraValue(_ info: CameraViewerInfo) -> String {
        let bounds = info.bounds.rect(in: info.canvas), rect = info.rect.rect(in: info.canvas)
        return "\(position(rect, in: bounds)), \(pixels(info.rect.width, canvas: info.canvas)) pixels wide"
    }

    /// What VoiceOver reads as the blur box's value.
    static func blurValue(_ region: NormRect) -> String {
        func pct(_ v: Double) -> Int { Int((v * 100).rounded()) }
        return "\(pct(region.width)) percent wide, \(pct(region.height)) percent high, \(pct(region.x)) percent from the left, \(pct(region.y)) percent from the top"
    }
}

// MARK: - Camera changes: the diamonds (R70, R71)

/// One camera change: from `time` the camera is at `rect` (a Jump), or moves there over `duration` seconds from
/// `from` (a Glide). It lasts until the next change, or the end of the take. Recording time, like every layer edit.
struct CameraChange: Equatable, Identifiable {
    var id: UUID
    /// The box it moves (each box has its own changes; a change of one never ends another's).
    var piece: SceneBox = .camera1
    var time: Double
    /// Where the next change starts (or the take ends).
    var end: Double
    var glide: Bool
    var duration: Double
    var rect: NormRect
    /// A Glide's starting box.
    var from: NormRect?
    /// The shape and stacking place from this change on (`LayerEdit.shape`, `.stack`); nil: as recorded.
    var shape: String?
    var stack: Int?
}

/// A change is a `cameraPlacement` `LayerEdit` (engine R10.4): a Jump holds one keyframe, a Glide two (the box it was
/// in, then the new one `duration` later). The edits are kept in time order and each one ends where the next begins, so
/// that the engine's "the last edit of a kind wins" rule gives "until the next change".
/// What a camera move covers (edit-audit P5): a stretch from the playhead on until the next move, or the whole take.
enum CameraMoveScope: String, CaseIterable, Equatable {
    case fromHere, wholeTake
}

enum CameraChanges {
    static let defaultGlide = 0.4
    static let glideRange = 0.1...5.0
    /// A new change this close to an existing one replaces its box instead of adding a second diamond.
    static let mergeWindow = 0.1

    static func isChange(_ edit: LayerEdit) -> Bool { edit.kind.isPlacement }

    static func change(from edit: LayerEdit) -> CameraChange? {
        guard isChange(edit) else { return nil }
        let stops = edit.keyframes.sorted { $0.t < $1.t }
        guard let last = stops.last else { return nil }
        let glide = stops.count >= 2
        return CameraChange(id: edit.id, piece: edit.target, time: edit.start, end: edit.end, glide: glide,
                            duration: glide ? max(0, last.t - stops[0].t) : defaultGlide,
                            rect: last.rect, from: glide ? stops[0].rect : nil, shape: edit.shape, stack: edit.stack)
    }

    /// The changes of the set, in time order.
    static func changes(in set: LayerEditSet) -> [CameraChange] {
        set.edits.compactMap(change(from:)).sorted { $0.time < $1.time }
    }

    static func edit(from c: CameraChange) -> LayerEdit {
        let stops: [RectKeyframe]
        if c.glide, let from = c.from {
            let d = min(max(c.duration, glideRange.lowerBound), glideRange.upperBound)
            stops = [RectKeyframe(t: c.time, rect: from), RectKeyframe(t: c.time + d, rect: c.rect)]
        } else {
            stops = [RectKeyframe(t: c.time, rect: c.rect)]
        }
        return .placement(stops, start: c.time, end: max(c.end, c.time + LayerEditTimes.minLength), ease: .easeInOut,
                          piece: c.piece, shape: c.shape, stack: c.stack, id: c.id)
    }

    /// Every change ends where the next begins; the last one at the end of the take. Other edits are untouched, and
    /// every edit keeps its place in the list.
    static func normalized(_ set: LayerEditSet, takeEnd: Double) -> LayerEditSet {
        var out = set
        for piece in Set(set.edits.filter(isChange).map(\.target)) {
            let ordered = set.edits.filter { isChange($0) && $0.target == piece }.sorted { $0.start < $1.start }
            for (i, e) in ordered.enumerated() {
                let end = i + 1 < ordered.count ? ordered[i + 1].start : takeEnd
                guard let at = out.edits.firstIndex(where: { $0.id == e.id }) else { continue }
                out.edits[at].end = max(end, e.start + LayerEditTimes.minLength)
            }
        }
        return out
    }

    /// R71: a camera change at `time`: the camera ends up at `rect`. `from` is the box it was in just before (a Glide
    /// starts there). Within `mergeWindow` of an existing change that change's box is replaced (its Jump or Glide and
    /// its `from` stay), so a nudge or a second drag in the same place does not stack diamonds. Returns the set and
    /// the id of the change.
    static func placing(_ rect: NormRect, at time: Double, glide: Bool, duration: Double = defaultGlide, from: NormRect,
                        in set: LayerEditSet, takeEnd: Double, piece: SceneBox = .camera1,
                        shape: String? = nil, stack: Int? = nil,
                        id: UUID = UUID()) -> (set: LayerEditSet, id: UUID) {
        var out = set
        let near = changes(in: set).first { $0.piece == piece && abs($0.time - time) < mergeWindow }
        if var existing = near {
            existing.rect = rect
            out.update(edit(from: existing))
            return (normalized(out, takeEnd: takeEnd), existing.id)
        }
        // The new change keeps how the layer was cut and stacked: moving never changes that.
        let before = inForce(at: time, in: set, piece: piece)
        let change = CameraChange(id: id, piece: piece, time: time, end: takeEnd, glide: glide, duration: duration, rect: rect,
                                  from: glide ? from : nil, shape: shape ?? before?.shape, stack: stack ?? before?.stack)
        out.add(edit(from: change))
        return (normalized(out, takeEnd: takeEnd), id)
    }

    /// The one entry for a camera move, by scope: from `time` on (until the next move of that camera), or the whole take.
    static func moving(_ piece: SceneBox, to rect: NormRect, at time: Double, scope: CameraMoveScope, glide: Bool = false,
                       from: NormRect, in set: LayerEditSet, takeEnd: Double,
                       shape: String? = nil, stack: Int? = nil) -> (set: LayerEditSet, id: UUID) {
        switch scope {
        case .fromHere:
            return placing(rect, at: time, glide: glide, from: from, in: set, takeEnd: takeEnd, piece: piece, shape: shape, stack: stack)
        case .wholeTake:
            // One key for the whole take keeps the style in force where the person is (or the one asked for).
            let base = inForce(at: time, in: set, piece: piece)
            return placingWholeTake(rect, piece: piece, in: set, takeEnd: takeEnd, shape: shape ?? base?.shape, stack: stack ?? base?.stack)
        }
    }

    /// A layer's shape or stacking place changed at `time` (by `scope`): its box stays at `rect`, the one asked for is set, the
    /// other stays what was in force. The same single model as a move: a change from `time` on, or one key for the whole take.
    static func styling(_ piece: SceneBox, shape: String? = nil, stack: Int? = nil, rect: NormRect, at time: Double,
                        scope: CameraMoveScope, from: NormRect, in set: LayerEditSet, takeEnd: Double) -> (set: LayerEditSet, id: UUID) {
        let base = inForce(at: time, in: set, piece: piece)
        let newShape = shape ?? base?.shape, newStack = stack ?? base?.stack
        var result = moving(piece, to: rect, at: time, scope: scope, from: from, in: set, takeEnd: takeEnd, shape: newShape, stack: newStack)
        // A change inside the merge window of an older one only replaced its box: the style is set on it here.
        if var edit = result.set.edit(id: result.id) {
            edit.shape = newShape; edit.stack = newStack
            result.set.update(edit)
        }
        return result
    }

    /// "For the whole take": the camera sits at `rect` from the first frame to the last. Every other move of that camera is
    /// replaced by this one key at 0 (the single model: a whole-take move is a key at 0); other cameras and other edits stay.
    /// A move that already starts at 0 keeps its id, so the lane's diamond is the same one.
    static func placingWholeTake(_ rect: NormRect, piece: SceneBox = .camera1, in set: LayerEditSet, takeEnd: Double,
                                 shape: String? = nil, stack: Int? = nil, id: UUID = UUID()) -> (set: LayerEditSet, id: UUID) {
        let keep = set.edits.first { isChange($0) && $0.target == piece && $0.start <= 0 }?.id ?? id
        var out = set
        out.edits.removeAll { isChange($0) && $0.target == piece }
        out.add(edit(from: CameraChange(id: keep, piece: piece, time: 0, end: takeEnd, glide: false, duration: defaultGlide,
                                        rect: rect, from: nil, shape: shape, stack: stack)))
        return (normalized(out, takeEnd: takeEnd), keep)
    }

    /// The camera's rect as the moves put it at `time` (the recorded one when it has none). Used to show a drag in progress.
    static func rect(of piece: SceneBox, at time: Double, in set: LayerEditSet) -> NormRect? {
        set.edits.last { isChange($0) && $0.target == piece && $0.isActive(at: time) }?.rect(at: time)
    }

    /// R70: Jump or Glide, and a Glide's length. A Jump made a Glide starts from `from` (the box before the change).
    static func styled(id: UUID, glide: Bool, duration: Double, from: NormRect, in set: LayerEditSet,
                       takeEnd: Double) -> LayerEditSet {
        guard let edit = set.edit(id: id), var c = change(from: edit) else { return set }
        c.glide = glide
        c.duration = min(max(duration, glideRange.lowerBound), glideRange.upperBound)
        if glide, c.from == nil { c.from = from }
        var out = set
        out.update(Self.edit(from: c))
        return normalized(out, takeEnd: takeEnd)
    }

    /// The target box of a change, replaced (the Place tiles, the Size slider).
    static func moved(id: UUID, to rect: NormRect, in set: LayerEditSet, takeEnd: Double) -> LayerEditSet {
        guard let edit = set.edit(id: id), var c = change(from: edit) else { return set }
        c.rect = rect
        var out = set
        out.update(Self.edit(from: c))
        return normalized(out, takeEnd: takeEnd)
    }

    static func removing(id: UUID, from set: LayerEditSet, takeEnd: Double) -> LayerEditSet {
        var out = set
        out.remove(id: id)
        return normalized(out, takeEnd: takeEnd)
    }

    /// The change in force at `time`: the last one that has begun.
    static func inForce(at time: Double, in set: LayerEditSet, piece: SceneBox = .camera1) -> CameraChange? {
        changes(in: set).last { $0.piece == piece && $0.time <= time + 1e-9 }
    }

    // MARK: Words

    static func style(_ c: CameraChange) -> String { c.glide ? "Glide, \(seconds(c.duration))" : "Jump" }

    static func seconds(_ v: Double) -> String { String(format: "%.1f s", v) }

    static func laneCount(_ n: Int) -> String { n == 1 ? "1 camera move" : "\(n) camera moves" }

    /// "From 14:20 until the next change" and so on; `clock` turns seconds into the timeline's clock text.
    static func spanLine(_ c: CameraChange, takeEnd: Double, videoStart: Double, clock: (Double) -> String) -> String {
        let last = c.end >= takeEnd - 1e-6
        return "From \(clock(c.time + videoStart)) until \(last ? "the end of the video" : "the next change")"
    }

    /// R75: "Camera move, Glide, 0:14".
    static func accessibilityValue(_ c: CameraChange, videoStart: Double, clock: (Double) -> String) -> String {
        "\(style(c)), at \(clock(c.time + videoStart))"
    }
}

// MARK: - Place tiles and the size slider (R72)

enum CameraPlace {
    /// The box for a camera of `info`'s size put on a named spot, on the canvas (fractions); nil when the spot does not
    /// exist for the shape (a Cutout has no top spots).
    static func rect(spot name: String, for info: CameraViewerInfo) -> NormRect? {
        let size = info.rect.rect(in: info.canvas).size
        let margin = CGSize(width: info.marginX * info.canvas.width, height: info.marginY * info.canvas.height)
        let spots = CameraDrag.spots(size: size, bounds: info.bounds.rect(in: info.canvas), margin: margin, cutout: info.cutout)
        return spots.first { $0.name == name }.map { NormRect($0.rect, in: info.canvas) }
    }

    static let spotNames = ["Top left", "Top right", "Bottom left", "Bottom right"]

    /// The same box at a new width (a Cutout: height), about its centre, kept inside the bounds.
    static func resized(_ info: CameraViewerInfo, widthFraction: Double) -> NormRect {
        let a = max(info.aspect, 0.1)
        let W = Double(info.canvas.width), H = Double(info.canvas.height)
        let w: Double, h: Double
        if info.cutout {
            h = min(max(widthFraction, CameraDrag.cutoutHeightFractions.lowerBound), CameraDrag.cutoutHeightFractions.upperBound)
            w = h * H * a / W
        } else {
            // A box that may fill the picture is never taller than it, keeping its shape.
            let tallest = info.widths.upperBound > CameraDrag.widthFractions.upperBound ? H * a / W : info.widths.upperBound
            w = min(max(widthFraction, info.widths.lowerBound), min(info.widths.upperBound, tallest))
            h = w * W / a / H
        }
        var r = NormRect(x: info.rect.midX - w / 2, y: info.rect.midY - h / 2, width: w, height: h)
        if info.cutout { r.y = info.bounds.y + info.bounds.height - h }
        let b = info.bounds
        r.x = min(max(r.x, b.x), max(b.x, b.x + b.width - w))
        r.y = min(max(r.y, b.y), max(b.y, b.y + b.height - h))
        return r
    }

    /// The slider's value for a box: its width (a Cutout: height) as a fraction of the canvas.
    static func sizeValue(_ info: CameraViewerInfo) -> Double { info.cutout ? info.rect.height : info.rect.width }
    static func sizeRange(_ info: CameraViewerInfo) -> ClosedRange<Double> {
        info.cutout ? CameraDrag.cutoutHeightFractions : info.widths
    }
}

// MARK: - The blur box (R73)

enum BlurHandle: CaseIterable, Hashable {
    case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left

    var movesLeft: Bool { self == .topLeft || self == .left || self == .bottomLeft }
    var movesRight: Bool { self == .topRight || self == .right || self == .bottomRight }
    var movesTop: Bool { self == .topLeft || self == .top || self == .topRight }
    var movesBottom: Bool { self == .bottomLeft || self == .bottom || self == .bottomRight }
}

enum BlurBoxDrag {
    /// The least a box may be, in viewer points, so it can still be grabbed.
    static let minSide: CGFloat = 24

    static func position(of handle: BlurHandle, in r: CGRect) -> CGPoint {
        let x = handle.movesLeft ? r.minX : (handle.movesRight ? r.maxX : r.midX)
        let y = handle.movesTop ? r.minY : (handle.movesBottom ? r.maxY : r.midY)
        return CGPoint(x: x, y: y)
    }

    static func moved(_ r: CGRect, by t: CGSize, within bounds: CGRect) -> CGRect {
        CameraDrag.clamped(r.offsetBy(dx: t.width, dy: t.height), to: bounds)
    }

    /// Resized by one handle: the edges it owns move, the others stay; never smaller than `minSide`, never outside.
    static func resized(_ r: CGRect, handle: BlurHandle, by t: CGSize, within bounds: CGRect) -> CGRect {
        var minX = r.minX, maxX = r.maxX, minY = r.minY, maxY = r.maxY
        if handle.movesLeft { minX = min(max(r.minX + t.width, bounds.minX), maxX - minSide) }
        if handle.movesRight { maxX = max(min(r.maxX + t.width, bounds.maxX), minX + minSide) }
        if handle.movesTop { minY = min(max(r.minY + t.height, bounds.minY), maxY - minSide) }
        if handle.movesBottom { maxY = max(min(r.maxY + t.height, bounds.maxY), minY + minSide) }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
}

// MARK: - The keyboard (R74)

enum ViewerNudge {
    static func points(big: Bool) -> CGFloat { big ? 10 : 1 }

    /// A box moved one nudge (1 viewer point, 10 with Shift) in a direction (-1, 0 or 1 on each axis), kept inside
    /// `bounds` (fractions of the canvas). A Cutout does not move up or down.
    static func moved(_ r: NormRect, dx: Int, dy: Int, big: Bool, space: ViewerSpace, bounds: NormRect,
                      cutout: Bool = false) -> NormRect {
        guard !space.isEmpty else { return r }
        let step = points(big: big)
        let box = space.viewerRect(r).offsetBy(dx: CGFloat(dx) * step, dy: cutout ? 0 : CGFloat(dy) * step)
        let moved = CameraDrag.clamped(box, to: space.viewerRect(bounds))
        return space.canvasRect(moved)
    }
}
