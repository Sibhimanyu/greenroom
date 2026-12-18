//
//  TakeComposer.swift
//  Greenroom
//
//  One drawer (docs/specs/studio-recording.md R62, R64.3): draws a take's frame from its layers with the program's own drawing,
//  `ShotDrawing` for the boxes and `OverlayDrawing` (through `OverlayBurnIn.Painter`) for the chat and reactions, following the
//  take's layout timeline over time, with the per-take arrangement and its timed edits (`TakeEditRules`) laid over it. The camera look (Blur or an
//  Image behind the person) is applied once here, on the camera layer, with its person mask. The pictures come from
//  `LayerVideoCompositor` (`LayerInstruction.Kind.program`): this file turns the decoded layer frames into one picture.
//
//  Time here is the take's own: seconds from its first picture, pauses removed (the layout timeline's clock).
//
import AVFoundation
import CoreImage
import CoreVideo
import Foundation

// MARK: The drawer

final class TakeComposer: @unchecked Sendable, TakeFrameDrawing {
    /// The decoded layer frames of one output frame.
    struct Frame {
        var screen: CIImage?
        var camera1: CVPixelBuffer?
        var mask1: CVPixelBuffer?
        var camera2: CVPixelBuffer?
        var mask2: CVPixelBuffer?
    }

    let source: TakeComposeSource
    let arrangement: TakeArrangement
    private let drawing = ShotDrawing()
    private let scenes: LayerSceneIndex
    private let overlays: OverlayBurnIn.Painter?
    /// The cameras whose person mask is decoded: where the take's own shot or look needs it, and where a person chose Cutout.
    private let wantsMask: Set<ComposePiece>

    init(source: TakeComposeSource, arrangement: TakeArrangement) {
        self.source = source
        self.arrangement = arrangement
        var wanted = source.plan.maskedCameras
        for edit in arrangement.edits.edits where edit.kind == .cameraPlacement && edit.shape == LayerShape.cutout.rawValue
            && source.plan.maskAvailable.contains(edit.target) {
            wanted.insert(edit.target)
        }
        self.wantsMask = wanted
        self.scenes = LayerSceneIndex(events: source.document.events)
        self.overlays = OverlayBurnIn.make(timeline: source.timeline, edits: source.removed)?.painter()
    }

    // MARK: Decoding the layer frames

    func requiredTracks(_ ids: TakeTrackIDs) -> [CMPersistentTrackID] { ids.required(wantedMasks: wantsMask) }

    /// A layer frame's values as they are (the writers tagged the files BT.709 over the picture's own values).
    private static func picture(_ buffer: CVPixelBuffer) -> CIImage {
        CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()])
    }

    private static func untagged(_ buffer: CVPixelBuffer) -> CVPixelBuffer {
        for key in [kCVImageBufferColorPrimariesKey, kCVImageBufferTransferFunctionKey, kCVImageBufferYCbCrMatrixKey, kCVImageBufferICCProfileKey] {
            CVBufferRemoveAttachment(buffer, key)
        }
        return buffer
    }

    /// The camera's colour picture and, when the take means its mask to be used, its mask as one grey plane.
    private static func camera(_ key: String, masked: Bool, _ request: AVAsynchronousVideoCompositionRequest,
                               _ ids: TakeTrackIDs) -> (colour: CVPixelBuffer?, mask: CVPixelBuffer?) {
        guard let id = ids.ids[key], let frame = request.sourceFrame(byTrackID: id) else { return (nil, nil) }
        if let maskID = ids.ids[key + ".mask"] {
            let grey = masked ? request.sourceFrame(byTrackID: maskID).flatMap(LayerAlphaSplit.plane(fromGrey:)) : nil
            return (untagged(frame), grey)
        }
        guard masked, let parts = LayerAlphaSplit.split(frame) else { return (untagged(frame), nil) }
        return (parts.colour, parts.alpha)
    }

    /// `TakeFrameDrawing`: the decoded layer frames of one output frame, drawn at the take's time `t`.
    func drawFrame(from request: AVAsynchronousVideoCompositionRequest, ids: TakeTrackIDs, at t: Double) -> CIImage {
        let decoded = ExportProbe.time("frames (fetch + alpha split)") { frame(from: request, ids: ids) }
        return picture(at: t, decoded)
    }

    func frame(from request: AVAsynchronousVideoCompositionRequest, ids: TakeTrackIDs) -> Frame {
        var out = Frame()
        out.screen = ids.ids[TakeLayerKind.screen.rawValue].flatMap { request.sourceFrame(byTrackID: $0) }.map(Self.picture)
        let one = Self.camera("camera1", masked: wantsMask.contains(.camera1), request, ids)
        out.camera1 = one.colour; out.mask1 = one.mask
        let two = Self.camera("camera2", masked: wantsMask.contains(.camera2), request, ids)
        out.camera2 = two.colour; out.mask2 = two.mask
        return out
    }

    // MARK: Drawing

    /// The take's picture at `t`, in the program's 1920 x 1080 space (Core Image, bottom-left origin).
    /// Not thread-safe: one queue draws (the compositor holds `LayerRecipe.renderLock`).
    func picture(at t: Double, _ f: Frame) -> CIImage {
        let size = TakeComposeRules.programSize
        // The recorded layout with the arrangement and the timed edits over it (the one engine: `TakeEditRules`).
        guard let edited = ExportProbe.time("layout + edits", { TakeEditRules.frame(at: t, timeline: source.timeline, arrangement: arrangement) }) else {
            return CIImage(color: .black).cropped(to: CGRect(origin: .zero, size: size))
        }
        let layout = edited.layout
        // The screen at its place in its own file (it may have been resized during the take).
        var screen = f.screen
        if let whole = screen, let plate = scenes.scene(forFrameAt: t)?.plateRect,
           let crop = LayerPlateCrop.cropRect(plateRect: plate, plateSize: whole.extent.size) {
            let part = whole.cropped(to: crop)
            screen = part.transformed(by: CGAffineTransform(translationX: -part.extent.minX, y: -part.extent.minY))
        }
        // Zoom and blur on the screen layer only, before it is placed: the camera is drawn over it afterwards (R13, R14).
        if let picture = screen, !edited.screen.isEmpty, let box = TakeEditRules.screenBox(in: layout)?.rect {
            screen = ScreenEditsDrawing.apply(edited.screen, to: picture,
                                              box: CGRect(x: box.x, y: box.y, width: box.width, height: box.height), canvas: size)
        }
        // The look, once, on the camera layer with its mask (R64.3).
        var look: CIImage?
        if let raw = f.camera1 {
            let mode = TakeComposeRules.look(recorded: layout.look, override: arrangement.look,
                                             hasMask: source.plan.maskedCameras.contains(.camera1))
            if mode != "Normal", let background = CameraBackground(rawValue: mode) {
                let image = background == .image
                    ? CameraBackgroundLibrary.image(for: arrangement.lookImage ?? layout.lookImage ?? "") : nil
                look = CameraEffects.apply(Self.picture(raw), maskImage: f.mask1.map { CIImage(cvPixelBuffer: $0) },
                                           mode: background, background: image)
            }
        }
        // Follow person: Camera 1 cropped to the person, in the shape of its box. The look was applied to the whole picture
        // first, so the crop is of the finished picture; the person mask is of the whole picture, so a Cutout falls back to
        // Rounded for the stretch (the drawing's own rule for a missing mask).
        var personMask = f.mask1
        if let crop = edited.cameraCrops[.camera1], let raw = f.camera1,
           let box = layout.boxes.first(where: { LayerEditRules.layer(of: $0) == .camera1 }) {
            let whole = look ?? Self.picture(raw)
            look = FollowCropDrawing.apply(crop, to: whole, boxSize: CGSize(width: box.rect.width, height: box.rect.height),
                                           circle: box.shape == LayerShape.circle.rawValue)
            personMask = nil
        }
        let layers = StageLayerFrame(time: .zero, screen: screen, screenSeq: 0, marks: nil, camera: f.camera1, cameraPTS: nil,
                                     mask: nil, scene: Self.neutralScene, cameraLook: look, personMask: personMask,
                                     camera2: f.camera2, camera2Mask: f.mask2)
        let sources = DirectorSources(people: [], ownerCameraOn: f.camera1 != nil, ownerScreenOn: screen != nil, shareOn: false,
                                      speaker: nil, recent: [], sharer: nil, chatOn: false, reactionsOn: false,
                                      camera2On: f.camera2 != nil)
        let inputs = ShotDrawing.Inputs(sources: sources, camera2: f.camera2, layers: layers,
                                        // Every shape is a box's own (`LayerEditRules`): where a camera sits changes nothing.
                                        cameraShape: .rounded,
                                        camera2Mask: f.mask2, now: t, ownerName: "You")
        let drawn = ExportProbe.time("shot drawing") { drawing.picture(for: .design(Self.design(from: layout)), inputs) }
        return ExportProbe.time("overlays") { overlays?.draw(over: drawn, at: t) ?? drawn }
    }

    /// The layout snapshot as a shot design: its picture boxes (the overlay boxes are drawn by the overlay painter from the
    /// timeline's regions), back to front, with the recorded backdrop.
    static func design(from layout: ProgramLayoutSnapshot) -> ShotDesign {
        let size = TakeComposeRules.programSize
        var boxes: [ShotBox] = []
        for (index, b) in layout.boxes.enumerated() {
            guard let role = ShotRole(rawValue: b.role), !role.isOverlay else { continue }
            var box = ShotBox(id: "b\(index)", role: role,
                              rect: UnitRect(x: b.rect.x / size.width, y: b.rect.y / size.height,
                                             w: b.rect.width / size.width, h: b.rect.height / size.height),
                              radius: b.radius, border: b.border, fit: ShotFit(rawValue: b.fit), nameChip: b.nameChip)
            // R71: whatever the take recorded, it is redrawn in the one standard look; then the shape a person chose.
            box = ShotStandard.normalized(box)
            if let shape = b.shape.flatMap(LayerShape.init(rawValue:)) {
                box.layerShape = shape
                switch shape {
                case .rectangle: box.radius = 0; box.border = false
                case .rounded: box.radius = ShotStandard.radius; box.border = true
                case .circle, .cutout: break
                }
            }
            boxes.append(box)
        }
        var design = ShotDesign(id: "take", name: layout.shot, boxes: boxes)
        // The order is the stacking order a person chose (`LayerEditRules.ordered`), not the role layers' own.
        design.background = ShotStandard.background
        return design
    }

    /// `StageLayerFrame` wants a scene; the program's drawing of boxes does not read it.
    private static let neutralScene = LayerScene(
        shape: "", cameraShape: "", presenceBox: LayerPresenceBox(widthFraction: 0, rightInset: 0, bottomInset: 0,
                                                                  cutoutHeightFraction: 0, cutoutRightInset: 0),
        showsContent: true, showsCamera: true, mirrorsCamera: false, contentIsWholeDisplay: false, removal: "", background: "Normal",
        backgroundImage: "", liveSlot: 0, fade: nil, contentRect: nil, cameraRect: nil, plateRect: nil, screenSourceSize: nil,
        cameraSourceSize: nil, cameraSourceRect: nil, whiteboardMode: false, marksPresent: false, alpha: "none")
}
