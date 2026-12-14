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
        /// R21: the chat and reactions to draw on top at this moment; nil when nothing shows.
        var overlay: OverlayFrame?
        /// R64.3: false when a take is composed from its layers (Edit mode): the live Follow me crop is not the take's.
        var followsCameras = true
    }

    /// R61.5: which single camera a Record piece draws.
    private enum OneCamera { case first, second }

    private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    private var cards: [String: CIImage] = [:]
    private var convertedCache: [UInt32: (time: CMTime, image: CIImage)] = [:]
    /// R60.2: the last good person masks (this instance's queue only).
    private var firstMaskHold = HeldValue<CVPixelBuffer>()
    private var secondMaskHold = HeldValue<CVPixelBuffer>()

    /// The picture of `shot` from `inputs`, `scale` times the program's size (1 for the program, 1/6 for a
    /// 320x180 preview): cells, picture fits and name cards are all made at that size.
    func picture(for shot: Shot, _ snap: Inputs, scale: CGFloat = 1) -> CIImage {
        if case .design(let design) = shot { return designPicture(design, snap, scale: scale) }
        let outputSize = CGSize(width: DirectorRules.programSize.width * scale, height: DirectorRules.programSize.height * scale)
        let canvas = CGRect(origin: .zero, size: outputSize)
        var out = CIImage(color: CIColor(red: StageFrame.ink.red, green: StageFrame.ink.green, blue: StageFrame.ink.blue,
                                         colorSpace: sRGB)!).cropped(to: canvas)
        let isShareShot: Bool = { if case .shareAndCamera = shot { return true } else { return false } }()
        for (index, cell) in DirectorRules.layout(for: shot, sources: snap.sources).enumerated() {
            // The layout is top-left origin, Core Image bottom-left.
            let rect = CGRect(x: cell.rect.minX * scale, y: outputSize.height - cell.rect.maxY * scale,
                              width: cell.rect.width * scale, height: cell.rect.height * scale)
            // R13.2: no picture shows the name card, never black.
            let drawn: CIImage
            if let source = image(of: cell.source, snap) {
                drawn = Self.screenOrFit(source, of: cell.source, in: rect)
            } else {
                drawn = card(name: name(of: cell.source, snap), size: rect.size)
                    .transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY))
            }
            // R32.3: the corner camera is a rounded, thinly framed picture, so it reads apart from the share.
            if isShareShot, index > 0 {
                if case .ownerCamera = cell.source, let shaped = shapedCamera(snap, in: rect, scale: scale) {
                    out = shaped.composited(over: out)   // R60.8: my camera in the corner takes the chosen shape
                } else {
                    out = Self.framed(drawn, in: rect, scale: scale).composited(over: out)
                }
            } else {
                out = drawn.composited(over: out)
            }
        }
        return out.cropped(to: canvas)
    }

    private func image(of source: ProgramSource, _ snap: Inputs) -> CIImage? {
        switch source {
        case .stage: return mePicture(snap)
        case .person(let id): return snap.people[id].flatMap(converted)
        case .share: return snap.share.flatMap(converted)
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
        let ink = CIImage(color: CIColor(red: StageFrame.ink.red, green: StageFrame.ink.green, blue: StageFrame.ink.blue,
                                         colorSpace: sRGB)!).cropped(to: canvas)
        let camera = snap.hidesOwnCamera ? nil : cameraPicture(snap)
        switch MeScene.decide(camera: camera != nil) {
        case .card: return card(name: snap.ownerName, size: size)
        case .cameraFull: return camera.map { Self.fit($0, in: canvas).composited(over: ink) }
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

    /// A program-space rectangle as a fraction of the canvas.
    private static func unit(_ r: CGRect) -> UnitRect {
        let p = DirectorRules.programSize
        return UnitRect(x: r.minX / p.width, y: r.minY / p.height, w: r.width / p.width, h: r.height / p.height)
    }

    /// R49.1: "My camera": the one camera picture. One camera (or Auto-switch, which the Stage already cuts) is the
    /// camera with its look (Blur or an Image behind you, when the look has one); Two is a 16:9 picture of both in the
    /// chosen arrangement. A second camera with no fresh frame leaves the first alone.
    private func cameraPicture(_ snap: Inputs) -> CIImage? {
        // R59.2: each camera cut to its person when its Follow me is on (the same crop Zoom gets).
        let first = (snap.layers?.cameraLook ?? snap.layers?.camera.map { CIImage(cvPixelBuffer: $0) })
            .map { follow($0, snap, buffer: snap.layers?.camera, slot: .first) }
        let two = snap.camera2.map { follow(CIImage(cvPixelBuffer: $0), snap, buffer: $0, slot: .second) }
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

    /// R61.1: Camera 1 alone, with its look and its Follow me crop (R59.2), whatever the camera picture's arrangement is.
    private func firstCameraPicture(_ snap: Inputs) -> CIImage? {
        let first = snap.layers?.cameraLook ?? snap.layers?.camera.map { CIImage(cvPixelBuffer: $0) }
        return first.map { follow($0, snap, buffer: snap.layers?.camera, slot: .first) }
    }

    /// R59.2 / R64.3: the camera's Follow me crop, unless the inputs are a take composed from its layers.
    private func follow(_ image: CIImage, _ snap: Inputs, buffer: CVPixelBuffer?, slot: FollowMeHub.Slot) -> CIImage {
        snap.followsCameras ? FollowMeHub.shared.follow(image, buffer: buffer, slot: slot) : image
    }

    /// R61.1: Camera 2 alone (its Follow me crop applied); nil without a fresh frame (the box then shows its card).
    private func secondCameraPicture(_ snap: Inputs) -> CIImage? {
        snap.camera2.map { follow(CIImage(cvPixelBuffer: $0), snap, buffer: $0, slot: .second) }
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
        case .camera2: return "Camera 2"
        case .ownerScreen: return "No screen"
        case .stage: return ""
        }
    }

    /// `image` clipped to a rounded rectangle at `rect` with a thin light border (R32.3), sized for `scale`.
    private static func framed(_ image: CIImage, in rect: CGRect, scale: CGFloat) -> CIImage {
        framed(image, in: rect, scale: scale, radius: max(2, 14 * scale), border: true)
    }

    /// `image` clipped to `rect` with the corner `radius` (points of this picture) and, when `border`, a thin light line.
    static func framed(_ image: CIImage, in rect: CGRect, scale: CGFloat, radius: CGFloat, border showsBorder: Bool) -> CIImage {
        let line = max(1, 3 * scale)
        let width = max(Int(rect.width.rounded(.up)), 1), height = max(Int(rect.height.rounded(.up)), 1)
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        func layer(draw: (CGContext, CGRect) -> Void) -> CIImage? {
            guard let cg = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            draw(cg, CGRect(x: 0, y: 0, width: width, height: height))
            return cg.makeImage().map { CIImage(cgImage: $0).transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY)) }
        }
        let mask = layer { cg, box in
            cg.setFillColor(CGColor(gray: 1, alpha: 1))
            cg.addPath(CGPath(roundedRect: box, cornerWidth: radius, cornerHeight: radius, transform: nil)); cg.fillPath()
        }
        guard let mask else { return image }
        let clipped = radius > 0.5
            ? image.applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: mask])
            : image
        guard showsBorder, let border = layer(draw: { cg, box in
            cg.setStrokeColor(CGColor(gray: 1, alpha: 0.85)); cg.setLineWidth(line)
            cg.addPath(CGPath(roundedRect: box.insetBy(dx: line / 2, dy: line / 2), cornerWidth: radius, cornerHeight: radius,
                              transform: nil)); cg.strokePath()
        }) else { return clipped }
        return border.composited(over: clipped)
    }

    /// R61.9: a screen fills close shapes and sits over its own blur otherwise; anything else keeps the plain fit.
    private static func screenOrFit(_ image: CIImage, of source: ProgramSource, in rect: CGRect) -> CIImage {
        guard source == .share || source == .ownerScreen else { return fit(image, in: rect) }
        switch PictureFitRules.screenWay(source: image.extent.size, box: rect.size) {
        case .fill: return fill(image, in: rect)
        default: return fitOverBlur(image, in: rect)
        }
    }

    /// Aspect-fill `image` over `rect`, centred, cropped to it.
    static func fill(_ image: CIImage, in rect: CGRect) -> CIImage {
        let e = image.extent
        guard e.width > 0, e.height > 0 else { return image }
        let scale = max(rect.width / e.width, rect.height / e.height)
        let w = e.width * scale, h = e.height * scale
        let t = CGAffineTransform(translationX: -e.minX, y: -e.minY)
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: rect.minX + (rect.width - w) / 2, y: rect.minY + (rect.height - h) / 2))
        return image.transformed(by: t).cropped(to: rect)
    }

    /// R55: the whole picture, centred, over a blurred and darkened fill of itself, so an upright phone in a wide box
    /// is never cropped and never sits on flat bars.
    static func fitOverBlur(_ image: CIImage, in rect: CGRect) -> CIImage {
        let behind = fill(image, in: rect).clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: max(rect.width, rect.height) / 40])
            .applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: -0.18, kCIInputSaturationKey: 0.8])
            .cropped(to: rect)
        return fit(image, in: rect).composited(over: behind).cropped(to: rect)
    }

    /// Aspect-fit `image` inside `rect`, centred, clipped to it.
    static func fit(_ image: CIImage, in rect: CGRect) -> CIImage {
        let e = image.extent
        guard e.width > 0, e.height > 0 else { return image }
        let scale = min(rect.width / e.width, rect.height / e.height)
        let w = e.width * scale, h = e.height * scale
        let t = CGAffineTransform(translationX: -e.minX, y: -e.minY)
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: rect.minX + (rect.width - w) / 2, y: rect.minY + (rect.height - h) / 2))
        return image.transformed(by: t).cropped(to: rect)
    }

    // MARK: Name cards (R13.2)

    /// A dark plate with the name, from the DESIGN.md neutrals only (`--ink`, white, the
    /// plate lightened by white at low alpha), like `AudioOnlyCard`. Cached per name and size.
    private func card(name: String, size: CGSize) -> CIImage {
        let key = "\(name)|\(Int(size.width))x\(Int(size.height))"
        if let hit = cards[key] { return hit }
        let image = Self.drawCard(name: name, size: size)
        if cards.count > 24 { cards.removeAll() }
        cards[key] = image
        return image
    }

    private static func drawCard(name: String, size: CGSize) -> CIImage {
        let width = max(Int(size.width), 1), height = max(Int(size.height), 1)
        guard let cg = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                 space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            return CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size))
        }
        let graphics = NSGraphicsContext(cgContext: cg, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSColor(srgbRed: StageFrame.ink.red, green: StageFrame.ink.green, blue: StageFrame.ink.blue, alpha: 1).setFill()
        NSRect(origin: .zero, size: size).fill()
        NSColor.white.withAlphaComponent(0.08).setFill()
        let inset = min(size.width, size.height) * 0.04
        NSBezierPath(roundedRect: NSRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset),
                     xRadius: inset, yRadius: inset).fill()

        let fontSize = max(14, min(size.height * 0.09, size.width * 0.08))
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byTruncatingTail
        let text = NSAttributedString(string: name, attributes: [
            .font: NSFont.systemFont(ofSize: fontSize, weight: .semibold),
            .foregroundColor: NSColor.white,
            .paragraphStyle: paragraph,
        ])
        let box = NSRect(x: inset * 2, y: (size.height - fontSize * 1.4) / 2, width: size.width - inset * 4, height: fontSize * 1.4)
        text.draw(in: box)
        guard let made = cg.makeImage() else { return CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size)) }
        return CIImage(cgImage: made)
    }

    // MARK: Overlays (R21)

    // MARK: Shot designs (R33)

    /// A shot design: the canvas background, then each box that has something to show, back to front, each with its
    /// own fit, rounding, border and name chip. The program and every preview go through here, so what the editor
    /// shows is what records. Chat and Reactions boxes are drawn after, by `applyOverlays`.
    private func designPicture(_ design: ShotDesign, _ snap: Inputs, scale: CGFloat) -> CIImage {
        let outputSize = CGSize(width: DirectorRules.programSize.width * scale, height: DirectorRules.programSize.height * scale)
        let canvas = CGRect(origin: .zero, size: outputSize)
        let resolved = ShotDesignRules.resolve(design, snap.sources)
        var out = background(resolved.background, snap, canvas: canvas)
        for (index, box) in resolved.boxes.enumerated() where !box.role.isOverlay {
            // R60.4: my camera (a My camera box, or my camera as the sharer's in the corner) over a box behind it.
            // R61.5: a Record camera piece is shaped only over the screen (not over the other camera).
            let behind = resolved.boxes[..<index].filter { box.role.isRecordPiece ? $0.role == .share : !$0.role.isOverlay }.map { Self.unit($0.rect) }
            let boxUnit = Self.unit(box.rect)
            let overSomething = CameraShapeRules.isOver(boxUnit, behind: behind)
            let cells: [(source: ProgramSource, rect: CGRect)] = box.role == .everyoneGrid
                ? DirectorRules.gridCells(of: box.sources, in: box.rect).map { ($0.source, $0.rect) }
                : box.sources.prefix(1).map { ($0, box.rect) }
            for cell in cells {
                let rect = CGRect(x: cell.rect.minX * scale, y: outputSize.height - cell.rect.maxY * scale,
                                  width: cell.rect.width * scale, height: cell.rect.height * scale)
                if overSomething, box.role == .myCamera || box.role == .sharer, case .ownerCamera = cell.source,
                   let shaped = shapedCamera(snap, in: rect, scale: scale) {
                    out = shaped.composited(over: out)
                    continue
                }
                if overSomething, box.role.isRecordPiece, cell.source == .camera1 || cell.source == .camera2,
                   let shaped = shapedCamera(snap, in: rect, scale: scale, only: cell.source == .camera1 ? .first : .second) {
                    out = shaped.composited(over: out)
                    continue
                }
                var drawn: CIImage
                if let source = image(of: cell.source, snap) {
                    // R55: a picture of another shape (an upright phone in a wide box) is shown whole, never cut off.
                    let isScreen = cell.source == .share || cell.source == .ownerScreen
                    switch isScreen ? PictureFitRules.screenWay(source: source.extent.size, box: rect.size)   // R61.9
                                    : PictureFitRules.way(source: source.extent.size, box: rect.size, wantsFill: box.fit == .fill) {
                    case .fill: drawn = Self.fill(source, in: rect)
                    case .fit: drawn = Self.fit(source, in: rect)
                    case .fitOverBlur: drawn = Self.fitOverBlur(source, in: rect)
                    }
                } else {
                    drawn = card(name: name(of: cell.source, snap), size: rect.size)
                        .transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY))
                }
                let radius = CGFloat(box.radius) * min(rect.width, rect.height) / 2
                if radius > 0.5 || box.border { drawn = Self.framed(drawn, in: rect, scale: scale, radius: radius, border: box.border) }
                if box.nameChip, let text = chipName(of: cell.source, snap) {
                    drawn = chip(name: text, in: rect, scale: scale).composited(over: drawn)
                }
                out = drawn.composited(over: out)
            }
        }
        return out.cropped(to: canvas)
    }

    private func background(_ b: ShotBackground, _ snap: Inputs, canvas: CGRect) -> CIImage {
        let c = b.colour.rgb
        let colour = CIImage(color: CIColor(red: c.red, green: c.green, blue: c.blue, colorSpace: sRGB)!).cropped(to: canvas)
        guard b.kind == .blurOfShare else { return colour }
        let source = snap.share.flatMap(converted) ?? snap.layers?.screen
        guard let source else { return colour }
        let filled = Self.fill(source, in: canvas)
        let blurred = filled.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 40 * canvas.width / DirectorRules.programSize.width])
            .cropped(to: canvas)
        // A little of the backdrop colour over it, so boxes on top read clearly.
        return CIImage(color: CIColor(red: c.red, green: c.green, blue: c.blue, alpha: 0.35, colorSpace: sRGB)!).cropped(to: canvas)
            .composited(over: blurred)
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

    /// The chat and reactions over `base`, after the shot (and its cross-fade) is drawn, so the program, the
    /// meeting (when it takes the program) and the preview tiles all carry them (R21.4, R21.5). See `OverlayDrawing`.
    func applyOverlays(to base: CIImage, _ frame: OverlayFrame?, scale: CGFloat = 1, shot: Shot? = nil,
                       sources: DirectorSources? = nil) -> CIImage {
        var regions = OverlayRegions()
        if let shot, let sources {
            let r = ShotDesignRules.overlayRegions(shot, sources)
            regions = OverlayRegions(chat: r.chat, reactions: r.reactions)   // R33: a design's Chat / Reactions boxes
        }
        return overlayDrawing.apply(to: base, frame, scale: scale, regions: regions)
    }
}
