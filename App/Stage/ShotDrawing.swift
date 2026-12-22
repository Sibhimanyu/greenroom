//
//  ShotDrawing.swift
//  Greenroom
//
//  How a shot is drawn from the people frames, the share, the owner's layers and the Stage
//  (docs/specs/studio-recording.md, R12, R13, R20): the one drawing the program (full size, its own
//  queue) and the shot previews (1/6 size, their own queue) both use. An instance holds caches (name
//  cards, converted people frames, overlay text), so it belongs to ONE serial queue. The chat and
//  reactions overlay (R21) is drawn after the shot by `applyOverlays`.
//

import AppKit
import CoreImage
import CoreMedia
import CoreVideo
import Foundation

final class ShotDrawing {
    /// What there is to draw from, all by reference.
    struct Inputs {
        var sources: DirectorSources
        var people: [UInt32: PeopleFrame] = [:]
        var share: PeopleFrame?
        /// R148: pictures already made, used before the frames above: a meeting take's people and shared screen read back
        /// from their files.
        var pictures: [ProgramSource: CIImage] = [:]
        /// R34: Camera 2's newest fresh frame (BGRA), nil when it has none.
        var camera2: CVPixelBuffer?
        /// R49.1: how the two cameras sit in the camera picture; nil draws the one camera.
        var arrangement: CameraArrangement?
        var layers: StageLayerFrame?
        /// R54: the Projector's picture: the same scene with every picture of the owner's camera left out (a "My camera"
        /// box, the camera in the corner of Me, the owner in Everyone). Whoever builds the inputs also clears
        /// `sources.ownerCameraOn`, so boxes of the role drop out; this flag makes the rest honest (Me, name cards).
        var hidesOwnCamera = false
        /// R60: how your camera is drawn where it sits over something, the second camera's person mask (the first one's
        /// is `layers.personMask`), and the clock the held masks age by.
        var cameraShape: RecordingCameraShape = .rounded
        var camera2Mask: CVPixelBuffer?
        var now: TimeInterval = 0
        var names: [UInt32: String] = [:]
        var ownerName = "You"
        /// R83.2: the second camera's own name, for its card when it sends no picture.
        var camera2Name: String?
        /// R21: the chat and reactions to draw on top at this moment; nil when nothing shows.
        var overlay: OverlayFrame?
    }

    /// R61.5: which single camera a Record piece draws.
    private enum OneCamera { case first, second }

    private var cards: [String: CIImage] = [:]
    private var convertedCache: [UInt32: (time: CMTime, image: CIImage)] = [:]
    /// R60.2: the last good person masks (this instance's queue only).
    private var firstMaskHold = HeldValue<CVPixelBuffer>()
    private var secondMaskHold = HeldValue<CVPixelBuffer>()

    /// The picture of `shot` from `inputs`, `scale` times the program's size (1 for the program, 1/6 for a
    /// 320x180 preview): cells, picture fits and name cards are all made at that size.
    func picture(for shot: Shot, _ snap: Inputs, scale: CGFloat = 1) -> CIImage { designPicture(shot, snap, scale: scale) }

    /// R54.4: the picture the program would put in the screen slot, alone: the owner's own screen (in Stage: the
    /// presenter's video, slides or status card, cards included), else the screen someone shares in the meeting.
    /// Nil when there is none. Never a camera, never a design.
    func screenPicture(_ snap: Inputs) -> CIImage? { image(of: .ownerScreen, snap) ?? image(of: .share, snap) }

    private func image(of source: ProgramSource, _ snap: Inputs) -> CIImage? {
        switch source {
        case .stage: return mePicture(snap)
        case .person(let id): return snap.pictures[source] ?? snap.people[id].flatMap(converted)
        case .share: return snap.pictures[source] ?? snap.share.flatMap(converted)
        case .ownerCamera: return snap.hidesOwnCamera ? nil : cameraPicture(snap)
        case .camera1: return snap.hidesOwnCamera ? nil : firstCameraPicture(snap)
        case .camera2: return snap.hidesOwnCamera ? nil : secondCameraPicture(snap)
        case .ownerScreen: return snap.layers?.screen
        }
    }

    /// R60.8 (supersedes R54.3): "Me" is exactly your video channel: the camera picture (R49.1, so Two cameras shows both)
    /// filling the frame, always; it never shows the screen, even while you share. No camera (or the Projector leaving it
    /// out): a calm card with the owner's name, never black. Always the program's full size times `scale`; boxes then place
    /// it like any other picture. (Share + camera is where the screen and the corner camera are drawn.)
    private func mePicture(_ snap: Inputs, scale: CGFloat = 1) -> CIImage? {
        let size = CGSize(width: DirectorRules.programSize.width * scale, height: DirectorRules.programSize.height * scale)
        let canvas = CGRect(origin: .zero, size: size)
        let ink = PictureKit.backdrop(canvas)
        let camera = snap.hidesOwnCamera ? nil : cameraPicture(snap)
        switch MeScene.decide(camera: camera != nil) {
        case .card: return card(name: snap.ownerName, size: size)
        case .cameraFull: return camera.map { PictureKit.placeCamera($0, in: canvas).composited(over: ink) }   // R71: fill, or whole over blur
        }
    }

    /// R60: my camera over something, drawn as a Circle or a Cutout in `rect` (Core Image space), or nil when the shape
    /// is Rounded (the caller draws the standard framed picture) or the picture is not ready for it (a Cutout with no
    /// person mask yet falls back to Rounded for that frame; the last good mask is held for 0.5 s).
    private func shapedCamera(_ snap: Inputs, in rect: CGRect, scale: CGFloat, only: OneCamera? = nil) -> CIImage? {
        guard snap.cameraShape != .rounded, !snap.hidesOwnCamera else { return nil }
        let firstRaw = snap.layers?.camera.map { CIImage(cvPixelBuffer: $0) }
        let firstLook = snap.layers?.cameraLook ?? firstRaw
        let two = snap.camera2.map { CIImage(cvPixelBuffer: $0) }
        let m1 = firstMaskHold.resolve(snap.layers?.personMask, now: snap.now)
        let m2 = secondMaskHold.resolve(snap.camera2Mask, now: snap.now)
        var pieces: [CameraShapeDrawing.Piece] = []
        // R61.5: a Record piece is one camera in its own box; the picture's arrangement does not apply.
        let pane: CameraPictureRules.Pane
        switch only {
        case .first: pane = firstLook != nil ? .firstOnly : .noCamera
        case .second: pane = two != nil ? .secondOnly : .noCamera
        case nil: pane = CameraPictureRules.pane(arrangement: snap.arrangement, firstHasPicture: firstLook != nil, secondHasPicture: two != nil)
        }
        switch pane {
        case .noCamera: return nil
        case .firstOnly: pieces = [.init(look: firstLook!, raw: firstRaw ?? firstLook!, mask: m1)]
        case .both: pieces = [.init(look: firstLook!, raw: firstRaw ?? firstLook!, mask: m1), .init(look: two!, raw: two!, mask: m2)]
        case .secondOnly: pieces = [.init(look: two!, raw: two!, mask: m2)]
        }
        let shape = CameraShapeRules.effective(chosen: snap.cameraShape, over: true, masksReady: pieces.allSatisfy { $0.mask != nil })
        let canvas = CGRect(x: 0, y: 0, width: DirectorRules.programSize.width * scale, height: DirectorRules.programSize.height * scale)
        return CameraShapeDrawing.draw(shape, pieces: pieces, in: rect, canvas: canvas, scale: scale)
    }

    /// R49.1: "My camera": the one camera picture. One camera (or Auto-switch, which the Stage already cuts) is the
    /// camera with its look (Blur or an Image behind you, when the look has one); Two is a 16:9 picture of both in the
    /// chosen arrangement. A second camera with no fresh frame leaves the first alone.
    private func cameraPicture(_ snap: Inputs) -> CIImage? {
        let first = snap.layers?.cameraLook ?? snap.layers?.camera.map { CIImage(cvPixelBuffer: $0) }
        let two = snap.camera2.map { CIImage(cvPixelBuffer: $0) }
        // R57.2: one pure decision (never black: no picture at all is nil here and the caller draws the card).
        switch CameraPictureRules.pane(arrangement: snap.arrangement, firstHasPicture: first != nil, secondHasPicture: two != nil) {
        case .noCamera: return nil
        case .firstOnly: return first
        case .both(let arrangement):
            return CameraPictureDrawing.twoCameras(first: first, second: two!, arrangement: arrangement, size: DirectorRules.programSize)
        case .secondOnly:
            return CameraPictureDrawing.twoCameras(first: nil, second: two!, arrangement: snap.arrangement ?? .sideBySide, size: DirectorRules.programSize)
        }
    }

    /// R61.1: Camera 1 alone, with its look, whatever the camera picture's arrangement is.
    private func firstCameraPicture(_ snap: Inputs) -> CIImage? {
        snap.layers?.cameraLook ?? snap.layers?.camera.map { CIImage(cvPixelBuffer: $0) }
    }

    /// R61.1: Camera 2 alone; nil without a fresh frame (the box then shows its card).
    private func secondCameraPicture(_ snap: Inputs) -> CIImage? {
        snap.camera2.map { CIImage(cvPixelBuffer: $0) }
    }

    /// A people frame as a drawable picture. Core Image cannot read planar I420, so it is converted
    /// once per arriving frame (cached by who and when), not once per program tick.
    private func converted(_ frame: PeopleFrame) -> CIImage? {
        let key = frame.isShare ? UInt32.max : frame.userID
        if let hit = convertedCache[key], hit.time == frame.hostTime { return hit.image }
        guard let bgra = I420Conversion.bgra(from: frame.pixelBuffer) else { return nil }
        let image = CIImage(cvPixelBuffer: bgra)
        if convertedCache.count > 24 { convertedCache.removeAll() }
        convertedCache[key] = (frame.hostTime, image)
        return image
    }

    private func name(of source: ProgramSource, _ snap: Inputs) -> String {
        switch source {
        case .person(let id): return snap.names[id] ?? "Participant"
        case .share: return "No share"
        case .ownerCamera, .camera1: return snap.ownerName
        case .camera2: return CameraPictureRules.secondCardName(snap.camera2Name)
        case .ownerScreen: return "No screen"
        case .stage: return ""
        }
    }

    // MARK: Name cards (R13.2)

    /// R71: the flat Ink card with the name (`PictureKit.card`), cached per name and size.
    private func card(name: String, size: CGSize, note: String? = nil) -> CIImage {
        let key = "\(name)|\(note ?? "")|\(Int(size.width))x\(Int(size.height))"
        if let hit = cards[key] { return hit }
        let image = PictureKit.card(name: name, size: size, note: note)
        if cards.count > 24 { cards.removeAll() }
        cards[key] = image
        return image
    }

    // MARK: Overlays (R21)

    // MARK: Shot designs (R33)

    /// A shot design: the canvas background, then each box that has something to show, back to front, each with its
    /// own fit, rounding, border and name chip. The program and every preview go through here, so what the editor
    /// shows is what records. Chat and Reactions boxes are drawn after, by `applyOverlays`.
    private func designPicture(_ shot: Shot, _ snap: Inputs, scale: CGFloat) -> CIImage {
        picture(of: ShotDesignRules.resolve(shot, snap.sources), snap, scale: scale)
    }

    /// Boxes whose pictures are already decided, drawn: what the program does after resolving a design, and what composing a
    /// take does with the sources the take recorded (R148.8: never worked out again from who speaks).
    func picture(of resolved: ResolvedShot, _ snap: Inputs, scale: CGFloat = 1) -> CIImage {
        let outputSize = CGSize(width: DirectorRules.programSize.width * scale, height: DirectorRules.programSize.height * scale)
        let canvas = CGRect(origin: .zero, size: outputSize)
        var out = PictureKit.backdrop(canvas)   // R71: Ink, whatever the design records
        for (index, box) in resolved.boxes.enumerated() where !box.role.isOverlay {
            // R60.4: my camera (a My camera box, or my camera as the sharer's in the corner) over a box behind it.
            // R61.5: a Record camera piece is shaped only over the screen (not over the other camera).
            // R84: the one question the arranger's outlines ask too (`ShotOutlineRules`).
            // R115.6: whether it wears the chosen shape is that rule's too, not a copy of it here.
            // The editor's layers: a person chose this picture's shape, so the recorded shape and "over something" do not apply.
            let chosen = box.layerShape
            let wearsShape = chosen == nil && ShotOutlineRules.wearsShape(boxAt: index, in: resolved, shape: snap.cameraShape)
            let cells: [(source: ProgramSource, rect: CGRect)] = box.role == .everyoneGrid
                ? DirectorRules.gridCells(of: box.sources, in: box.rect).map { ($0.source, $0.rect) }
                : box.sources.prefix(1).map { ($0, box.rect) }
            for cell in cells {
                var rect = CGRect(x: cell.rect.minX * scale, y: outputSize.height - cell.rect.maxY * scale,
                                  width: cell.rect.width * scale, height: cell.rect.height * scale)
                let isCamera = cell.source == .camera1 || cell.source == .camera2 || cell.source == .ownerCamera
                if let chosen, isCamera, chosen == .circle || chosen == .cutout {
                    var forThis = snap
                    forThis.cameraShape = chosen == .circle ? .circle : .cutout
                    if let shaped = shapedCamera(forThis, in: rect, scale: scale,
                                                 only: box.role.isRecordPiece ? (cell.source == .camera1 ? .first : .second) : nil) {
                        out = shaped.composited(over: out)
                        continue
                    }
                }
                // A circle is the box's own circle (the shorter side), for any picture; a camera that could not be shaped
                // this frame (no person mask yet) is drawn the same way.
                let circle = chosen == .circle
                if circle, let square = CameraShapeRules.circleRects(in: rect, count: 1).first { rect = square }
                if wearsShape,
                   let shaped = shapedCamera(snap, in: rect, scale: scale,
                                             only: box.role.isRecordPiece ? (cell.source == .camera1 ? .first : .second) : nil) {
                    out = shaped.composited(over: out)
                    continue
                }
                var drawn: CIImage
                if let source = image(of: cell.source, snap) {
                    // R55: a picture of another shape (an upright phone in a wide box) is shown whole, never cut off.
                    let isScreen = cell.source == .share || cell.source == .ownerScreen
                    drawn = isScreen ? PictureKit.placeScreen(source, in: rect)   // R61.9
                                     : PictureKit.placeCamera(source, in: rect, wantsFill: box.fit == .fill)
                } else {
                    // R83.2: the second camera's card says why (its name, "Not sending a picture").
                    drawn = card(name: name(of: cell.source, snap), size: rect.size,
                                 note: cell.source == .camera2 ? CameraPictureRules.cardNote : nil)
                        .transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY))
                }
                let radius = circle ? rect.width / 2 : CGFloat(box.radius) * min(rect.width, rect.height) / 2
                if radius > 0.5 || box.border || circle { drawn = PictureKit.framed(drawn, in: rect, canvasHeight: outputSize.height, radius: radius, border: box.border || circle) }
                if box.nameChip, let text = chipName(of: cell.source, snap) {
                    drawn = chip(name: text, in: rect, scale: scale).composited(over: drawn)
                }
                out = drawn.composited(over: out)
            }
        }
        return out.cropped(to: canvas)
    }

    /// The name on a box's chip: a person's, or yours; a screen has none.
    private func chipName(of source: ProgramSource, _ snap: Inputs) -> String? {
        switch source {
        case .person, .ownerCamera: return name(of: source, snap)
        default: return nil
        }
    }

    /// A small dark plate with the name at the foot of `rect` (white text, hairline: the overlays' look).
    private func chip(name: String, in rect: CGRect, scale: CGFloat) -> CIImage {
        let key = "chip|\(name)|\(scale)"
        let plate: CIImage
        if let hit = cards[key] { plate = hit } else {
            plate = Self.drawChip(name: name, scale: scale)
            if cards.count > 24 { cards.removeAll() }
            cards[key] = plate
        }
        let pad = 10 * scale
        let e = plate.extent
        let x = rect.minX + pad
        let y = rect.minY + pad
        // Never wider than the box.
        guard e.width + 2 * pad <= rect.width else {
            let k = max(0.2, (rect.width - 2 * pad) / e.width)
            return plate.transformed(by: CGAffineTransform(scaleX: k, y: k).concatenating(CGAffineTransform(translationX: x, y: y)))
        }
        return plate.transformed(by: CGAffineTransform(translationX: x - e.minX, y: y - e.minY))
    }

    private static func drawChip(name: String, scale: CGFloat) -> CIImage {
        let font = NSFont.systemFont(ofSize: 26 * scale, weight: .semibold)
        let text = NSAttributedString(string: name, attributes: [.font: font, .foregroundColor: NSColor.white])
        let size = text.size()
        let padX = 14 * scale, padY = 7 * scale
        let width = max(Int(ceil(size.width + 2 * padX)), 2), height = max(Int(ceil(size.height + 2 * padY)), 2)
        guard let cg = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                 space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return CIImage(color: .clear).cropped(to: CGRect(x: 0, y: 0, width: 2, height: 2))
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: false)
        let box = NSRect(x: 0, y: 0, width: width, height: height)
        let path = NSBezierPath(roundedRect: box.insetBy(dx: 0.5, dy: 0.5), xRadius: CGFloat(height) / 2, yRadius: CGFloat(height) / 2)
        NSColor.black.withAlphaComponent(OverlayRules.Metrics.plateAlpha).setFill(); path.fill()
        NSColor.white.withAlphaComponent(0.18).setStroke(); path.lineWidth = max(1, scale * 1.5); path.stroke()
        text.draw(at: NSPoint(x: padX, y: padY))
        NSGraphicsContext.restoreGraphicsState()
        return cg.makeImage().map { CIImage(cgImage: $0) } ?? CIImage(color: .clear).cropped(to: box)
    }

    private let overlayDrawing = OverlayDrawing()

    /// R33: a design's Chat / Reactions boxes.
    static func overlayRegions(_ shot: Shot, _ sources: DirectorSources) -> OverlayRegions {
        let r = ShotDesignRules.overlayRegions(shot, sources)
        return OverlayRegions(chat: r.chat, reactions: r.reactions)
    }

    /// The chat and reactions over `base`, after the shot (and its cross-fade) is drawn, so the program, the
    /// meeting (when it takes the program) and the preview tiles all carry them (R21.4, R21.5). See `OverlayDrawing`.
    func applyOverlays(to base: CIImage, _ frame: OverlayFrame?, scale: CGFloat = 1, shot: Shot? = nil,
                       sources: DirectorSources? = nil) -> CIImage {
        guard let frame, let shot, let sources else { return overlayDrawing.apply(to: base, frame, scale: scale) }
        let regions = Self.overlayRegions(shot, sources)
        return overlayDrawing.apply(to: base, frame.effective(regions: regions), scale: scale, regions: regions)
    }
}
