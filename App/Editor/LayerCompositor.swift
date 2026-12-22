//
//  LayerCompositor.swift
//  Greenroom
//
//  The custom video compositor behind "Edit from layers" (docs/specs/editor-layers.md R3, R7; studio-recording R64.3). Per output
//  frame it finds the time in the take, asks the one drawer (`TakeFrameDrawing`, `TakeComposer`: the layout timeline with the
//  arrangement and the timed edits laid over it) for the picture, applies the editor's one crop and then the editor's own
//  effects. A stretch of a joined clip is drawn from its picture, scaled to fit, as `EditComposition.videoComposition` does.
//
//  Preview and export both get their video composition from `EditComposition.programVideoComposition`, which makes the
//  instructions below, so they cannot drift apart.
//

import Accelerate
import AVFoundation
import CoreImage
import CoreVideo
import Foundation

// MARK: What an instruction carries

/// Everything a frame needs that does not change from frame to frame. One per video composition.
final class LayerRecipe: @unchecked Sendable {
    let map: LayerTimeMap
    let geometry: EditComposition.Geometry
    let infos: [EditComposition.SegmentInfo]
    /// The editor's effects after the geometry: the picture and the composition time in, a picture out.
    let post: (@Sendable (CIImage, Double) -> CIImage)?
    /// Each joined clip's own chat and reactions (the take's own are the composer's).
    let overlays: FinishedVideo.EditOverlays?
    let renderer: StageRenderer
    let renderLock = NSLock()
    /// Frames rendered, for the tool's report (counts a frame once).
    private(set) var rebuilt = 0

    init(map: LayerTimeMap, geometry: EditComposition.Geometry, infos: [EditComposition.SegmentInfo],
         post: (@Sendable (CIImage, Double) -> CIImage)?, overlays: FinishedVideo.EditOverlays? = nil) {
        self.map = map; self.geometry = geometry
        self.infos = infos; self.post = post; self.overlays = overlays
        self.renderer = StageRenderer(canvas: geometry.canvas)
    }

    fileprivate func noteRebuilt() { rebuilt += 1 }
}

/// A stretch of the composition and the tracks it needs: the take's layers, or one joined clip's picture.
final class LayerInstruction: NSObject, AVVideoCompositionInstructionProtocol {
    enum Kind {
        /// A joined clip of the picture track.
        case clip(track: CMPersistentTrackID, segment: Int)
        /// R64.3: the take composed with the program's own drawing from the take's layers (`TakeComposer`).
        case program(ids: TakeTrackIDs, composer: TakeFrameDrawing)
    }

    let timeRange: CMTimeRange
    let kind: Kind
    let recipe: LayerRecipe
    let enablePostProcessing = false
    /// Cut to the tracks it reads: its picture still changes with time (boxes, names, cards) while its sources hold still.
    let containsTweening: Bool
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    let requiredSourceTrackIDs: [NSValue]?

    /// `tracks`: the take's tracks this stretch reads; nil: all the drawer ever reads.
    init(timeRange: CMTimeRange, kind: Kind, recipe: LayerRecipe, tracks: [CMPersistentTrackID]? = nil) {
        self.containsTweening = tracks != nil
        self.timeRange = timeRange; self.kind = kind; self.recipe = recipe
        switch kind {
        case .clip(let track, _):
            requiredSourceTrackIDs = [NSNumber(value: track)]
        case .program(let ids, let composer):
            requiredSourceTrackIDs = (tracks ?? composer.requiredTracks(ids)).map { NSNumber(value: $0) }
        }
        super.init()
    }
}

// MARK: Splitting the decoded camera frame

enum LayerAlphaSplit {
    /// A decoded BGRA frame as an opaque picture (alpha 255, colour untouched, so the colour under a
    /// transparent pixel is still there) and its alpha as one grey plane (R6.5).
    static func split(_ frame: CVPixelBuffer) -> (colour: CVPixelBuffer, alpha: CVPixelBuffer)? {
        guard CVPixelBufferGetPixelFormatType(frame) == kCVPixelFormatType_32BGRA else { return nil }
        let w = CVPixelBufferGetWidth(frame), h = CVPixelBufferGetHeight(frame)
        guard let colour = make(w, h, kCVPixelFormatType_32BGRA), let alpha = make(w, h, kCVPixelFormatType_OneComponent8) else { return nil }
        CVPixelBufferLockBaseAddress(frame, .readOnly); CVPixelBufferLockBaseAddress(colour, []); CVPixelBufferLockBaseAddress(alpha, [])
        defer {
            CVPixelBufferUnlockBaseAddress(alpha, []); CVPixelBufferUnlockBaseAddress(colour, []); CVPixelBufferUnlockBaseAddress(frame, .readOnly)
        }
        var source = vImage_Buffer(data: CVPixelBufferGetBaseAddress(frame), height: vImagePixelCount(h), width: vImagePixelCount(w),
                                   rowBytes: CVPixelBufferGetBytesPerRow(frame))
        var opaque = vImage_Buffer(data: CVPixelBufferGetBaseAddress(colour), height: vImagePixelCount(h), width: vImagePixelCount(w),
                                   rowBytes: CVPixelBufferGetBytesPerRow(colour))
        var plane = vImage_Buffer(data: CVPixelBufferGetBaseAddress(alpha), height: vImagePixelCount(h), width: vImagePixelCount(w),
                                  rowBytes: CVPixelBufferGetBytesPerRow(alpha))
        // BGRA in memory: the alpha is channel 3, bit 0 of the mask for the overwrite call.
        guard vImageExtractChannel_ARGB8888(&source, &plane, 3, vImage_Flags(kvImageNoFlags)) == kvImageNoError,
              vImageOverwriteChannelsWithScalar_ARGB8888(255, &source, &opaque, 0x1, vImage_Flags(kvImageNoFlags)) == kvImageNoError
        else { return nil }
        return (colour, alpha)
    }

    /// The fallback: the camera frame as it is (opaque) and the mask file's grey as the alpha plane.
    static func plane(fromGrey frame: CVPixelBuffer) -> CVPixelBuffer? {
        guard CVPixelBufferGetPixelFormatType(frame) == kCVPixelFormatType_32BGRA else { return nil }
        let w = CVPixelBufferGetWidth(frame), h = CVPixelBufferGetHeight(frame)
        guard let alpha = make(w, h, kCVPixelFormatType_OneComponent8) else { return nil }
        CVPixelBufferLockBaseAddress(frame, .readOnly); CVPixelBufferLockBaseAddress(alpha, [])
        defer { CVPixelBufferUnlockBaseAddress(alpha, []); CVPixelBufferUnlockBaseAddress(frame, .readOnly) }
        var source = vImage_Buffer(data: CVPixelBufferGetBaseAddress(frame), height: vImagePixelCount(h), width: vImagePixelCount(w),
                                   rowBytes: CVPixelBufferGetBytesPerRow(frame))
        var plane = vImage_Buffer(data: CVPixelBufferGetBaseAddress(alpha), height: vImagePixelCount(h), width: vImagePixelCount(w),
                                  rowBytes: CVPixelBufferGetBytesPerRow(alpha))
        // The grey is the same in B, G and R: read the green channel (1).
        guard vImageExtractChannel_ARGB8888(&source, &plane, 1, vImage_Flags(kvImageNoFlags)) == kvImageNoError else { return nil }
        return alpha
    }

    /// A buffer from a pool kept per size and format: a save makes two of these per camera per frame, and an
    /// IOSurface allocation each time was a measurable part of a frame (scripts/bench-export.sh).
    private static func make(_ w: Int, _ h: Int, _ format: OSType) -> CVPixelBuffer? {
        LayerBufferPools.shared.buffer(w, h, format)
    }
}

/// Reusable pixel buffers, one pool per (width, height, format). A buffer goes back to its pool when nothing holds it any more.
final class LayerBufferPools: @unchecked Sendable {
    static let shared = LayerBufferPools()
    private struct Key: Hashable { let w: Int, h: Int, format: OSType }
    private let lock = NSLock()
    private var pools: [Key: CVPixelBufferPool] = [:]

    func buffer(_ w: Int, _ h: Int, _ format: OSType) -> CVPixelBuffer? {
        let key = Key(w: w, h: h, format: format)
        lock.lock()
        var pool = pools[key]
        if pool == nil {
            var made: CVPixelBufferPool?
            CVPixelBufferPoolCreate(nil, [kCVPixelBufferPoolMinimumBufferCountKey: 4] as CFDictionary, [
                kCVPixelBufferWidthKey: w, kCVPixelBufferHeightKey: h, kCVPixelBufferPixelFormatTypeKey: format,
                kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            ] as CFDictionary, &made)
            pool = made
            if let made { pools[key] = made }
        }
        lock.unlock()
        guard let pool else { return nil }
        var out: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out)
        return out
    }
}

// MARK: The compositor

final class LayerVideoCompositor: NSObject, AVVideoCompositing {
    private let queue = DispatchQueue(label: "greenroom.editor.layers.compositor", qos: .userInitiated)
    private let renderQueue = DispatchQueue(label: "greenroom.editor.layers.render", qos: .userInitiated, attributes: .concurrent)
    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    var sourcePixelBufferAttributes: [String: Any]? {
        [kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_32BGRA]]
    }
    var requiredPixelBufferAttributesForRenderContext: [String: Any] {
        [kCVPixelBufferPixelFormatTypeKey as String: [kCVPixelFormatType_32BGRA]]
    }

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        queue.async {
            guard let instruction = request.videoCompositionInstruction as? LayerInstruction,
                  let output = request.renderContext.newPixelBuffer() else {
                request.finish(with: NSError(domain: "Greenroom.layers", code: 1))
                return
            }
            let recipe = instruction.recipe
            let t = request.compositionTime.seconds
            recipe.renderLock.lock()
            let picture: CIImage
            switch instruction.kind {
            case .clip(let track, let segment):
                picture = Self.clip(request, recipe: recipe, track: track, segment: segment)
            case .program(let ids, let composer):
                picture = ExportProbe.time("graph (draw, no render)") { Self.program(request, recipe: recipe, ids: ids, composer: composer) }
            }
            let size = recipe.geometry.renderSize
            let finished = recipe.post?(picture, t) ?? picture
            recipe.renderLock.unlock()
            // The picture is only a description until it is rendered; the render needs none of the drawer's state, so it runs
            // off this queue (a CIContext is safe to use from several threads) while the next frame's picture is being drawn.
            self.renderQueue.async {
                ExportProbe.time("render (CIContext)") {
                    recipe.renderer.context.render(finished, to: output, bounds: CGRect(origin: .zero, size: size),
                                                   colorSpace: Self.sRGB)
                }
                request.finish(withComposedVideoFrame: output)
            }
        }
    }

    func cancelAllPendingVideoCompositionRequests() {}

    // MARK: Frames

    /// R64.3: the take drawn by the program's own drawing from its layers at the take's time, scaled to the canvas, then the crop.
    private static func program(_ request: AVAsynchronousVideoCompositionRequest, recipe: LayerRecipe,
                                ids: TakeTrackIDs, composer: TakeFrameDrawing) -> CIImage {
        let geometry = recipe.geometry
        let t = recipe.map.recordingTime(atFinal: request.compositionTime.seconds) ?? 0
        var picture = composer.drawFrame(from: request, ids: ids, at: t)
        let program = TakeComposeRules.programSize
        if abs(geometry.canvas.width - program.width) > 0.5 || abs(geometry.canvas.height - program.height) > 0.5 {
            picture = picture.transformed(by: CGAffineTransform(scaleX: geometry.canvas.width / program.width,
                                                                y: geometry.canvas.height / program.height))
        }
        recipe.noteRebuilt()
        return crop(picture, geometry: geometry)
    }

    /// A joined clip: scaled to fit the first clip's canvas, then the crop; the same geometry the
    /// preview's effects pass uses (`EffectsRenderer.previewComposition`).
    private static func clip(_ request: AVAsynchronousVideoCompositionRequest, recipe: LayerRecipe,
                             track: CMPersistentTrackID, segment: Int) -> CIImage {
        let geometry = recipe.geometry
        let rect = CGRect(origin: .zero, size: geometry.renderSize)
        let black = CIImage(color: .black).cropped(to: rect)
        guard let frame = request.sourceFrame(byTrackID: track) else { return black }
        let source = recipe.infos.indices.contains(segment) ? recipe.infos[segment].size : geometry.canvas
        let f = EditSequence.fit(source: source, canvas: geometry.canvas)
        let bottom = geometry.canvas.height - f.ty - source.height * f.scale
        let cropBottom = geometry.canvas.height - geometry.cropOrigin.y - geometry.renderSize.height
        var own = CIImage(cvPixelBuffer: frame)
        if let overlays = recipe.overlays { own = overlays.draw(over: own, segment: segment, at: request.compositionTime.seconds) }
        return own
            .transformed(by: CGAffineTransform(scaleX: f.scale, y: f.scale))
            .transformed(by: CGAffineTransform(translationX: f.tx - geometry.cropOrigin.x, y: bottom - cropBottom))
            .composited(over: black)
            .cropped(to: rect)
    }

    /// The one crop (a Core Image rect, bottom-left origin) moved to 0,0.
    private static func crop(_ image: CIImage, geometry: EditComposition.Geometry) -> CIImage {
        let cropBottom = geometry.canvas.height - geometry.cropOrigin.y - geometry.renderSize.height
        let rect = CGRect(origin: .zero, size: geometry.renderSize)
        return image
            .transformed(by: CGAffineTransform(translationX: -geometry.cropOrigin.x, y: -cropBottom))
            .cropped(to: rect)
    }
}
