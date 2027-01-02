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

extension FaceTile.Colour {
    var cg: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: 1) }
}

final class ShotDrawing {
    /// A room picture by its key, for an own layout\u{2019}s picture part (the app sets it; nil draws a quiet tile).
    static var roomPicture: ((String) -> CIImage?)?

    /// What there is to draw from, all by reference.
    struct Inputs {
        var sources: DirectorSources
        /// The size of the picture drawn, for an audience page of another shape; nil: the program's.
        var canvas: CGSize?
        /// A room\u{2019}s chat and question cards, for an own layout\u{2019}s parts; nil draws none.
        var panels: ((RoomPanelKind, CGSize, String) -> CIImage?)? = nil
        /// Example cards, in the layout editor\u{2019}s own picture alone: with nil no example of anything is drawn.
        var examples: ((RoomPanelKind, CGSize) -> CIImage?)? = nil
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
        /// A room\u{2019}s name, on an audience layout\u{2019}s empty screen.
        var roomName = ""
        /// R21: the chat and reactions to draw on top at this moment; nil when nothing shows.
        var overlay: OverlayFrame?
    }

    /// R61.5: which single camera a Record piece draws.
    private enum OneCamera { case first, second }

    private var cards: [String: CIImage] = [:]
    /// A room\u{2019}s tiles, names and corner masks: made once, not once a frame.
    private var pieces: [String: CIImage] = [:]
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

    /// A room's camera-off tile stands for this source: no picture of theirs is drawn, not even a last frame.
    private func face(of source: ProgramSource, _ snap: Inputs) -> FaceTile? {
        switch source {
        case .person(let id): return snap.sources.faces[id]
        case .ownerCamera, .camera1, .stage: return snap.sources.faces[SpeakerDwell.owner]
        case .share, .camera2, .ownerScreen: return nil
        }
    }

    private func image(of source: ProgramSource, _ snap: Inputs) -> CIImage? {
        if face(of: source, snap) != nil { return nil }
        switch source {
        case .stage: return mePicture(snap)
        case .person(RoomSecondTile.id): return snap.hidesOwnCamera ? nil : secondCameraPicture(snap)
        case .person(let id): return snap.pictures[source] ?? snap.people[id].flatMap(converted)
        case .share: return snap.pictures[source] ?? snap.share.flatMap(converted)
        case .ownerCamera: return snap.hidesOwnCamera || snap.sources.keepsOwnerPlace ? nil : cameraPicture(snap)
        case .camera1: return snap.hidesOwnCamera ? nil : firstCameraPicture(snap)
        case .camera2: return snap.hidesOwnCamera ? nil : secondCameraPicture(snap)
        case .ownerScreen: return snap.pictures[source] ?? sharedScreen(snap)
        }
    }

    /// A room's guests and recording see what is drawn on the shared screen, stretched over it as the Stage does.
    private func sharedScreen(_ snap: Inputs) -> CIImage? {
        guard let screen = snap.layers?.screen else { return nil }
        guard snap.sources.look != nil, let marks = snap.layers?.marks,
              marks.extent.width > 0, marks.extent.height > 0 else { return screen }
        let to = screen.extent
        let placed = marks.transformed(by: CGAffineTransform(translationX: -marks.extent.minX, y: -marks.extent.minY))
            .transformed(by: CGAffineTransform(scaleX: to.width / marks.extent.width, y: to.height / marks.extent.height))
            .transformed(by: CGAffineTransform(translationX: to.minX, y: to.minY))
        return placed.composited(over: screen).cropped(to: to)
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
        let firstRaw = snap.layers?.camera?.forCutoutShape()
        let firstLook = snap.layers?.picture?.image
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
        let size = snap.canvas ?? DirectorRules.programSize
        let canvas = CGRect(x: 0, y: 0, width: size.width * scale, height: size.height * scale)
        // A room's cutout keeps the whole head; everywhere else it is drawn as before.
        return CameraShapeDrawing.draw(shape, pieces: pieces, in: rect, canvas: canvas, scale: scale,
                                       wholeHeight: snap.sources.look != nil)
    }

    /// R49.1: "My camera": the one camera picture. One camera (or Auto-switch, which the Stage already cuts) is the
    /// camera with its look (Blur or an Image behind you, when the look has one); Two is a 16:9 picture of both in the
    /// chosen arrangement. A second camera with no fresh frame leaves the first alone.
    private func cameraPicture(_ snap: Inputs) -> CIImage? {
        let first = snap.layers?.picture?.image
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
        snap.layers?.picture?.image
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

    private func card(_ face: FaceTile, size: CGSize) -> CIImage {
        let c = face.colour
        return piece("face|\(face.initials)|\(c.red),\(c.green),\(c.blue)|\(Int(size.width))x\(Int(size.height))") {
            PictureKit.face(initials: face.initials, fill: c.cg, ink: face.ink.cg, size: size)
        }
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
        let size = snap.canvas ?? DirectorRules.programSize
        let outputSize = CGSize(width: size.width * scale, height: size.height * scale)
        let canvas = CGRect(origin: .zero, size: outputSize)
        let look = snap.sources.look
        // R71: Ink, whatever the design records. A room's ground is its sand, or its layout's own.
        var out = look.map { PictureKit.plate(resolved.ground ?? $0.ground, canvas) } ?? PictureKit.backdrop(canvas)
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
            if let look, box.sources.isEmpty, box.more > 0 {   // the column's own tile for those without one
                let rect = Self.flipped(box.rect, scale, outputSize)
                let tile = card(FaceTile(initials: "+\(box.more)", colour: look.deep, ink: look.ink), size: rect.size)
                    .transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY))
                out = Self.faded(rounded(tile, in: rect, radius: CGFloat(box.radius) * min(rect.width, rect.height) / 2),
                                 box.opacity).composited(over: out)
            }
            if let look, box.sources.isEmpty, box.picture != nil || box.label != nil {
                let place = Self.flipped(box.rect, scale, outputSize)
                var tile = ownTile(box, in: place, snap, look, scale: scale)
                // A white card on a layout's white ground is given an edge. One with nothing to say draws nothing.
                if resolved.ground == RoomGround.colour(RoomGround.white.word), box.picture.flatMap(RoomPanelKind.init(key:)) != nil
                    || box.picture == RoomPlaceholder.chat.key || box.picture == RoomPlaceholder.question.key,
                   !tile.extent.isEmpty {
                    tile = cardEdge(place, radius: CGFloat(box.radius) * min(place.width, place.height) / 2, look.deep, scale: scale)
                        .composited(over: tile)
                }
                out = Self.faded(tile, box.opacity).composited(over: out)
            }
            for cell in cells {
                var rect = CGRect(x: cell.rect.minX * scale, y: outputSize.height - cell.rect.maxY * scale,
                                  width: cell.rect.width * scale, height: cell.rect.height * scale)
                let isCamera = cell.source == .camera1 || cell.source == .camera2 || cell.source == .ownerCamera
                if let chosen, isCamera, chosen == .circle || chosen == .cutout, face(of: cell.source, snap) == nil {
                    var forThis = snap
                    forThis.cameraShape = chosen == .circle ? .circle : .cutout
                    if let shaped = shapedCamera(forThis, in: rect, scale: scale,
                                                 only: box.role.isRecordPiece ? (cell.source == .camera1 ? .first : .second) : nil) {
                        out = (look == nil ? shaped : Self.faded(shaped, box.opacity)).composited(over: out)
                        continue
                    }
                }
                // A circle is the box's own circle (the shorter side), for any picture; a camera that could not be shaped
                // this frame (no person mask yet) is drawn the same way.
                let circle = chosen == .circle
                if circle, let square = CameraShapeRules.circleRects(in: rect, count: 1).first { rect = square }
                if let look {
                    // A moving tile is made at the size it is going to and scaled into where it is now.
                    let sized = box.sizedAs.map {
                        CGRect(x: 0, y: 0, width: $0.width * scale, height: $0.height * scale)
                    } ?? rect
                    let rounding = circle ? sized.width / 2 : CGFloat(box.radius) * min(sized.width, sized.height) / 2
                    var tile = roomTile(cell.source, box, in: sized, rounding: rounding, snap, look, scale: scale)
                    if box.edge > 0, !RoomStageLook.isScreen(cell.source) {
                        let c = look.talking
                        let line = piece("edge|\(sized.width)x\(sized.height)|\(rounding)|\(c.red)") {
                            PictureKit.edge(sized.size, radius: rounding, width: RoomStageLook.talkingEdge * scale, colour: c.cg)
                        }
                        tile = Self.faded(line.transformed(by: CGAffineTransform(translationX: sized.minX, y: sized.minY)), box.edge)
                            .composited(over: tile)
                    }
                    if box.sizedAs != nil, sized.width > 0, sized.height > 0 {
                        // One scale for both directions: nothing is stretched.
                        let by = min(rect.width / sized.width, rect.height / sized.height)
                        tile = tile.transformed(by: CGAffineTransform(scaleX: by, y: by))
                            .transformed(by: CGAffineTransform(translationX: rect.midX - sized.midX * by, y: rect.midY - sized.midY * by))
                    }
                    out = Self.faded(tile, box.opacity).composited(over: out)
                    continue
                }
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
                } else if let face = face(of: cell.source, snap) {
                    drawn = card(face, size: rect.size).transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY))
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

    // MARK: A room's tiles (`RoomStageLook`)

    private func cardEdge(_ place: CGRect, radius: CGFloat, _ c: FaceTile.Colour, scale: CGFloat) -> CIImage {
        piece("card-edge|\(place.width)x\(place.height)|\(radius)") {
            PictureKit.edge(place.size, radius: radius, width: 3 * scale, colour: c.cg)
        }.transformed(by: CGAffineTransform(translationX: place.minX, y: place.minY))
    }

    private static func flipped(_ rect: CGRect, _ scale: CGFloat, _ output: CGSize) -> CGRect {
        CGRect(x: rect.minX * scale, y: output.height - rect.maxY * scale, width: rect.width * scale, height: rect.height * scale)
    }

    private static func faded(_ image: CIImage, _ opacity: Double) -> CIImage {
        opacity >= 1 ? image : image.applyingFilter("CIColorMatrix",
                                                    parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(max(opacity, 0)))])
    }

    /// One rounded tile: the picture, or the person's colour and initials, with their name when the box asks for it.
    /// A screen keeps its own shape on the sand.
    private func roomTile(_ source: ProgramSource, _ box: ResolvedBox, in place: CGRect, rounding: CGFloat, _ snap: Inputs,
                          _ look: RoomLook, scale: CGFloat) -> CIImage {
        let screen = RoomStageLook.isScreen(source)
        var rect = place
        var drawn: CIImage
        let who = Self.roomName(source, snap, look)   // your own name, not "You": others watch this
        // An own layout\u{2019}s Fill or Whole. Ready-made tiles fill with people and show the screen whole, as their fit says.
        let whole = box.fit == .fit && source != .stage
        if let picture = image(of: source, snap) {
            if screen, box.fit == .fit, picture.extent.width > 0, picture.extent.height > 0 {
                let fit = min(rect.width / picture.extent.width, rect.height / picture.extent.height)
                let size = CGSize(width: (picture.extent.width * fit).rounded(), height: (picture.extent.height * fit).rounded())
                rect = CGRect(x: (place.midX - size.width / 2).rounded(), y: (place.midY - size.height / 2).rounded(),
                              width: size.width, height: size.height)
                drawn = PictureKit.fill(picture, in: rect)
            } else if screen {
                drawn = PictureKit.fill(picture, in: rect)
            } else {
                drawn = PictureKit.placeCamera(picture, in: rect, wantsFill: !whole)
            }
        } else {
            let tile = face(of: source, snap)
                ?? FaceTile(initials: screen ? "" : FaceTile.initials(who), colour: look.deep, ink: look.ink)
            drawn = card(tile, size: rect.size).transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY))
        }
        if rounding > 0.5 { drawn = rounded(drawn, in: rect, radius: rounding) }
        if box.nameChip, !screen {
            drawn = pill(who, at: .zero, of: rect, ink: look.ink, scale: scale).composited(over: drawn)
        }
        if box.more > 0, !screen {
            drawn = pill("+\(box.more)", at: CGPoint(x: 1, y: 0), of: rect, ink: look.ink, scale: scale).composited(over: drawn)
        }
        return drawn
    }

    /// An own layout\u{2019}s picture, or in the editor the quiet tile with the name of what is not here.
    func ownTile(_ box: ResolvedBox, in rect: CGRect, _ snap: Inputs, _ look: RoomLook, scale: CGFloat) -> CIImage {
        if let hold = box.picture.flatMap(RoomPlaceholder.init(key:)) { return placeholder(hold, box, in: rect, snap) }
        if let key = box.picture, key.hasPrefix("example:") {
            return snap.examples == nil ? CIImage.empty() : example(String(key.dropFirst(8)), box, in: rect, look, scale: scale)
        }
        var drawn: CIImage
        var picture: CIImage?
        let panel = box.picture.flatMap(RoomPanelKind.init(key:))
        if let panel {
            // Made at the size it is going to, in program pixels, so a moving tile is not drawn again each frame.
            let size = box.sizedAs ?? box.rect.size
            var art = snap.panels?(panel, size, look.owner)
            // Nothing real yet: the editor shows an example made the same way, and says so.
            let isExample = art == nil && box.label != nil
            // The example is made shorter, so its pill has the card\u{2019}s top to itself.
            var strip: CGFloat = 0
            if isExample {
                let pillStrip = (RoomStageLook.pillHeight + RoomStageLook.pillInset) * min(1, max(0.6, size.width / 420))
                art = snap.examples?(panel, CGSize(width: size.width, height: size.height - pillStrip))
                if art != nil { strip = pillStrip * scale } else { art = snap.examples?(panel, size) }
            }
            if let art, !art.extent.isEmpty {
                drawn = PictureKit.fill(art, in: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height - strip))
                if strip > 0 { drawn = drawn.composited(over: CIImage(color: CIColor.white).cropped(to: rect)) }
                let radius = CGFloat(box.radius) * min(rect.width, rect.height) / 2
                if radius > 0.5 { drawn = rounded(drawn, in: rect, radius: radius) }
                guard isExample, let words = box.label else { return drawn }
                return pill(words, at: .zero, of: rect, ink: look.ink, scale: scale, top: true).composited(over: drawn)
            }
            // Nothing to say: not there in the recording, a named tile in the editor.
            if box.label == nil { return CIImage.empty() }
        } else if let key = box.picture {
            if let held = pieces["room|\(key)"] { picture = held }
            else if let made = Self.roomPicture?(key) { picture = made; pieces["room|\(key)"] = made }
        }
        let quiet = card(FaceTile(initials: "", colour: look.deep, ink: look.ink), size: rect.size)
            .transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY))
        if picture == nil, let hold = box.standIn.flatMap(RoomPlaceholder.init(key:)) {
            return placeholder(hold, box, in: rect, snap)
        }
        if let picture, picture.extent.width > 0, picture.extent.height > 0 {
            if box.fit == .fit {
                let fit = min(rect.width / picture.extent.width, rect.height / picture.extent.height)
                let size = CGSize(width: (picture.extent.width * fit).rounded(), height: (picture.extent.height * fit).rounded())
                let inner = CGRect(x: (rect.midX - size.width / 2).rounded(), y: (rect.midY - size.height / 2).rounded(),
                                   width: size.width, height: size.height)
                let radius = CGFloat(box.radius) * min(inner.width, inner.height) / 2
                drawn = PictureKit.fill(picture, in: inner)
                return radius > 0.5 ? rounded(drawn, in: inner, radius: radius) : drawn
            }
            drawn = PictureKit.fill(picture, in: rect)
        } else if panel == nil, box.picture != nil {
            // A picture that is not on this Mac keeps its place.
            let size = CGSize(width: rect.width.rounded(), height: rect.height.rounded())
            drawn = piece("missing|\(Int(size.width))x\(Int(size.height))") {
                RoomPlaceholderArt.missingPicture(size: size).map { CIImage(cgImage: $0) } ?? .empty()
            }.transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY))
        } else {
            drawn = quiet
        }
        var radius = CGFloat(box.radius) * min(rect.width, rect.height) / 2
        if box.layerShape == .circle, let square = CameraShapeRules.circleRects(in: rect, count: 1).first {
            drawn = drawn.cropped(to: square)
            radius = square.width / 2
            drawn = rounded(drawn, in: square, radius: radius)
        } else if radius > 0.5 {
            drawn = rounded(drawn, in: rect, radius: radius)
        }
        if let label = box.label {
            drawn = pill(label, at: .zero, of: rect, ink: look.ink, scale: scale).composited(over: drawn)
        }
        return drawn
    }

    /// An audience layout\u{2019}s empty part, drawn once for its size and words.
    private func placeholder(_ kind: RoomPlaceholder, _ box: ResolvedBox, in rect: CGRect, _ snap: Inputs) -> CIImage {
        let bare = box.layerShape == .cutout
        let dark = bare && box.label != nil
        var place = rect
        if box.layerShape == .circle, let square = CameraShapeRules.circleRects(in: rect, count: 1).first { place = square }
        let size = CGSize(width: place.width.rounded(), height: place.height.rounded())
        var drawn = piece("hold|\(kind.rawValue)|\(snap.roomName)|\(Int(size.width))x\(Int(size.height))|\(bare)|\(dark)|\(box.label == "sand")") {
            RoomPlaceholderArt.image(kind, room: snap.roomName, size: size, bare: bare, dark: dark,
                                     onSand: box.label == "sand").map { CIImage(cgImage: $0) } ?? .empty()
        }.transformed(by: CGAffineTransform(translationX: place.minX, y: place.minY))
        let radius = box.layerShape == .circle ? place.width / 2 : CGFloat(box.radius) * min(place.width, place.height) / 2
        if radius > 0.5, !bare { drawn = rounded(drawn, in: place, radius: radius) }
        return drawn
    }

    // MARK: The editor\u{2019}s examples

    /// Invented people for an empty part: their names, and the rooms\u{2019} person colours.
    private static let examplePeople: [(name: String, colour: FaceTile.Colour)] = [
        ("Priya Nair", .init(red: 0xEB / 255, green: 0xC1 / 255, blue: 0x83 / 255)),
        ("Arun Das", .init(red: 0xE9 / 255, green: 0xA9 / 255, blue: 0x8B / 255)),
        ("Meera Iyer", .init(red: 0xDC / 255, green: 0xC9 / 255, blue: 0xA7 / 255)),
        ("Sam Lee", .init(red: 0xF1 / 255, green: 0xDB / 255, blue: 0xAB / 255)),
    ]

    /// What a part will show, drawn as the real thing is, with a pill in its top left that says it is an example.
    private func example(_ key: String, _ box: ResolvedBox, in rect: CGRect, _ look: RoomLook, scale: CGFloat) -> CIImage {
        let square = box.radius == 0
        /// A face tile with its name, as `roomTile` has a person with the camera off.
        func person(_ index: Int, in place: CGRect, circle: Bool) -> CIImage {
            let someone = Self.examplePeople[index % Self.examplePeople.count]
            let tile = circle ? CameraShapeRules.circleRects(in: place, count: 1).first ?? place : place
            var drawn = card(FaceTile(initials: FaceTile.initials(someone.name), colour: someone.colour, ink: look.ink),
                             size: tile.size).transformed(by: CGAffineTransform(translationX: tile.minX, y: tile.minY))
            let side = min(tile.width, tile.height)
            let rounding = circle ? tile.width / 2 : square ? 0 : CGFloat(RoomStageLook.radius(of: CGRect(
                x: 0, y: 0, width: tile.width / scale, height: tile.height / scale))) * side / 2
            if rounding > 0.5 { drawn = rounded(drawn, in: tile, radius: rounding) }
            return pill(someone.name, at: .zero, of: tile, ink: look.ink, scale: scale).composited(over: drawn)
        }
        /// Whoever is talking: a figure with no name of its own, and who it will be.
        func anyone(_ index: Int, in place: CGRect, circle: Bool) -> CIImage {
            let tile = circle ? CameraShapeRules.circleRects(in: place, count: 1).first ?? place : place
            var drawn = card(FaceTile(initials: "", colour: Self.examplePeople[index].colour, ink: look.ink), size: tile.size)
            let figure = piece("figure|\(Int(tile.width))x\(Int(tile.height))") { Self.figure(tile.size, look.ink) ?? .empty() }
            drawn = figure.composited(over: drawn)
            drawn = drawn.transformed(by: CGAffineTransform(translationX: tile.minX, y: tile.minY))
            let rounding = circle ? tile.width / 2 : CGFloat(box.radius) * min(tile.width, tile.height) / 2
            if rounding > 0.5 { drawn = rounded(drawn, in: tile, radius: rounding) }
            return pill(index == 0 ? "Whoever is talking" : "Whoever talked before", at: .zero, of: tile, ink: look.ink,
                        scale: scale).composited(over: drawn)
        }
        var drawn: CIImage
        // The pill sits on what is drawn, which may be narrower than the part.
        var on = rect
        switch key {
        case "screen":
            let page = Self.exampleSlide
            var place = rect
            if box.fit == .fit {
                let fit = min(rect.width / page.extent.width, rect.height / page.extent.height)
                let size = CGSize(width: (page.extent.width * fit).rounded(), height: (page.extent.height * fit).rounded())
                place = CGRect(x: (rect.midX - size.width / 2).rounded(), y: (rect.midY - size.height / 2).rounded(),
                               width: size.width, height: size.height)
            }
            if box.layerShape == .circle, let round = CameraShapeRules.circleRects(in: place, count: 1).first { place = round }
            drawn = PictureKit.fill(page, in: place)
            on = place
            let radius = box.layerShape == .circle ? place.width / 2 : CGFloat(box.radius) * min(place.width, place.height) / 2
            if radius > 0.5 { drawn = rounded(drawn, in: place, radius: radius) }
        case "people":
            drawn = CIImage.empty()
            for (index, cell) in RoomStageLook.grid(Self.examplePeople.count, in: box.rect).enumerated() {
                let place = CGRect(x: rect.minX + (cell.minX - box.rect.minX) * scale,
                                   y: rect.maxY - (cell.maxY - box.rect.minY) * scale,
                                   width: cell.width * scale, height: cell.height * scale)
                drawn = person(index, in: place, circle: false).composited(over: drawn)
                if index == 0 { on = place }
            }
        default:
            drawn = anyone(key.hasSuffix("1") ? 1 : 0, in: rect, circle: box.layerShape == .circle)
            if box.layerShape == .circle, let round = CameraShapeRules.circleRects(in: rect, count: 1).first { on = round }
        }
        guard let words = box.label else { return drawn }
        return pill(words, at: .zero, of: on, ink: look.ink, scale: scale, top: true).composited(over: drawn)
    }

    /// Head and shoulders at the foot of a tile of this size.
    private static func figure(_ size: CGSize, _ ink: FaceTile.Colour) -> CIImage? {
        let width = Int(size.width.rounded(.up)), height = Int(size.height.rounded(.up))
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let page = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        page.setFillColor(CGColor(srgbRed: ink.red, green: ink.green, blue: ink.blue, alpha: 0.3))
        let side = min(size.width, size.height), middle = size.width / 2
        page.fillEllipse(in: CGRect(x: middle - side * 0.16, y: side * 0.46, width: side * 0.32, height: side * 0.32))
        page.fillEllipse(in: CGRect(x: middle - side * 0.33, y: -side * 0.42, width: side * 0.66, height: side * 0.82))
        return page.makeImage().map { CIImage(cgImage: $0) }
    }

    /// A plain slide: a white page, a title bar and a few lines, in the rooms\u{2019} tokens.
    private static let exampleSlide: CIImage = {
        let size = CGSize(width: 1600, height: 1000)
        func colour(_ hex: Int) -> CIColor {
            CIColor(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255)
        }
        /// `top` from the top of the page.
        func bar(_ x: CGFloat, _ top: CGFloat, _ width: CGFloat, _ height: CGFloat, _ hex: Int) -> CIImage {
            CIImage(color: colour(hex)).cropped(to: CGRect(x: x, y: size.height - top - height, width: width, height: height))
        }
        var page = bar(0, 0, size.width, size.height, 0xFFFFFF)
        let bars = [bar(0, 0, size.width, 200, 0xE8E1D5), bar(120, 76, 720, 56, 0x0E2416)]
            + [(320, 1180), (440, 980), (560, 1240), (680, 760)].flatMap { top, width in
                [bar(120, CGFloat(top), 32, 32, 0xCDBFA6), bar(190, CGFloat(top), CGFloat(width), 32, 0xDCC9A7)]
            }
        for one in bars { page = one.composited(over: page) }
        return page
    }()

    private func piece(_ key: String, _ make: () -> CIImage) -> CIImage {
        if let hit = pieces[key] { return hit }
        let made = make()
        if pieces.count > 96 { pieces.removeAll() }
        pieces[key] = made
        return made
    }

    private func rounded(_ image: CIImage, in rect: CGRect, radius: CGFloat) -> CIImage {
        let mask = piece("mask|\(rect.width)x\(rect.height)|\(radius)") { PictureKit.mask(rect.size, radius: radius) }
        return image.applyingFilter("CISourceInCompositing", parameters: [
            kCIInputBackgroundImageKey: mask.transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY))])
    }

    private static func roomName(_ source: ProgramSource, _ snap: Inputs, _ look: RoomLook) -> String {
        switch source {
        case .person(let id): return snap.names[id] ?? "Guest"
        case .ownerCamera, .camera1, .stage: return look.owner
        case .camera2: return CameraPictureRules.secondCardName(snap.camera2Name)
        case .share, .ownerScreen: return ""
        }
    }

    /// The small dark pill at the foot of a tile, on the left (x 0) or the right (x 1); smaller on a small tile.
    private func pill(_ words: String, at corner: CGPoint, of rect: CGRect, ink: FaceTile.Colour, scale: CGFloat,
                      top: Bool = false) -> CIImage {
        let inset = RoomStageLook.pillInset * scale
        let small = min(1, max(0.6, rect.width / (420 * scale)))
        let widest = ((rect.width - 2 * inset) / small).rounded(.down)
        let plate = piece("pill|\(words)|\(Int(widest))|\(scale)") {
            PictureKit.pill(words, widest: widest, ink: ink.cg, scale: scale)
        }
        let sized = plate.transformed(by: CGAffineTransform(scaleX: small, y: small))
        let x = corner.x == 0 ? rect.minX + inset * small : rect.maxX - inset * small - sized.extent.width
        let y = top ? rect.maxY - inset * small - sized.extent.height : rect.minY + inset * small
        return sized.transformed(by: CGAffineTransform(translationX: x - sized.extent.minX, y: y - sized.extent.minY))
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
        ShotDesignRules.overlayRegions(shot, sources)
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
