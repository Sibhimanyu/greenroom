//
//  LayerEditRules.swift
//  Greenroom
//
//  Layers are free (docs/specs/editor-layers.md "Layers are free"): the screen and each camera of a take are layers a person
//  moves anywhere, resizes from a corner, cuts to a shape of their choice and stacks in any order. Every decision is here, pure
//  (Foundation + CoreGraphics; the tests compile this file as it is): who a box is, the shape a picture wears (the recorded
//  one stays fixed when it moves: nothing changes by itself), the stacking order, the light snapping with guide lines, the
//  corner resize that keeps the shape of the box, the one-pixel nudge, and the pre-made layouts of the take's own sources
//  (the Stage's cards, `StageLayoutRules`). The values a change is saved as are `LayerEdit` placements (`CameraChanges`);
//  `TakeEditRules.resolve` lays them over the recorded layout, so the editor's picture and the export are one drawing.
//
import CoreGraphics
import Foundation

enum LayerEditRules {

    // MARK: Who is who

    /// The box of the scene a picture box is (`SceneBox.of`). Nil for the overlays and "Me".
    static func layer(of box: ProgramLayoutSnapshot.Box) -> SceneBox? { SceneBox.of(box) }

    /// Your screen or one of your cameras, the boxes whose shape the recording decided.
    private static func isOwnLayer(_ box: ProgramLayoutSnapshot.Box) -> Bool {
        TakeEditRules.isScreen(box) || TakeComposeRules.piece(of: box) != nil
    }

    /// The standard look of a box where it was recorded: Rectangle at the canvas edge, else Rounded.
    static func standardShape(_ box: ProgramLayoutSnapshot.Box) -> LayerShape {
        ShotStandard.isFlush(unit(box.rect)) ? .rectangle : .rounded
    }

    private static func unit(_ r: LayerRect) -> UnitRect {
        let size = TakeComposeRules.programSize
        return UnitRect(x: r.x / size.width, y: r.y / size.height, w: r.width / size.width, h: r.height / size.height)
    }

    // MARK: Shapes

    /// The shape the recording gave a camera box (Circle or Cutout, only where it sat over something), judged on the RECORDED
    /// layout. Nil: the standard look. This is what used to be decided every frame from where the camera was, which is why
    /// putting a camera over the screen turned it into a cutout by itself.
    static func recordedShape(at index: Int, in layout: ProgramLayoutSnapshot) -> LayerShape? {
        let box = layout.boxes[index]
        guard let role = ShotRole(rawValue: box.role), !role.isOverlay else { return nil }
        let showsOwnCamera = TakeComposeRules.piece(of: box) != nil || (role == .sharer && box.sources.first == "ownerCamera")
        guard showsOwnCamera, let camera = RecordingCameraShape(rawValue: layout.cameraShape), camera != .rounded else { return nil }
        let behind = layout.boxes[..<index].compactMap { b -> (role: ShotRole, rect: UnitRect)? in
            guard let r = ShotRole(rawValue: b.role), !r.isOverlay else { return nil }
            return (r, unit(b.rect))
        }
        return ShotOutlineRules.isOver(role: role, rect: unit(box.rect), behind: behind) ? LayerShape(camera) : nil
    }

    /// The layout with the shape each layer was recorded in written on its box: Circle or Cutout where the recording had it, else
    /// Rounded (Rectangle for a box that touches the canvas edge, the standard look). It is fixed from here on, so where a layer
    /// sits never changes how it is cut. A box that already has a shape keeps it.
    static func withRecordedShapes(_ layout: ProgramLayoutSnapshot) -> ProgramLayoutSnapshot {
        var out = layout
        for index in out.boxes.indices where out.boxes[index].shape == nil && isOwnLayer(out.boxes[index]) {
            out.boxes[index].shape = (recordedShape(at: index, in: layout) ?? standardShape(out.boxes[index])).rawValue
        }
        return out
    }

    /// The shape a box is drawn in, for the controls: the chosen or recorded one, else Rounded when it has corners, else Rectangle.
    static func shown(_ box: ProgramLayoutSnapshot.Box) -> LayerShape {
        if let word = box.shape, let shape = LayerShape(rawValue: word) { return shape }
        return box.radius > 0 ? .rounded : .rectangle
    }

    /// The shapes a layer offers. Cutout only for a camera whose file carries the person (`TakeComposePlan.maskAvailable`).
    static func allowedShapes(_ box: SceneBox, plan: TakeComposePlan?) -> [LayerShape] {
        var all: [LayerShape] = [.rectangle, .rounded, .circle]
        if let piece = box.piece, piece.isCamera, plan?.maskAvailable.contains(piece) == true { all.append(.cutout) }
        return all
    }

    static let cutoutReason = "Cutout needs the person cut out of the background, which this camera was recorded without."

    // MARK: Stacking order

    /// The stacking number of each layer: its own choice, else its place in the recorded order (0 is the back).
    static func stacks(in layout: ProgramLayoutSnapshot, explicit: [SceneBox: Int]) -> [SceneBox: Int] {
        var out: [SceneBox: Int] = [:]
        for (index, box) in layout.boxes.enumerated() {
            guard let piece = layer(of: box), out[piece] == nil else { continue }
            out[piece] = explicit[piece] ?? index
        }
        return out
    }

    /// The boxes back to front with the chosen stacking numbers applied: layers sort by number, every other box keeps its
    /// recorded place (a stable sort by position, number for a layer).
    static func ordered(_ boxes: [ProgramLayoutSnapshot.Box], explicit: [SceneBox: Int]) -> [ProgramLayoutSnapshot.Box] {
        guard !explicit.isEmpty else { return boxes }
        let keyed = boxes.enumerated().map { index, box -> (key: Int, index: Int, box: ProgramLayoutSnapshot.Box) in
            (layer(of: box).flatMap { explicit[$0] } ?? index, index, box)
        }
        return keyed.sorted { ($0.key, $0.index) < ($1.key, $1.index) }.map(\.box)
    }

    /// The number that puts `piece` in front of every layer (or behind every one).
    static func stack(of piece: SceneBox, toFront front: Bool, among stacks: [SceneBox: Int]) -> Int {
        let others = stacks.filter { $0.key != piece }.map(\.value)
        guard let extreme = front ? others.max() : others.min() else { return stacks[piece] ?? 0 }
        return front ? extreme + 1 : extreme - 1
    }

    // MARK: What the editor shows of a layer

    struct LayerState: Equatable {
        var piece: SceneBox
        /// Fractions of the canvas, top-left origin.
        var rect: NormRect
        var shape: LayerShape
        /// Back to front, 0 first.
        var order: Int
    }

    /// The layers of a RESOLVED layout, back to front.
    static func states(in layout: ProgramLayoutSnapshot) -> [LayerState] {
        let size = TakeComposeRules.programSize
        var seen: Set<SceneBox> = []
        var out: [LayerState] = []
        for (index, box) in layout.boxes.enumerated() {
            guard let piece = layer(of: box), seen.insert(piece).inserted else { continue }
            let r = box.rect
            out.append(LayerState(piece: piece,
                                  rect: NormRect(x: r.x / size.width, y: r.y / size.height, width: r.width / size.width, height: r.height / size.height),
                                  shape: shown(box), order: index))
        }
        return out
    }

    // MARK: Moving and resizing (viewer points)

    enum Drag {
        /// How close, in viewer points, a layer's edge or middle must come to a line before it is pulled onto it.
        static let snapDistance: CGFloat = 6

        struct Result: Equatable {
            var rect: CGRect
            var guides: [SnapGuide]
        }

        /// The lines a layer may snap to: the canvas's edges and middle, and the edges and middle of every other layer.
        static func lines(canvas: CGRect, others: [CGRect]) -> (xs: [CGFloat], ys: [CGFloat]) {
            var xs: [CGFloat] = [canvas.minX, canvas.midX, canvas.maxX]
            var ys: [CGFloat] = [canvas.minY, canvas.midY, canvas.maxY]
            for o in others where o.width > 0 && o.height > 0 {
                xs += [o.minX, o.midX, o.maxX]
                ys += [o.minY, o.midY, o.maxY]
            }
            return (xs, ys)
        }

        /// The nearest line to any of `values`, within `distance`: how far to move, and the line.
        private static func pull(_ values: [CGFloat], to lines: [CGFloat], within distance: CGFloat) -> (delta: CGFloat, line: CGFloat)? {
            var best: (delta: CGFloat, line: CGFloat)?
            for v in values {
                for line in lines where abs(line - v) <= distance && (best == nil || abs(line - v) < abs(best!.delta)) {
                    best = (line - v, line)
                }
            }
            return best
        }

        /// Slides `r` to lie inside `area` (never resizes it unless it is bigger).
        static func clamped(_ r: CGRect, to area: CGRect) -> CGRect {
            let w = min(r.width, area.width), h = min(r.height, area.height)
            return CGRect(x: min(max(r.minX, area.minX), area.maxX - w), y: min(max(r.minY, area.minY), area.maxY - h), width: w, height: h)
        }

        /// A layer dragged by `t`: anywhere on the canvas, pulled onto a line only within `distance` of it (its left, middle or
        /// right edge to a vertical line; top, middle, bottom to a horizontal one), each pull shown as a guide.
        static func moved(_ r: CGRect, by t: CGSize, canvas: CGRect, others: [CGRect], snapping: Bool = true,
                          distance: CGFloat = snapDistance) -> Result {
            var out = clamped(r.offsetBy(dx: t.width, dy: t.height), to: canvas)
            guard snapping else { return Result(rect: out, guides: []) }
            let l = lines(canvas: canvas, others: others)
            var guides: [SnapGuide] = []
            if let x = pull([out.minX, out.midX, out.maxX], to: l.xs, within: distance) {
                out.origin.x += x.delta
                guides.append(SnapGuide(vertical: true, position: x.line))
            }
            if let y = pull([out.minY, out.midY, out.maxY], to: l.ys, within: distance) {
                out.origin.y += y.delta
                guides.append(SnapGuide(vertical: false, position: y.line))
            }
            return Result(rect: clamped(out, to: canvas), guides: guides)
        }

        /// A layer resized from one corner dragged by `t`: the opposite corner stays, the width over height stays `aspect`.
        /// The moving edges snap to lines like a move does. Never smaller than `minWidth`, never past the canvas.
        static func resized(_ r: CGRect, corner: ViewerCorner, by t: CGSize, aspect: Double, canvas: CGRect, others: [CGRect],
                            minWidth: CGFloat, snapping: Bool = true, distance: CGFloat = snapDistance) -> Result {
            let a = CGFloat(max(aspect, 0.05))
            let left = corner == .topLeft || corner == .bottomLeft
            let top = corner == .topLeft || corner == .topRight
            let anchor = CGPoint(x: left ? r.maxX : r.minX, y: top ? r.maxY : r.minY)
            let moving = CGPoint(x: (left ? r.minX : r.maxX) + t.width, y: (top ? r.minY : r.maxY) + t.height)
            // The farther of the two drags leads.
            let along = CGPoint(x: left ? anchor.x - moving.x : moving.x - anchor.x, y: top ? anchor.y - moving.y : moving.y - anchor.y)
            var width = max(along.x, along.y * a)
            var guides: [SnapGuide] = []
            if snapping {
                let l = lines(canvas: canvas, others: others)
                let edgeX = anchor.x + (left ? -width : width)
                let edgeY = anchor.y + (top ? -width / a : width / a)
                let px = pull([edgeX], to: l.xs, within: distance)
                let py = pull([edgeY], to: l.ys, within: distance)
                // Whichever line is nearer decides the size; its guide is the one drawn.
                let dx = px.map { abs($0.delta) } ?? .infinity, dy = py.map { abs($0.delta * a) } ?? .infinity
                if let px, dx <= dy {
                    width = abs(px.line - anchor.x)
                    guides.append(SnapGuide(vertical: true, position: px.line))
                } else if let py {
                    width = abs(py.line - anchor.y) * a
                    guides.append(SnapGuide(vertical: false, position: py.line))
                }
            }
            let room = min(left ? anchor.x - canvas.minX : canvas.maxX - anchor.x,
                           (top ? anchor.y - canvas.minY : canvas.maxY - anchor.y) * a)
            width = min(max(width, minWidth), max(minWidth, room))
            let height = width / a
            let rect = CGRect(x: left ? anchor.x - width : anchor.x, y: top ? anchor.y - height : anchor.y, width: width, height: height)
            return Result(rect: rect, guides: guides)
        }

        /// The least width a layer may have, in viewer points.
        static func minWidth(canvasWidth: CGFloat) -> CGFloat { canvasWidth * CGFloat(TakeComposeRules.minimumFraction) }
    }

    // MARK: The keyboard

    enum Nudge {
        /// Program pixels (the saved picture's own) for an arrow key, and with Shift.
        static func pixels(big: Bool) -> Double { big ? 10 : 1 }

        /// The box moved one nudge in a direction (-1, 0 or 1 on each axis), kept on the canvas.
        static func moved(_ r: NormRect, dx: Int, dy: Int, big: Bool, canvas: CGSize = TakeComposeRules.programSize) -> NormRect {
            let step = pixels(big: big)
            var out = r
            out.x = min(max(r.x + Double(dx) * step / Double(canvas.width), 0), max(0, 1 - r.width))
            out.y = min(max(r.y + Double(dy) * step / Double(canvas.height), 0), max(0, 1 - r.height))
            return out
        }
    }

    // MARK: Pre-made layouts of the take's own sources

    /// The sources a take recorded: the screen, and its cameras in order (two at most).
    static func sources(of plan: TakeComposePlan) -> StageLayoutRules.Sources {
        StageLayoutRules.Sources(screen: plan.needs.contains(.screen), cameras: cameraPieces(of: plan).map(\.rawValue))
    }

    /// The take's cameras, first slot first.
    static func cameraPieces(of plan: TakeComposePlan) -> [ComposePiece] {
        ComposePiece.cameras.filter { plan.layerPieces.contains($0) }
    }

    /// The cards of the take's layouts: the very ones the Stage console shows for the same sources.
    static func cards(of plan: TakeComposePlan, chosen: String?) -> [StageLayoutRules.Card] {
        StageLayoutRules.cards(sources(of: plan), chosen: chosen, overrides: StageLayoutRules.Overrides())
    }

    struct Placement: Equatable {
        var piece: SceneBox
        var rect: NormRect
        /// Its place in the stacking order, 0 at the back.
        var stack: Int
    }

    /// Where a card puts each layer of the take, back to front.
    static func placements(layoutID: String, plan: TakeComposePlan) -> [Placement] {
        let s = sources(of: plan)
        guard let layout = StageLayoutRules.presets(s).first(where: { $0.id == layoutID }) else { return [] }
        let cameras = cameraPieces(of: plan)
        return layout.boxes.enumerated().compactMap { index, box in
            let piece: ComposePiece
            switch box.slot {
            case .screen: piece = .screen
            case .camera(let n):
                guard cameras.indices.contains(n) else { return nil }
                piece = cameras[n]
            }
            let r = TakeComposeRules.clampedNorm(NormRect(x: box.rect.x, y: box.rect.y, width: box.rect.w, height: box.rect.h))
            return Placement(piece: .piece(piece), rect: r, stack: index)
        }
    }

    /// The set with a card's layout put on every layer at `time`, by scope: the one entry of a move for each layer.
    /// `current` is where each layer is now (a Glide would start there).
    static func applying(_ placements: [Placement], at time: Double, scope: CameraMoveScope, current: [SceneBox: NormRect],
                         in set: LayerEditSet, takeEnd: Double) -> LayerEditSet {
        var out = set
        for p in placements {
            out = CameraChanges.styling(p.piece, stack: p.stack, rect: p.rect, at: time, scope: scope, from: current[p.piece] ?? p.rect,
                                        in: out, takeEnd: takeEnd).set
        }
        return out
    }

    static let layoutsTitle = "Layout"
    static let resetTitle = "Reset"
    static let resetHelp = "Put the layers back the way this layout makes them."
}
