//
//  TakeComposer.swift
//  Greenroom
//
//  One drawer (docs/specs/studio-recording.md R62, R64.3): draws a take's frame from its layers with the program's own drawing,
//  `ShotDrawing` for the boxes and `OverlayDrawing` (through `OverlayBurnIn.Painter`) for the chat and reactions, following the
//  take's layout timeline over time, with the per-take arrangement and its timed edits (`TakeEditRules`) laid over it. The camera look (Blur or an
//  Image behind the person) is applied once here, on the camera layer, with its person mask. The pictures come from
//  `LayerVideoCompositor` (`LayerInstruction.Kind.program`): this file turns the decoded layer frames into one picture.
//  A box draws the sources the take recorded for it. A meeting take (R148) also has a file per other person and one for the
//  shared screen; this file cuts them to where their picture sits and says which of them a stretch of the take reads.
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
        /// R148: the meeting's picture files as decoded, bars and all.
        var people: [UInt32: CIImage] = [:]
        var share: CIImage?
    }

    let source: TakeComposeSource
    let arrangement: TakeArrangement
    private let drawing = ShotDrawing()
    private let scenes: LayerSceneIndex
    private let overlays: OverlayBurnIn.Painter?
    /// The cameras whose person mask is decoded: where the take's own shot or look needs it, and where a person chose Cutout.
    private let wantsMask: Set<ComposePiece>
    /// R148: who was there when, their names, and where each picture sits in its file.
    private let presence: MeetingPresence
    /// The recording times at which the meeting's tracks to decode may change (`TakeFrameDrawing`), worked out once.
    private(set) var trackChanges: [Double] = []

    init(source: TakeComposeSource, arrangement: TakeArrangement) {
        self.source = source
        self.arrangement = arrangement
        var wanted = source.plan.maskedCameras
        for edit in arrangement.edits.edits where edit.kind == .cameraPlacement && edit.shape == LayerShape.cutout.rawValue {
            if let piece = edit.target.piece, source.plan.maskAvailable.contains(piece) { wanted.insert(piece) }
        }
        self.wantsMask = wanted
        self.scenes = LayerSceneIndex(events: source.document.events)
        self.presence = MeetingPresence(events: source.plan.meeting ? source.document.events : [])
        self.overlays = OverlayBurnIn.make(timeline: source.timeline, edits: source.removed,
                                            reactions: ReactionLogStore.load(for: source.take), take: source.take)?.painter()
        if source.plan.meeting {
            let layouts = source.timeline.entries.filter { $0.layout != nil }.map(\.t)
            let edits = arrangement.edits.edits.flatMap { [$0.start, $0.end] }.filter { $0 < LayerEdit.untilTheEnd }
            let people = presence.changes.map { max(0, $0 - LayerSceneIndex.frameSlack) }
            self.trackChanges = Set(layouts + edits + people).sorted()
        }
    }

    /// The take's own copy of the picture it was made with; a take from before there was one uses today's. Draw queue.
    private func lookPicture(_ key: String) -> CIImage? {
        if let held = lookPictures[key] { return held }
        let found = TakeLookCopy.image(key, in: LayerStore.folder(for: source.take)) ?? CameraBackgroundLibrary.image(for: key)
        if let found { lookPictures[key] = found }
        return found
    }
    private var lookPictures: [String: CIImage] = [:]

    // MARK: Decoding the layer frames

    /// Without a time: everything the take could ever read.
    func requiredTracks(_ ids: TakeTrackIDs) -> [CMPersistentTrackID] {
        ids.required(wantedMasks: wantsMask, pictures: Set(source.files.map(\.key)))
    }

    /// The boxes in force anywhere in the stretch say which of the meeting's files are read: a person or the share, only
    /// while they are there.
    func requiredTracks(_ ids: TakeTrackIDs, from: Double, to: Double) -> [CMPersistentTrackID] {
        var pictures: Set<String> = []
        for t in [from + 0.000001] + trackChanges.filter({ $0 > from && $0 <= to }) {
            guard let frame = TakeEditRules.frame(at: t, timeline: source.timeline, arrangement: arrangement) else { continue }
            for word in frame.layout.boxes.flatMap(\.sources) {
                if word == "share" {
                    if sharing(at: t) != nil { pictures.insert(TakeMeetingTrack.shareWord) }
                } else if let id = TakeMeetingTrack.personID(word), person(id, at: t) != nil {
                    pictures.insert(TakeMeetingTrack.key(person: id))
                } else if word == "ownerCamera" {
                    // R148.11: you, put in a box of a take that never drew you: the spare camera file is read here.
                    pictures.formUnion([TakeLayerKind.camera1.rawValue, TakeLayerKind.camera1.rawValue + ".mask"])
                }
            }
        }
        return ids.required(wantedMasks: wantsMask, pictures: pictures)
    }

    // MARK: The meeting's pictures

    /// The picture's place in its file at `t`; nil while they are not there, or past where a short file stopped.
    private func span(_ span: MeetingPresence.Span?, of track: TakeMeetingTrack?, at t: Double) -> MeetingPresence.Span? {
        guard let track, t <= (track.until ?? .infinity) else { return nil }
        return span
    }
    private func person(_ id: UInt32, at t: Double) -> MeetingPresence.Span? {
        span(presence.person(id, at: t + LayerSceneIndex.frameSlack), of: source.plan.people.first { $0.id == id }, at: t)
    }
    private func sharing(at t: Double) -> MeetingPresence.Span? {
        span(presence.sharing(at: t + LayerSceneIndex.frameSlack), of: source.plan.share, at: t)
    }

    /// The bars cut off a file's picture, so it is fitted into a box as the live one was.
    private static func cut(_ image: CIImage, to rect: LayerRect?) -> CIImage {
        guard let rect, let crop = LayerPlateCrop.cropRect(plateRect: rect, plateSize: image.extent.size) else { return image }
        let part = image.cropped(to: crop)
        return part.transformed(by: CGAffineTransform(translationX: -part.extent.minX, y: -part.extent.minY))
    }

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
        // Only the tracks this stretch asked for have a frame.
        func meeting(_ key: String) -> CIImage? {
            ids.ids[key].flatMap { request.sourceFrame(byTrackID: $0) }.map { Self.picture(Self.untagged($0)) }
        }
        for track in source.plan.people {
            if let id = track.id, let image = meeting(track.key) { out.people[id] = image }
        }
        out.share = meeting(TakeMeetingTrack.shareWord)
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
        // Zoom and blur on a screen only, before it is placed: the camera is drawn over it afterwards (R13, R14). Yours and
        // the one someone else shared alike, each through the box that shows it.
        func edits(_ picture: CIImage, in box: ProgramLayoutSnapshot.Box?) -> CIImage {
            guard !edited.screen.isEmpty, let r = box?.rect else { return picture }
            return ScreenEditsDrawing.apply(edited.screen, to: picture,
                                            box: CGRect(x: r.x, y: r.y, width: r.width, height: r.height), canvas: size)
        }
        screen = screen.map { edits($0, in: TakeEditRules.screenBox(in: layout)) }
        var pictures: [ProgramSource: CIImage] = [:]
        for (id, image) in f.people {
            if let span = person(id, at: t) { pictures[.person(id)] = Self.cut(image, to: span.rect) }
        }
        if let image = f.share, let span = sharing(at: t) {
            pictures[.share] = edits(Self.cut(image, to: span.rect), in: layout.boxes.first { $0.sources.contains("share") })
        }
        // The look, once, on the camera layer with its mask (R64.3).
        var finished: CameraPicture?
        if let raw = f.camera1 {
            let mode = TakeComposeRules.look(recorded: layout.look, override: arrangement.look,
                                             hasMask: source.plan.maskedCameras.contains(.camera1))
            let background = CameraBackground(rawValue: mode) ?? .normal
            let image = background == .image ? lookPicture(arrangement.lookImage ?? layout.lookImage ?? "") : nil
            finished = CameraPicture.finished(Self.picture(raw), maskImage: f.mask1.map { CIImage(cvPixelBuffer: $0) },
                                              mode: background, background: image)
        }
        // Follow person: Camera 1 cropped to the person, in the shape of its box. The look was applied to the whole picture
        // first, so the crop is of the finished picture; the person mask is of the whole picture, so a Cutout falls back to
        // Rounded for the stretch (the drawing's own rule for a missing mask).
        var personMask = f.mask1
        if let crop = edited.cameraCrops[.camera1], let raw = f.camera1,
           let box = layout.boxes.first(where: { LayerEditRules.layer(of: $0) == .camera1 }) {
            let whole = finished ?? CameraPicture.finished(Self.picture(raw), maskImage: nil, mode: .normal, background: nil)
            finished = whole.changed {
                FollowCropDrawing.apply(crop, to: $0, boxSize: CGSize(width: box.rect.width, height: box.rect.height),
                                        circle: box.shape == LayerShape.circle.rawValue)
            }
            personMask = nil
        }
        let layers = StageLayerFrame(time: .zero, screen: screen, screenSeq: 0, marks: nil, camera: f.camera1.map(CameraRaw.init), cameraPTS: nil,
                                     mask: nil, scene: Self.neutralScene, picture: finished, personMask: personMask,
                                     camera2: f.camera2, camera2Mask: f.mask2)
        var names: [UInt32: String] = [:]
        if let second = layout.secondName { names[RoomSecondTile.id] = second }
        for track in source.plan.people { if let id = track.id { names[id] = track.name } }
        for id in presence.namedPeople { names[id] = presence.name(of: id, at: t + LayerSceneIndex.frameSlack) }
        // A room's take: its camera-off tiles and its look, as recorded.
        var recorded = DirectorSources()
        recorded.faces = layout.faceTiles
        recorded.look = layout.lookTaken
        let inputs = ShotDrawing.Inputs(sources: recorded, pictures: pictures, camera2: f.camera2,
                                        arrangement: layout.cameraArrangement.flatMap(CameraArrangement.init(rawValue:)),
                                        layers: layers,
                                        // Every shape is a box's own (`LayerEditRules`): where a camera sits changes nothing.
                                        cameraShape: .rounded,
                                        camera2Mask: f.mask2, now: t, names: names,
                                        ownerName: presence.ownerName(at: t + LayerSceneIndex.frameSlack) ?? "You")
        let shot = Self.boxes(from: layout, camera: f.camera1 != nil, screen: screen != nil, fallback: !edited.hidBoxes)
        let drawn = ExportProbe.time("shot drawing") { drawing.picture(of: shot, inputs) }
        return ExportProbe.time("overlays") { overlays?.draw(over: drawn, at: t) ?? drawn }
    }

    /// The layout's boxes with the sources recorded for them (R148.8). One of your own pictures with no frame at this moment
    /// leaves its box, as the program's resolving did; another person or the share keeps theirs and shows the name card.
    static func boxes(from layout: ProgramLayoutSnapshot, camera: Bool, screen: Bool, fallback: Bool = true) -> ResolvedShot {
        let design = design(from: layout)
        let boxes: [ResolvedBox] = design.boxes.compactMap { box in
            guard let index = Int(box.id.dropFirst()) else { return nil }
            let sources = layout.boxes[index].sources.compactMap(ShotBoxRules.source).filter { source in
                switch source {
                case .ownerCamera, .camera1: return camera || layout.faces?["\(SpeakerDwell.owner)"] != nil
                case .ownerScreen: return screen
                case .person, .share, .camera2, .stage: return true
                }
            }
            let more = layout.boxes[index].more ?? 0
            let picture = layout.boxes[index].picture
            guard !sources.isEmpty || more > 0 || picture != nil else { return nil }
            var resolved = ShotDesignRules.resolved(box.clamped, showing: sources)
            resolved.more = more
            resolved.picture = picture
            return resolved
        }
        // R148.10: boxes a person hid are gone, not replaced by the program's "Me" for an empty shot.
        if !fallback { return ResolvedShot(background: design.background, boxes: boxes, fellBackToStage: false) }
        return ShotDesignRules.resolvedShot(background: design.background, boxes: boxes)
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
            // A room's tiles keep the places, corners and names it gave them.
            if layout.roomLook == nil { box = ShotStandard.normalized(box) }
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
